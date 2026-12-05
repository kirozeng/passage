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
                self.library.rescan()
                self.library.refreshDevice(self.model.device, force: true)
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
        if album.id == activeDownloadID { return .downloading }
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
    var pending: Pending {
        var result = Pending()
        for album in library.albums where album.id != activeDownloadID {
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
