import AppKit
import Combine
import SwiftUI

/// Window-level state for the redesigned interface. Owns the library
/// reader and the sync coordinator; everything that writes still lives in
/// BridgeModel.
@MainActor
final class AppState: ObservableObject {
    enum Filter: String, CaseIterable { case all, pending, onDevice }
    struct Toast: Identifiable, Equatable { let id = UUID(); let title: String; let detail: String }

    let model: BridgeModel
    let library: LibraryStore
    let sync: SyncCoordinator

    @Published var filter: Filter = .all
    @Published var source: LibrarySource = .library
    @Published var openAlbum: AlbumRef?
    @Published var removal: RemovalRequest?
    @Published private(set) var removing = false
    @Published var ipodQuery = ""
    @Published var ipodSelection: Set<String> = []
    @Published var focusCover: URL?
    @Published var settingsOpen = false
    @Published var logsOpen = false
    @Published var toast: Toast?
    @Published private(set) var downloadStartedAt: Date?

    private var bag: Set<AnyCancellable> = []
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    init(model: BridgeModel) {
        self.model = model
        library = LibraryStore(root: model.root)
        sync = SyncCoordinator(model: model)
        library.rescan()
        library.refreshDevice(model.device)

        // Forward nested changes so views can observe a single object.
        library.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        sync.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        model.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)

