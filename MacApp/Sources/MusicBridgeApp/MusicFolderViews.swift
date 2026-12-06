import AppKit
import SwiftUI

// MARK: Actions

extension AppState {
    /// Moving is allowed only while nothing else reads or writes the music.
    var canMoveMusic: Bool {
        !model.busy && !model.importing && !removing && !upgrade.busy && musicMoving == nil
            && (sync.phase == .idle || sync.phase == .done) && !model.loadingLocalState
    }

    var musicFolderIsCustom: Bool { MusicFolder.custom(root: model.root) != nil }

    func chooseMusicFolder() {
        settingsOpen = false
        guard canMoveMusic else { return musicMoveBlocked() }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L.t("放在这里", "Use This Folder")
        panel.message = L.t("选择音乐库的新位置。下载的歌、“iPod Exports” 和 “iPod Upgrades” 会一起搬过去。",
                            "Choose a new home for the music. Downloads, “iPod Exports” and “iPod Upgrades” move together.")
        panel.directoryURL = MusicFolder.base(root: model.root).deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        prepareMusicMove(to: url)
    }

    func resetMusicFolder() {
        settingsOpen = false
        guard canMoveMusic else { return musicMoveBlocked() }
        prepareMusicMove(to: model.root)
    }

    private func musicMoveBlocked() {
        show(.info, title: L.t("现在不能移动音乐库", "Can't move the library right now"),
             detail: L.t("等下载、同步或 iPod 写入结束后再试。", "Try again after the download, sync or iPod write finishes."))
    }

    func prepareMusicMove(to url: URL) {
        let root = model.root, device = model.device?.rootURL.path
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try MusicFolderMover.plan(root: root, to: url, devicePath: device) }
            }.value
            guard let self else { return }
            switch result {
            case .success(let plan): withAnimation(Motion.spring) { self.musicMove = plan }
            case .failure(let error): self.show(.warning, title: L.t("不能用这个位置", "Can't use this folder"), detail: error.localizedDescription)
            }
        }
    }

    func cancelMusicMove() {
        if musicMoving != nil { musicMoveTask?.cancel(); return }
        withAnimation(Motion.spring) { musicMove = nil }
    }

    func confirmMusicMove(deleteOriginals: Bool) {
        guard let plan = musicMove, canMoveMusic else { return }
        let root = model.root
        model.importing = true
        musicMoving = MusicMoveProgress(done: 0, total: plan.bytes, name: "")
        musicMoveTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { () -> Result<MusicFolderMover.Outcome, Error> in
                Result {
                    try MusicFolderMover.run(plan, root: root, deleteOriginals: deleteOriginals) { progress in
                        Task { @MainActor in self?.musicMoving = progress }
                    }
                }
            }
            let result = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            guard let self else { return }
            self.model.importing = false
            self.musicMoving = nil
            self.musicMoveTask = nil
            withAnimation(Motion.spring) { self.musicMove = nil }
            try? self.model.updateSaveFolders()
            self.library.rescan()
            self.upgrade.scanDownloads()
            switch result {
            case .success(let outcome):
                let place = MusicFolder.base(root: root).path
                self.model.log("音乐库位置改为：\(place)")
                if !outcome.leftovers.isEmpty {
                    self.show(.warning, title: L.t("音乐库已移到新位置", "Library moved"),
                              detail: L.t("但原位置的 “\(outcome.leftovers.joined(separator: "”“"))” 没删干净，可以手动删除。",
                                          "Some originals couldn't be deleted: \(outcome.leftovers.joined(separator: ", "))."))
                } else {
                    let title = plan.kind == .move ? L.t("音乐库已移到新位置", "Library moved") : L.t("音乐库位置已更改", "Library location changed")
                    self.show(.success, title: title, detail: Self.displayPath(place))
                }
            case .failure(let error):
                self.model.log("音乐库移动未完成：\(error.localizedDescription)")
                self.show(.warning, title: L.t("音乐库没有移动", "The library didn't move"), detail: error.localizedDescription)
            }
        }
    }

    nonisolated static func displayPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

// MARK: Settings row

struct MusicFolderRow: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette

    var body: some View {
        let base = MusicFolder.base(root: app.model.root)
        let reachable = MusicFolder.isReachable(root: app.model.root)
        HStack(spacing: 12) {
            Image(systemName: base.path.hasPrefix("/Volumes/") ? "externaldrive" : "internaldrive")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink2).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(L.t("位置", "Location")).foregroundStyle(palette.ink)
                Text(reachable ? AppState.displayPath(base.path) : L.t("未连接 · ", "Not connected · ") + AppState.displayPath(base.path))
                    .font(.system(size: 11.5)).foregroundStyle(reachable ? palette.ink2 : palette.amber)
                    .lineLimit(1).truncationMode(.middle)
                    .help(base.path)
            }
            Spacer(minLength: 8)
            if app.musicFolderIsCustom {
                Button(L.t("移回默认", "Reset")) { app.resetMusicFolder() }
                    .buttonStyle(PillButtonStyle())
                    .help(L.t("移回软件所在的文件夹", "Move back to the app's folder"))
            }
            Button(L.t("更改…", "Change…")) { app.chooseMusicFolder() }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 12).frame(minHeight: 52)
        .disabled(!app.canMoveMusic)
    }
}

// MARK: Confirm & progress

struct MusicMoveSheet: View {
    @ObservedObject var app: AppState
    let plan: MusicMovePlan
    @Environment(\.palette) private var palette
    @State private var deleteOriginals = true

    private var name: String { plan.destination.lastPathComponent.isEmpty ? plan.destination.path : plan.destination.lastPathComponent }
    private var moving: MusicMoveProgress? { app.musicMoving }

