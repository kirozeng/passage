import AppKit
import Combine
import SwiftUI

/// Window-level state for the redesigned interface. Owns the library
/// reader and the sync coordinator; everything that writes still lives in
/// BridgeModel.
@MainActor
final class AppState: ObservableObject {
    enum Filter: String, CaseIterable { case all, pending, onDevice }
    struct Toast: Identifiable, Equatable {
        enum Kind { case success, info, warning }
        let id = UUID(); let kind: Kind; let title: String; let detail: String
    }
    struct DownloadCompletion: Equatable {
        let count: Int
        let deviceConnected: Bool
    }

    let model: BridgeModel
    let library: LibraryStore
    let sync: SyncCoordinator
    let upgrade: UpgradeCoordinator

    @Published var filter: Filter = .all
    @Published var source: LibrarySource = .library
    @Published var openAlbum: AlbumRef?
    @Published var removal: RemovalRequest?
    @Published private(set) var removing = false
    @Published var ipodQuery = ""
    @Published var ipodSelection: Set<String> = []
    /// The lossless-upgrade page is showing in place of the iPod wall.
    @Published var upgradeOpen = false
    @Published var upgradeConfirm = false
    /// The duplicate cleanup confirmation is showing.
    @Published var duplicateConfirm = false
    /// Moving the music folder: the plan awaiting confirmation, then the progress.
    @Published var musicMove: MusicMovePlan?
    @Published var musicMoving: MusicMoveProgress?
    var musicMoveTask: Task<Void, Never>?
    @Published var focusCover: URL?
    @Published var settingsOpen = false
    @Published var fullWorkspaceOpen = false
    @Published var logsOpen = false
    @Published var taskCenterOpen = false
    /// Shown when closing/quitting while an iPod is still connected.
    @Published var quitConfirm = false
    @Published private(set) var ejectingForQuit = false
    @Published private(set) var quitEjectError: String?
    var onQuitDecision: ((Bool) -> Void)?
    @Published var toast: Toast?
    /// The library has scrolled past its big title; the toolbar carries the tabs and filter.
    @Published var headerCollapsed = false
    /// Bumped to ask the library wall to scroll back to the top.
    @Published private(set) var scrollTopRequest = 0
    @Published private(set) var downloadStartedAt: Date?
    /// Links waiting behind the current download.
    @Published private(set) var downloadQueue: [QueuedLink] = DownloadQueueStore.load() {
        didSet { DownloadQueueStore.save(downloadQueue) }
    }
    /// The link being downloaded right now, when it came through the queue.
    @Published private(set) var currentLink: QueuedLink?
    /// Set when the user stops a download; the queue waits until resumed.
    /// Links restored from a previous launch also start out paused.
    @Published private(set) var queuePaused = !DownloadQueueStore.load().isEmpty
    /// Bumped on every accepted paste so the link field can acknowledge it.
    @Published private(set) var queueAck = 0
    @Published private(set) var clearedQueue: [QueuedLink]?
    @Published private(set) var completion: DownloadCompletion?

    private var bag: Set<AnyCancellable> = []
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    init(model: BridgeModel) {
        self.model = model
        library = LibraryStore(root: model.root)
        sync = SyncCoordinator(model: model)
        upgrade = UpgradeCoordinator(root: model.root)
        library.rescan()
        library.refreshDevice(model.device)

        // Forward nested changes so views can observe a single object.
        library.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        sync.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        upgrade.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        model.onUpgradeChange = { [weak self] in self?.upgrade.scanDownloads() }
        model.$busy.removeDuplicates().filter { !$0 }.sink { [weak self] _ in
            DispatchQueue.main.async { self?.upgrade.scanDownloads() }
        }.store(in: &bag)
        model.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)