        model.$device.removeDuplicates().sink { [weak self] device in
            DispatchQueue.main.async { self?.library.refreshDevice(device) }
        }.store(in: &bag)
        model.$busy.removeDuplicates().sink { [weak self] busy in self?.downloadStateChanged(busy) }.store(in: &bag)
        model.$failed.removeDuplicates().sink { [weak self] failed in
            guard failed, let self else { return }
            DispatchQueue.main.async { self.show(title: self.model.taskTitle, detail: self.model.taskDetail) }
        }.store(in: &bag)
        model.$appleLoginNote.removeDuplicates().sink { [weak self] note in
            guard let note, !note.isEmpty else { return }
            DispatchQueue.main.async { self?.show(title: L.t("Apple 账号", "Apple account"), detail: note) }
        }.store(in: &bag)
        sync.$phase.removeDuplicates().sink { [weak self] phase in
            guard phase == .done, let self else { return }
            DispatchQueue.main.async {
                if let device = self.model.device { Task.detached(priority: .userInitiated) { IPodFlush.flush(device) } }
                self.library.rescan()
                self.library.refreshDevice(self.model.device, force: true)
            }
        }.store(in: &bag)
        // Leave the iPod tab and any iPod album page when the device goes away.
        library.$deviceTracks.sink { [weak self] tracks in
            guard let self, tracks.isEmpty else { return }
            DispatchQueue.main.async {
                if self.source == .ipod { self.source = .library }
                if case .ipod? = self.openAlbum { self.openAlbum = nil }
            }
        }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.library.rescan() }.store(in: &bag)
    }

    // MARK: Derived

    var profile: IPodProfile { model.device?.identity.importProfile ?? IPodKnowledge.defaultImportProfile }

    /// The album folder receiving the current download, if any.
    var activeDownloadID: String? {
        guard model.busy, let started = downloadStartedAt else { return nil }
        return library.albums.filter { $0.modified >= started.addingTimeInterval(-2) }.max { $0.modified < $1.modified }?.id
    }

    var downloadFraction: Double {
        let current = model.percent / 100
        if let total = model.queue, total > 0 { return min(1, (Double(model.completed) + current) / Double(total)) }
        return min(1, current)
    }

    func state(of album: LibraryAlbum) -> AlbumSyncState {
        refreshMemo()
        return memo.states[album.id] ?? computeState(of: album)
    }

    /// Per-album states and the pending summary are recomputed only when the
    /// library, the device profile or the active download changes, not on every
    /// redraw (the engine publishes progress many times a second).
    private struct Memo { var key = ""; var states: [String: AlbumSyncState] = [:]; var pending = Pending() }
    private var memo = Memo()

    private func refreshMemo() {
        let active = activeDownloadID
        let key = "\(library.version)|\(profile.id)|\(active ?? "")"
        guard key != memo.key else { return }
        var next = Memo(key: key)
        for album in library.albums { next.states[album.id] = computeState(of: album, active: active) }
        next.pending = computePending(active: active)
        memo = next
    }

    private func computeState(of album: LibraryAlbum, active: String? = nil) -> AlbumSyncState {
        if album.id == active { return .downloading }
        if album.fullyOnDevice { return .onDevice }
        let kinds = missingTracks(of: album).map(\.kind)
        if kinds.contains(.direct) { return .pending }
        if kinds.contains(.deferred) { return .needsDecision }
        if kinds.contains(.unsupported) { return .unsupported }
        return .pending
    }

    enum TrackKind { case direct, deferred, unsupported }

    /// Tracks not yet on the iPod, classified the way the importer will treat each file.
    func missingTracks(of album: LibraryAlbum) -> [(kind: TrackKind, bytes: Int64)] {
        album.tracks.indices.compactMap { index in
            if index < album.presentOnDevice.count, album.presentOnDevice[index] { return nil }
            let bytes = index < album.trackBytes.count ? album.trackBytes[index] : 0
            guard index < album.trackSpecs.count, let spec = album.trackSpecs[index] else { return (.direct, bytes) }
            switch NativeAudioPlanner.decision(spec: spec, extension: album.tracks[index].pathExtension.lowercased(), profile: profile).0 {
            case .deferred: return (.deferred, bytes)
            case .unresolved: return (.unsupported, bytes)
            default: return (.direct, bytes)
            }
        }
    }

    struct Pending { var songs = 0; var bytes: Int64 = 0; var decisionSongs = 0; var decisionAlbums: [String] = [] }

    /// Still reading the iPod or probing album formats; sync numbers would be provisional.
    var settling: Bool { !model.deviceScanned || !library.loaded || library.probing || library.readingDevice }

    /// What a sync would add, excluding songs that need a 16-bit decision.
    var pending: Pending { refreshMemo(); return memo.pending }

    private func computePending(active: String?) -> Pending {
        var result = Pending()
        for album in library.albums where album.id != active {
            var deferred = false
            for track in missingTracks(of: album) {
                switch track.kind {
                case .direct: result.songs += 1; result.bytes += track.bytes
                case .deferred: result.decisionSongs += 1; deferred = true
                case .unsupported: break
                }
            }
            if deferred { result.decisionAlbums.append(album.title) }
        }
        return result
    }

    var visibleAlbums: [LibraryAlbum] {
        library.albums.filter { album in
            switch filter {
            case .all: return true
            case .pending: return !album.fullyOnDevice
            case .onDevice: return album.fullyOnDevice
            }
        }
    }

    /// Group by lead artist ("五月天, BLACK BOX & Beyond" files under 五月天).
    var sections: [(artist: String, albums: [LibraryAlbum])] {
        var order: [String] = []
        var groups: [String: [LibraryAlbum]] = [:]
        var playlists: [LibraryAlbum] = []
        for album in visibleAlbums {
            if album.isPlaylist { playlists.append(album); continue }
            let lead = album.artist.components(separatedBy: ", ").first ?? album.artist
            if groups[lead] == nil { order.append(lead) }
            groups[lead, default: []].append(album)
        }
        var result = order.map { (artist: $0, albums: groups[$0]!) }
        if !playlists.isEmpty { result.append((artist: L.t("歌单", "Playlists"), albums: playlists)) }
        return result
    }

    // MARK: iPod library

    private var ipodMemo: (key: String, albums: [IPodAlbum]) = ("", [])

    /// Albums on the iPod, grouped from its database; cached per device read.
    var ipodAlbums: [IPodAlbum] {
        let key = "\(library.deviceTracks.count)|\(library.deviceTracks.first?.dbid ?? "")|\(library.deviceTracks.last?.dbid ?? "")|\(library.version)"
        if ipodMemo.key != key { ipodMemo = (key, IPodAlbum.group(library.deviceTracks, local: library.albums)) }
        return ipodMemo.albums
    }

    private func matches(_ text: String...) -> Bool {
        let query = ipodQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return text.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    /// Songs without album information (most of an older iPod library), artist then title.
    var ipodLooseTracks: [IPodTrack] {
        library.deviceTracks
            .filter { !$0.hasAlbum && matches($0.title, $0.artist) }
            .sorted {
                let a = $0.artist.localizedStandardCompare($1.artist)
                return a == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : a == .orderedAscending
            }
    }

    var ipodSections: [(artist: String, albums: [IPodAlbum])] {
        var order: [String] = [], groups: [String: [IPodAlbum]] = [:]
        for album in ipodAlbums where matches(album.title, album.artist) || album.tracks.contains(where: { matches($0.title) }) {
            if groups[album.artist] == nil { order.append(album.artist) }
            groups[album.artist, default: []].append(album)
        }
        return order.map { ($0, groups[$0]!) }
    }

    /// iPod tracks that correspond to a local album's songs.
    func ipodTracks(for album: LibraryAlbum) -> [IPodTrack?] {
        album.songKeys.map { library.deviceIndex[$0]?.first }
    }

    private var localKeysMemo: (version: Int, keys: Set<String>) = (-1, [])

    /// True when the song also exists in the download folders on this Mac.
    func hasLocalCopy(_ track: IPodTrack) -> Bool {
        if localKeysMemo.version != library.version {
            localKeysMemo = (library.version, Set(library.albums.flatMap(\.songKeys)))
        }
        return track.hasAlbum && localKeysMemo.keys.contains(LibraryStore.key(album: track.album, song: track.title))
    }

    /// Deleting is allowed only while nothing else is touching the iPod.
    var canModifyIPod: Bool {
        model.device?.canImport == true && !model.importing && !removing
            && (sync.phase == .idle || sync.phase == .done)
            && !library.deviceTracks.isEmpty
    }

    func requestRemoval(_ tracks: [IPodTrack], title: String) {
        guard canModifyIPod, !tracks.isEmpty else { return }
        withAnimation(Motion.spring) { removal = RemovalRequest(title: title, tracks: tracks) }
    }

    func cancelRemoval() { withAnimation(Motion.spring) { removal = nil } }

    /// - Parameter exportFirst: copy songs that exist only on the iPod to the Mac
    ///   before deleting; any failed copy cancels the whole delete.
    func confirmRemoval(exportFirst: Bool) {
        guard let request = removal, let device = model.device, canModifyIPod else { return }
        let total = library.deviceTracks.count, root = model.root
        let ids = request.tracks.map(\.dbid)
        let onlyOnIPod = request.tracks.filter { !hasLocalCopy($0) }
        removing = true
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<IPodRemovalResult, Error> in
                if exportFirst && !onlyOnIPod.isEmpty {
                    do { _ = try IPodExport.copy(onlyOnIPod, from: device, root: root) } catch { return .failure(error) }
                }
                let result = Result { try NativeLibraryService(root: root).remove(ids, expectedTotal: total, from: device) }
                IPodFlush.flush(device)
                return result
            }.value
            guard let self else { return }
            self.removing = false
            withAnimation(Motion.spring) { self.removal = nil; self.ipodSelection = [] }
            self.library.refreshDevice(self.model.device, force: true)
            switch outcome {
            case .success(let result):
                self.model.log("已从 iPod 删除 \(result.removed) 首；数据库备份：\(result.backup.path)")
                let exported = exportFirst && !onlyOnIPod.isEmpty
                self.show(title: L.t("已从 iPod 删除 \(result.removed) 首", "Removed \(L.songs(result.removed)) from the iPod"),
                          detail: exported ? L.t("\(onlyOnIPod.count) 首已先拷贝到 “iPod Exports” 文件夹。iPod 现在有 \(result.total) 首。",
                                                 "\(L.songs(onlyOnIPod.count)) were copied to the “iPod Exports” folder first. The iPod now has \(L.songs(result.total)).")
                                           : L.t("iPod 现在有 \(result.total) 首。删除前的数据库已备份。", "The iPod now has \(L.songs(result.total)). The database was backed up first."))
            case .failure(let error):
                self.model.log("iPod 删除失败：\(error.localizedDescription)")
                self.show(title: L.t("删除没有完成", "Couldn't remove the songs"), detail: error.localizedDescription)
            }
        }
    }

    // MARK: Actions

    func submitLink(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !model.busy else { return }
        model.source = trimmed
        model.startOrStop()
    }

    func stopDownload() { if model.busy { model.startOrStop() } }

    func show(title: String, detail: String) {
        toastTask?.cancel()
        withAnimation(Motion.spring) { toast = Toast(title: L.engineText(title), detail: L.engineText(detail)) }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.spring) { self?.toast = nil }
        }
    }

    private var hoverTask: Task<Void, Never>?

    /// The background follows the hovered cover only once the pointer rests,
    /// so sweeping across the wall while scrolling doesn't churn it.
    func hoverCover(_ url: URL?) {
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: url == nil ? 350_000_000 : 220_000_000)
            guard !Task.isCancelled, let self, self.focusCover != url else { return }
            withAnimation(Motion.soft) { self.focusCover = url }
        }
    }

    func dismissToast() { withAnimation(Motion.spring) { toast = nil } }

    private func downloadStateChanged(_ busy: Bool) {
        pollTask?.cancel()
        if busy {
            downloadStartedAt = Date()
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    self?.library.rescan()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        } else {
            library.rescan()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, !self.model.busy else { return }
                self.downloadStartedAt = nil
            }
        }
    }
}