    var body: some View {
        ModalCard(onDismiss: { if moving == nil { app.cancelMusicMove() } }) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: plan.destination.path.hasPrefix("/Volumes/") ? "externaldrive" : "folder")
                    .font(.system(size: 20, weight: .medium)).foregroundStyle(palette.ink)
                    .frame(width: 44, height: 44).background(Circle().fill(palette.field))
                Text(title)
                    .font(.system(size: 18, weight: .semibold)).tracking(-0.3).foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                Text(AppState.displayPath(plan.destination.path))
                    .font(.system(size: 12)).foregroundStyle(palette.ink2).padding(.top, 4)
                    .lineLimit(2).truncationMode(.middle)
                VStack(alignment: .leading, spacing: 10) { notes }.padding(.top, 20)
                if plan.kind == .move && !plan.sameVolume {
                    Toggle(isOn: $deleteOriginals) {
                        Text(L.t("拷贝核对无误后，删除原位置的文件", "Delete the originals after the copy is verified"))
                            .font(.system(size: 12)).foregroundStyle(palette.ink)
                    }
                    .toggleStyle(.checkbox)
                    .padding(.top, 14).padding(.leading, 28)
                    .disabled(moving != nil)
                }
                if let moving { progress(moving).padding(.top, 20) }
                HStack(spacing: 10) {
                    Spacer()
                    Button(moving == nil ? L.t("取消", "Cancel") : L.t("停止", "Stop")) { app.cancelMusicMove() }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                        .disabled(moving != nil && (plan.sameVolume || moving?.deleting == true))
                    Button { app.confirmMusicMove(deleteOriginals: deleteOriginals) } label: {
                        HStack(spacing: 8) {
                            if moving != nil { ProgressView().controlSize(.small) }
                            Text(moving != nil ? L.t("正在移动", "Moving") : action)
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 34))
                    .disabled(moving != nil || !app.canMoveMusic)
                }
                .padding(.top, 26)
            }
            .padding(30)
            .frame(width: 420)
        }
    }

    private var title: String {
        switch plan.kind {
        case .move: return plan.toDefault ? L.t("把音乐库移回默认位置？", "Move the library back to the default folder?")
                                          : L.t("把音乐库移到 “\(name)”？", "Move the music library to “\(name)”?")
        case .adopt: return L.t("改用 “\(name)” 里已有的音乐库？", "Use the library already in “\(name)”?")
        case .switchOnly: return L.t("以后的音乐存到 “\(name)”？", "Keep music in “\(name)” from now on?")
        }
    }

    private var action: String {
        switch plan.kind {
        case .move: return L.t("移动", "Move")
        case .adopt: return L.t("使用这里", "Use It")
        case .switchOnly: return L.t("更改", "Change")
        }
    }

    @ViewBuilder private var notes: some View {
        switch plan.kind {
        case .move:
            let names = plan.items.map(\.lastPathComponent)
            note("shippingbox", L.t("\(plan.files) 个文件，共 \(MusicFolder.size(plan.bytes))：“\(names.joined(separator: "”“"))”。软件设置和记录留在原处。",
                                    "\(plan.files) files, \(MusicFolder.size(plan.bytes)): “\(names.joined(separator: "”, “"))”. Settings and records stay."))
            if plan.sameVolume {
                note("bolt", L.t("同一块磁盘，直接挪过去，几秒钟就好。", "Same disk: the folders are simply moved, in seconds."))
            } else {
                note("checkmark.shield", L.t("先全部拷贝到新位置并核对文件数和大小，核对通过才切换。中途停止或出错，原来的文件不受影响。",
                                             "Everything is copied and checked (file count and sizes) before switching. Stopping or an error leaves the originals untouched."))
                if let free = plan.freeBytes {
                    note("internaldrive", L.t("目标磁盘可用 \(MusicFolder.size(free))。", "\(MusicFolder.size(free)) free on the destination."))
                }
            }
        case .adopt:
            note("music.note.list", L.t("这里已经有 “\(plan.items.map(\.lastPathComponent).joined(separator: "”“"))”，共 \(MusicFolder.size(plan.bytes))。原位置没有音乐，不需要搬。",
                                        "Found “\(plan.items.map(\.lastPathComponent).joined(separator: "”, “"))” (\(MusicFolder.size(plan.bytes))). Nothing needs to move."))
        case .switchOnly:
            note("arrow.down.circle", L.t("原位置还没有音乐，以后下载的歌会直接存到这里。", "There is no music yet; new downloads go here."))
        }
        if plan.destination.path.hasPrefix("/Volumes/") {
            note("exclamationmark.triangle", L.t("这块外接盘没连接时不能下载，曲库也会暂时是空的。", "While this drive is disconnected, downloads are paused and the library looks empty."))
        }
    }

    private func progress(_ value: MusicMoveProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(value.done), total: Double(max(value.total, 1))).tint(palette.ink)
            Text(value.deleting ? L.t("正在删除原位置的文件…", "Deleting the originals…")
                 : L.t("已拷贝 \(MusicFolder.size(value.done)) / \(MusicFolder.size(value.total))", "Copied \(MusicFolder.size(value.done)) of \(MusicFolder.size(value.total))") + (value.name.isEmpty ? "" : " · " + value.name))
                .font(.system(size: 11)).foregroundStyle(palette.ink2).monospacedDigit()
                .lineLimit(1).truncationMode(.middle)
        }
    }

    private func note(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(palette.ink2).frame(width: 18)
            Text(text).font(.system(size: 12)).foregroundStyle(palette.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }
}