        model.$device.removeDuplicates().sink { [weak self] device in
            DispatchQueue.main.async {
                guard let self else { return }
                self.library.refreshDevice(device)
                self.dismissQuitConfirmIfEjected()
                if device == nil {
                    self.upgradeOpen = false
                    self.upgradeConfirm = false
                    self.duplicateConfirm = false
                    if self.source == .ipod { self.source = .library }
                    if case .ipod? = self.openAlbum { self.openAlbum = nil }
                }
            }
        }.store(in: &bag)
        model.$availableDevices.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.dismissQuitConfirmIfEjected() }
        }.store(in: &bag)
        model.$busy.removeDuplicates().sink { [weak self] busy in self?.downloadStateChanged(busy) }.store(in: &bag)
        model.$failed.removeDuplicates().sink { [weak self] failed in
            guard failed, let self else { return }
            DispatchQueue.main.async { self.show(.warning, title: self.model.taskTitle, detail: self.model.taskDetail) }
        }.store(in: &bag)
        model.$appleLoginNote.removeDuplicates().sink { [weak self] note in
            guard let note, !note.isEmpty else { return }
            DispatchQueue.main.async { self?.show(.info, title: L.t("Apple 账号", "Apple account"), detail: note) }
        }.store(in: &bag)
        // The queue holds while the iPod is being written or Apple sign-in is missing.
        model.$importing.removeDuplicates().filter { !$0 }.sink { [weak self] _ in self?.pumpQueueSoon() }.store(in: &bag)
        model.$loadingLocalState.removeDuplicates().filter { !$0 }.sink { [weak self] _ in self?.pumpQueueSoon() }.store(in: &bag)
        model.$appleLoginNote.sink { [weak self] _ in self?.pumpQueueSoon() }.store(in: &bag)
        sync.$phase.removeDuplicates().sink { [weak self] phase in
            if phase == .idle || phase == .done { self?.pumpQueueSoon() }
            guard phase == .done, let self else { return }
            DispatchQueue.main.async {
                if let device = self.model.device { Task.detached(priority: .userInitiated) { IPodFlush.flush(device) } }
                self.library.rescan()
                self.library.refreshDevice(self.model.device, force: true)
            }
        }.store(in: &bag)
        // Keep an empty iPod visible: a connected device with zero songs is
        // still a useful destination and needs an actionable empty state.
        library.$deviceTracks.sink { [weak self] tracks in
            guard let self else { return }
            DispatchQueue.main.async { self.upgrade.sync(with: tracks) }
        }.store(in: &bag)
        // Which iPod copies stand for Mac files depends on the library too;
        // the album list republishes often, the set of songs rarely.
        library.$deviceTracks
            .combineLatest(library.$albums.map { Set($0.flatMap(\.songKeys)) }.removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tracks, keys in self?.upgrade.findDuplicates(in: tracks, libraryKeys: keys) }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.library.rescan() }.store(in: &bag)
        // A library on a drive that isn't connected looks empty; say why.
        if !MusicFolder.isReachable(root: model.root) {
            let root = model.root
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.show(.warning, title: L.t("音乐库所在的磁盘没有连接", "The music library's drive isn't connected"),
                           detail: MusicFolder.unreachable(root: root).message)
            }
        }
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
                self.show(.success, title: L.t("已从 iPod 删除 \(result.removed) 首", "Removed \(L.songs(result.removed)) from the iPod"),
                          detail: exported ? L.t("\(onlyOnIPod.count) 首已先拷贝到 “iPod Exports” 文件夹。iPod 现在有 \(result.total) 首。",
                                                 "\(L.songs(onlyOnIPod.count)) were copied to the “iPod Exports” folder first. The iPod now has \(L.songs(result.total)).")
                                           : L.t("iPod 现在有 \(result.total) 首。删除前的数据库已备份。", "The iPod now has \(L.songs(result.total)). The database was backed up first."))
            case .failure(let error):
                self.model.log("iPod 删除失败：\(error.localizedDescription)")
                self.show(.warning, title: L.t("删除没有完成", "Couldn't remove the songs"), detail: error.localizedDescription)
            }
        }
    }

    // MARK: Actions

    /// Paste as many links as you like: the first starts right away when
    /// nothing is downloading, the rest wait their turn.
    func submitLink(_ text: String) {
        let parsed = QueuedLink.links(in: text)
        guard !parsed.links.isEmpty else {
            if !text.trimmed.isEmpty {
                show(.warning, title: L.t("链接暂不识别", "Link not recognised"),
                     detail: L.t("支持 Apple Music 专辑、单曲和歌单，以及网易云、QQ 音乐、酷狗歌单链接。",
                                 "Apple Music albums, songs and playlists, and NetEase, QQ Music or Kugou playlists are supported."))
            }
            return
        }
        let known = Set(downloadQueue.map(\.url) + [currentLink?.url].compactMap { $0 })
        let fresh = parsed.links.filter { !known.contains($0.url) }
        guard !fresh.isEmpty else {
            show(.info, title: L.t("已经在下载列表里了", "Already in the list"), detail: "")
            return
        }
        clearedQueue = nil
        withAnimation(Motion.spring) { downloadQueue.append(contentsOf: fresh) }
        queueAck += 1
        if !model.busy { queuePaused = false }
        if parsed.unrecognized > 0 {
            show(.warning, title: L.t("有 \(parsed.unrecognized) 个链接没有识别", "\(parsed.unrecognized) link(s) not recognised"),
                 detail: L.t("其余 \(fresh.count) 个已加入下载列表。", "The other \(fresh.count) were added to the list."))
        }
        pumpQueue()
    }

    /// Stops the current download and holds the queue until resumed.
    func stopDownload() {
        guard model.busy else { return }
        queuePaused = true
        model.startOrStop()
    }

    func resumeQueue() { queuePaused = false; pumpQueue() }

    func removeQueued(_ link: QueuedLink) {
        withAnimation(Motion.spring) { downloadQueue.removeAll { $0.id == link.id } }
    }

    func clearQueue() {
        guard !downloadQueue.isEmpty else { return }
        clearedQueue = downloadQueue
        withAnimation(Motion.spring) { downloadQueue.removeAll() }
    }

    func undoClearQueue() {
        guard let clearedQueue else { return }
        self.clearedQueue = nil
        withAnimation(Motion.spring) { downloadQueue = clearedQueue }
        if !model.busy { queuePaused = false; pumpQueue() }
    }

    func dismissCompletion() { withAnimation(Motion.spring) { completion = nil } }

    func retryDownload(_ job: DownloadJob, entryIndex: Int? = nil) {
        taskCenterOpen = false
        model.retryFailedDownload(jobID: job.id, entryIndex: entryIndex)
    }

    func retryAllFailedDownloads() {
        let jobs = model.downloadHistory.filter { $0.retryableFailureCount > 0 }
        guard !jobs.isEmpty else { return }
        taskCenterOpen = false
        Task { [weak self] in
            guard let self else { return }
            for job in jobs {
                while self.model.busy { try? await Task.sleep(for: .milliseconds(250)) }
                guard !self.model.importing else { return }
                self.model.retryFailedDownload(jobID: job.id)
            }
        }
    }

    func copyDownloadLink(_ job: DownloadJob) {
        copyLink(job.sourceURL)
    }

    func copyLink(_ link: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        show(.success, title: L.t("链接已复制", "Link copied"), detail: link)
    }

    func openTaskLog() {
        taskCenterOpen = false
        logsOpen = true
    }

    func moveQueuedToFront(_ link: QueuedLink) {
        guard let index = downloadQueue.firstIndex(of: link), index > 0 else { return }
        withAnimation(Motion.spring) { downloadQueue.insert(downloadQueue.remove(at: index), at: 0) }
    }

    /// Why the next link is not starting, if it is held back.
    var queueHold: String? {
        if downloadQueue.isEmpty || model.busy { return nil }
        if queuePaused { return L.t("已暂停", "Paused") }
        if model.componentsMissing { return L.t("等待下载组件", "Waiting for components") }
        if model.needsAppleLogin { return L.t("等待登录 Apple 账号", "Waiting for Apple sign-in") }
        if musicMoving != nil { return L.t("音乐库移动完成后继续", "Continues after the library moves") }
        if model.importing || !(sync.phase == .idle || sync.phase == .done) { return L.t("写入 iPod 后继续", "Continues after the iPod sync") }
        return nil
    }

    private var pumpTask: Task<Void, Never>?

    /// Starts the next link once the engine has settled from the last one.
    private func pumpQueueSoon() {
        pumpTask?.cancel()
        pumpTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            self?.pumpQueue()
        }
    }

    private func pumpQueue() {
        guard !model.busy, !queuePaused, queueHold == nil, let next = downloadQueue.first else { return }
        currentLink = next
        model.source = next.url
        model.startOrStop()
        if model.busy || model.failed {
            withAnimation(Motion.spring) { downloadQueue.removeAll { $0.id == next.id } }
        }
        if !model.busy {
            // Rejected outright (the failure is already shown): move on.
            // Not started at all (the engine is still restoring state): retry later.
            currentLink = nil
            if model.failed { pumpQueueSoon() }
        }
    }

    func show(_ kind: Toast.Kind = .info, title: String, detail: String) {
        withAnimation(Motion.spring) { toast = Toast(kind: kind, title: L.engineText(title), detail: L.engineText(detail)) }
        scheduleToastDismiss(after: kind == .warning ? 9 : 5)
    }

    /// Hovering a notice keeps it; leaving gives a short moment before it goes.
    func holdToast(_ hovering: Bool) {
        if hovering { toastTask?.cancel() } else if toast != nil { scheduleToastDismiss(after: 2.5) }
    }

    private func scheduleToastDismiss(after seconds: Double) {
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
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

    func scrollLibraryToTop() { scrollTopRequest += 1 }

    func dismissToast() { withAnimation(Motion.spring) { toast = nil } }

    // MARK: Quit guard

    enum QuitGuard: Equatable {
        case allow
        case blockMovingLibrary
        case blockWritingIPod
        case warnConnectedIPod([IPodDevice])
    }

    var isWritingIPod: Bool {
        if model.importing || removing { return true }
        switch upgrade.activity {
        case .writing, .merging: return true
        case .idle, .matching: return false
        }
    }

    /// Mounted iPods currently attached to this Mac.
    func connectedIPods(isMounted: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [IPodDevice] {
        var seen = Set<String>()
        var result: [IPodDevice] = []
        let candidates = (model.device.map { [$0] } ?? []) + model.availableDevices
        for device in candidates where seen.insert(device.selectionKey).inserted {
            if isMounted(device.rootURL) { result.append(device) }
        }
        return result
    }

    func evaluateQuit(allowConnectedIPod: Bool = false,
                      isMounted: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> QuitGuard {
        if musicMoving != nil { return .blockMovingLibrary }
        if isWritingIPod { return .blockWritingIPod }
        if !allowConnectedIPod {
            let connected = connectedIPods(isMounted: isMounted)
            if !connected.isEmpty { return .warnConnectedIPod(connected) }
        }
        return .allow
    }

    func presentQuitConfirm() {
        settingsOpen = false
        logsOpen = false
        quitEjectError = nil
        if !quitConfirm {
            withAnimation(Motion.spring) { quitConfirm = true }
        }
    }

    func cancelQuit() {
        guard !ejectingForQuit else { return }
        quitEjectError = nil
        withAnimation(Motion.spring) { quitConfirm = false }
        onQuitDecision?(false)
    }

    func quitWithoutEjecting() {
        guard !ejectingForQuit else { return }
        quitEjectError = nil
        withAnimation(Motion.spring) { quitConfirm = false }
        onQuitDecision?(true)
    }

    func ejectAndQuit(ejection: @escaping @Sendable (IPodDevice) throws -> Void = { try NSWorkspace.shared.unmountAndEjectDevice(at: $0.rootURL) }) {
        guard !ejectingForQuit else { return }
        let targets = connectedIPods()
        guard !targets.isEmpty else {
            quitWithoutEjecting()
            return
        }
        quitEjectError = nil
        ejectingForQuit = true
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<[IPodDevice], Error> in
                var ejected: [IPodDevice] = []
                for device in targets {
                    do {
                        try ejection(device)
                        ejected.append(device)
                    } catch {
                        return .failure(error)
                    }
                }
                return .success(ejected)
            }.value
            guard let self else { return }
            self.ejectingForQuit = false
            switch outcome {
            case .success(let ejected):
                for target in ejected {
                    if self.model.nativeTask?.deviceUUID == target.volumeIdentifier {
                        self.model.nativeTask?.ejected = true
                        self.model.nativeTask?.stage = "已安全弹出，等待实机检查"
                    }
                }
                self.model.refreshDevice()
                withAnimation(Motion.spring) { self.quitConfirm = false }
                self.onQuitDecision?(true)
            case .failure(let error):
                self.model.log("退出前未能安全弹出 iPod：\(error.localizedDescription)")
                self.model.refreshDevice()
                self.quitEjectError = error.localizedDescription
            }
        }
    }

    private func dismissQuitConfirmIfEjected() {
        guard quitConfirm, !ejectingForQuit, connectedIPods().isEmpty else { return }
        cancelQuit()
        show(.success, title: L.t("iPod 已安全推出", "iPod safely ejected"),
             detail: L.t("现在可以安全拔线或退出软件。", "You can now unplug or quit safely."))
    }

    private func downloadStateChanged(_ busy: Bool) {
        pollTask?.cancel()
        if busy {
            downloadStartedAt = Date()
            completion = nil
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    self?.library.rescan()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        } else {
            if !model.failed, model.completed > 0, downloadQueue.isEmpty {
                completion = DownloadCompletion(count: model.completed, deviceConnected: model.device != nil)
            }
            library.rescan()
            currentLink = nil
            pumpQueueSoon()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, !self.model.busy else { return }
                self.downloadStartedAt = nil
            }
        }
    }
}
