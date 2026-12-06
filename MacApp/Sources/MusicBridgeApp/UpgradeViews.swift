import AppKit
import SwiftUI

// MARK: Actions

extension AppState {
    var upgradeWriting: Bool { if case .writing = upgrade.activity { return true } else { return false } }

    var canWriteUpgrades: Bool {
        canModifyIPod && !upgrade.busy && !model.upgradeDownloading && !upgrade.toWrite.isEmpty
    }

    func openUpgrade(_ open: Bool) {
        withAnimation(Motion.spring) { upgradeOpen = open }
    }

    func matchUpgrades() {
        upgrade.matchAll { [weak self] found, near, none in
            self?.show(.success, title: L.t("匹配完成", "Matching finished"),
                       detail: L.t("找到 \(found) 首，\(near) 首需要你确认，\(none) 首没找到。",
                                   "Found \(found), \(near) need a look, \(none) not found."))
        }
    }

    func downloadUpgrades() {
        let items = upgrade.toDownload
        guard !items.isEmpty else { return }
        guard !model.busy else {
            show(.info, title: L.t("正在下载别的内容", "Another download is running"),
                 detail: L.t("等当前下载结束后再开始。", "Start again when the current download ends."))
            return
        }
        if model.startUpgradeDownload(items) {
            show(.info, title: L.t("开始下载 \(items.count) 首无损版本", "Downloading \(L.songs(items.count)) in lossless"),
                 detail: L.t("先存到 Mac 上，不会改动 iPod。", "They are kept on this Mac; the iPod is not touched yet."))
        }
    }

    func confirmUpgradeWrite() {
        guard let device = model.device, canWriteUpgrades else { return }
        let ids = upgrade.toWrite.map(\.dbid)
        model.importing = true
        upgrade.write(ids, device: device, tracks: library.deviceTracks, profile: profile) { [weak self] outcome in
            guard let self else { return }
            self.model.importing = false
            withAnimation(Motion.spring) { self.upgradeConfirm = false }
            self.library.refreshDevice(self.model.device, force: true)
            let skipped = outcome.skipped.isEmpty ? "" : L.t(" \(outcome.skipped.count) 首没换：\(outcome.skipped.prefix(3).joined(separator: "、"))\(outcome.skipped.count > 3 ? " 等" : "")。",
                                                            " \(outcome.skipped.count) kept as they were.")
            self.model.log("iPod 音质升级：替换 \(outcome.upgraded) 首，跳过 \(outcome.skipped.count) 首" + (outcome.error.map { "；出错：\($0)" } ?? ""))
            if let error = outcome.error {
                self.show(.warning, title: L.t("升级没有全部完成", "The upgrade didn't finish"),
                          detail: L.t("已替换 \(outcome.upgraded) 首。", "\(L.songs(outcome.upgraded)) were replaced. ") + error)
            } else {
                self.show(.success, title: L.t("已把 \(outcome.upgraded) 首换成无损", "\(L.songs(outcome.upgraded)) now lossless"),
                          detail: L.t("原文件已拷贝到 “iPod Exports”，播放次数和播放列表不变。", "The originals were copied to “iPod Exports”; play counts and playlists are unchanged.") + skipped)
            }
        }
    }
}

// MARK: Entry banner

/// Shown at the top of the iPod tab while lossy songs remain.
struct UpgradeBanner: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette

    var body: some View {
        let pending = app.upgrade.pending.count
        if pending > 0 {
            HStack(spacing: 14) {
                Image(systemName: "waveform").font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.ink)
                    .frame(width: 34, height: 34).background(Circle().fill(palette.field))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("\(pending) 首旧歌是有损格式", "\(L.songs(pending)) are lossy"))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                    Text(L.t("可以从 Apple Music 换成无损版本，播放次数和播放列表保留。",
                             "Swap them for lossless versions from Apple Music; play counts and playlists stay."))
                        .font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(1)
                }
                Spacer(minLength: 10)
                Button(L.t("查看", "Review")) { app.openUpgrade(true) }
                    .buttonStyle(PrimaryButtonStyle(height: 30))
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.field))
            .padding(.top, 30)
        }
    }
}

// MARK: Page

struct UpgradePage: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var segment: Segment = .ready

    enum Segment: CaseIterable { case ready, review, missing, waiting, done }

    private var upgrade: UpgradeCoordinator { app.upgrade }

    private func items(_ segment: Segment) -> [UpgradeItem] {
        switch segment {
        case .ready: return upgrade.ready
        case .review: return upgrade.review
        case .missing: return upgrade.missing
        case .waiting: return upgrade.waiting
        case .done: return upgrade.done
        }
    }

    private func title(_ segment: Segment) -> String {
        switch segment {
        case .ready: return L.t("可升级", "Ready")
        case .review: return L.t("需确认", "Check")
        case .missing: return L.t("找不到", "Not Found")
        case .waiting: return L.t("未匹配", "Unmatched")
        case .done: return L.t("已完成", "Done")
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                header
                steps.padding(.top, 26)
                segments.padding(.top, 34)
                list.padding(.top, 10)
            }
            .padding(.horizontal, 48).padding(.top, 92).padding(.bottom, 130)
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                .init(color: .black, location: 0.88), .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        )
        .onAppear {
            upgrade.scanDownloads()
            if items(segment).isEmpty, let first = Segment.allCases.first(where: { !items($0).isEmpty }) { segment = first }
        }
        .onExitCommand { if !app.upgradeConfirm { app.openUpgrade(false) } }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { app.openUpgrade(false) } label: {
                Label("iPod", systemImage: "chevron.left").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.leading, -10)
            Text(L.t("音质升级", "Lossless Upgrade"))
                .font(.system(size: 44, weight: .bold)).tracking(-1.4).foregroundStyle(palette.ink)
            Text(L.t("iPod 上的有损歌曲换成 Apple Music 的无损版本（ALAC 16-bit / 44.1 kHz，这台 iPod 能放的最高规格）。在 iPod 里原地替换文件，播放次数、评分、加入日期和播放列表都保留；原文件先拷贝到 Mac。",
                     "Replace lossy songs on the iPod with Apple Music's lossless versions (ALAC 16-bit / 44.1 kHz, the best this iPod plays). Files are swapped in place: play counts, ratings, date added and playlists stay; the originals are copied to this Mac first."))
                .font(.system(size: 12)).foregroundStyle(palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 640, alignment: .leading)
        }
    }

    // MARK: Steps

    private var steps: some View {
        HStack(alignment: .top, spacing: 12) {
            step(1, L.t("匹配", "Match"), matchDetail) { matchAction }
            step(2, L.t("下载", "Download"), downloadDetail) { downloadAction }
            step(3, L.t("写入 iPod", "Write"), writeDetail) { writeAction }
        }
    }

    private func step<Action: View>(_ number: Int, _ title: String, _ detail: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundStyle(palette.buttonInk)
                    .frame(width: 18, height: 18).background(Circle().fill(palette.ink))
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
            }
            Text(detail).font(.system(size: 12)).foregroundStyle(palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                .padding(.top, 8)
                .contentTransition(.numericText())
            action().padding(.top, 12)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.field))
    }

    private var matchDetail: String {
        if case .matching(let done, let total) = upgrade.activity {
            return L.t("正在 Apple Music 里找 · \(done) / \(total)", "Searching Apple Music · \(done) / \(total)")
        }
        let waiting = upgrade.waiting.count
        if waiting > 0 { return L.t("\(waiting) 首还没在 Apple Music 里找过。", "\(L.songs(waiting)) not searched yet.") }
        return L.t("全部找过了：\(upgrade.ready.count) 首可升级，\(upgrade.review.count) 首需确认。",
                   "All searched: \(upgrade.ready.count) ready, \(upgrade.review.count) to check.")
    }

    @ViewBuilder private var matchAction: some View {
        if case .matching = upgrade.activity {
            Button(L.t("停止", "Stop")) { upgrade.cancel() }.buttonStyle(QuietButtonStyle())
        } else {
            Button(L.t("开始匹配", "Match")) { app.matchUpgrades() }
                .buttonStyle(PrimaryButtonStyle(height: 30))
                .disabled(upgrade.waiting.isEmpty || upgrade.busy)
        }
    }

    private var downloadDetail: String {
        if app.model.upgradeDownloading {
            return app.model.taskDetail.isEmpty ? L.t("正在下载", "Downloading") : app.model.taskDetail
        }
        let todo = upgrade.toDownload
        let have = upgrade.ready.filter { upgrade.isDownloaded($0) }.count
        if todo.isEmpty {
            return have > 0 ? L.t("已下载 \(have) 首，存在 “iPod Upgrades” 文件夹。", "\(L.songs(have)) downloaded to “iPod Upgrades”.")
                            : L.t("勾选下面要升级的歌。", "Tick the songs to upgrade below.")
        }
        let bytes = Int64(todo.reduce(0) { $0 + max($1.durationMs, 0) }) * 110   // ALAC ≈ 880 kbps
        return L.t("所选 \(todo.count) 首待下载，约 \(L.mb(bytes))。", "\(L.songs(todo.count)) selected, about \(L.mb(bytes)).")
    }

    @ViewBuilder private var downloadAction: some View {
        if app.model.upgradeDownloading {
            Button(L.t("停止", "Stop")) { app.model.stop() }.buttonStyle(QuietButtonStyle())
        } else {
            Button(L.t("下载所选", "Download")) { app.downloadUpgrades() }
                .buttonStyle(PrimaryButtonStyle(height: 30))
                .disabled(upgrade.toDownload.isEmpty || upgrade.busy || app.model.busy)
        }
    }

    private var writeDetail: String {
        if case .writing(let done, let total, let what) = upgrade.activity {
            return "\(what) · \(done) / \(total)"
        }
        let count = upgrade.toWrite.count
        if count == 0 { return L.t("下载好的歌会在这里写入 iPod。", "Downloaded songs are written to the iPod here.") }
        return L.t("\(count) 首已下载，可以写入。", "\(L.songs(count)) ready to write.")
    }

    @ViewBuilder private var writeAction: some View {
        HStack(spacing: 10) {
            Button(L.t("写入 iPod…", "Write…")) { withAnimation(Motion.spring) { app.upgradeConfirm = true } }
                .buttonStyle(PrimaryButtonStyle(height: 30))
                .disabled(!app.canWriteUpgrades)
            if app.upgradeWriting { ProgressView().controlSize(.small) }
        }
    }

    // MARK: List

    private var segments: some View {
        HStack(spacing: 4) {
            ForEach(Segment.allCases, id: \.self) { value in
                let count = items(value).count
                if count > 0 || value == .ready {
                    Button {
                        withAnimation(Motion.pick(Motion.snappy, reduced: reduceMotion)) { segment = value }
                    } label: {
                        HStack(spacing: 5) {
                            Text(title(value))
                            Text("\(count)").monospacedDigit().foregroundStyle(segment == value ? palette.ink2 : palette.ink3)
                        }
                        .font(.system(size: 12, weight: segment == value ? .semibold : .regular))
                        .foregroundStyle(segment == value ? palette.ink : palette.ink2)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(segment == value ? palette.field : .clear))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            if segment == .ready {
                Toggle(isOn: Binding(get: { upgrade.fillAlbumInfo }, set: { upgrade.fillAlbumInfo = $0 })) {
                    Text(L.t("补全专辑信息和封面", "Fill in album info & artwork")).font(.system(size: 12)).foregroundStyle(palette.ink2)
                }
                .toggleStyle(.checkbox)
                .help(L.t("用 Apple Music 的专辑名、曲序、年份和封面替换空白信息。", "Use Apple Music's album, track number, year and artwork."))
                Button(L.t("选推荐", "Recommended")) { withAnimation(Motion.snappy) { upgrade.selectRecommended() } }
                    .buttonStyle(QuietButtonStyle())
                    .help(L.t("低于 256 kbps、匹配可靠且不重复的歌。", "Under 256 kbps, confidently matched, not duplicates."))
                Button(L.t("全选", "All")) { withAnimation(Motion.snappy) { upgrade.selection = Set(upgrade.ready.map(\.dbid)) } }
                    .buttonStyle(QuietButtonStyle())
                Button(L.t("清空", "None")) { withAnimation(Motion.snappy) { upgrade.selection = [] } }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }

    @ViewBuilder private var list: some View {
        let rows = items(segment)
        if rows.isEmpty {
            Text(emptyText).font(.system(size: 13)).foregroundStyle(palette.ink2)
                .padding(.top, 50).frame(maxWidth: .infinity)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(rows) { item in
                    UpgradeRow(item: item, segment: segment,
                               selected: upgrade.selection.contains(item.dbid),
                               downloaded: upgrade.isDownloaded(item),
                               duplicate: upgrade.isDuplicate(item),
                               onToggle: { withAnimation(Motion.snappy) { upgrade.toggle(item) } },
                               onAccept: { withAnimation(Motion.snappy) { upgrade.accept(item) } },
                               onReject: { withAnimation(Motion.snappy) { upgrade.reject(item) } })
                }
            }
        }
    }

    private var emptyText: String {
        switch segment {
        case .ready: return upgrade.waiting.isEmpty ? L.t("没有可升级的歌。", "Nothing to upgrade.") : L.t("先在上面开始匹配。", "Start matching above.")
        default: return L.t("这里没有歌。", "Nothing here.")
        }
    }
}

private struct UpgradeRow: View {
    let item: UpgradeItem
    let segment: UpgradePage.Segment
    let selected: Bool
    let downloaded: Bool
    let duplicate: Bool
    let onToggle: () -> Void
    let onAccept: () -> Void
    let onReject: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    private var selectable: Bool { segment == .ready }

    var body: some View {
        HStack(spacing: 14) {
            if selectable {
                ZStack {
                    Circle().strokeBorder(palette.ink3, lineWidth: 1).opacity(selected ? 0 : (hovering ? 1 : 0.5))
                    if selected {
                        Circle().fill(palette.ink)
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(palette.buttonInk)
                    }
                }
                .frame(width: 16, height: 16)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? L.t("未命名", "Untitled") : item.title)
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1)
                Text(item.artist).font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(1)
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            match.frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
            Text(item.oldSpec).font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(item.recommended ? palette.amber : palette.ink3)
                .frame(width: 74, alignment: .trailing)
                .help(L.t("iPod 上现在的格式", "Current format on the iPod"))
            Text(item.plays > 0 ? L.t("\(item.plays) 次", "\(item.plays)×") : "").font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(palette.ink3).frame(width: 46, alignment: .trailing)
            trailing.frame(width: 120, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selected && selectable ? palette.ink.opacity(palette.dark ? 0.1 : 0.07) : hovering ? palette.field : .clear))
        .contentShape(Rectangle())
        .onTapGesture { if selectable { onToggle() } }
        .onHover { hovering = $0 }
        .contextMenu {
            if let url = item.hit.flatMap({ URL(string: $0.url) }) {
                Button(L.t("在 Apple Music 中打开", "Open in Apple Music")) { NSWorkspace.shared.open(url) }
            }
        }
    }

    @ViewBuilder private var match: some View {
        if let hit = item.hit, segment != .missing {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(palette.ink3)
                    Text(segment == .review ? "《\(hit.title)》· \(hit.artist)" : (hit.album ?? hit.title))
                        .font(.system(size: 12)).foregroundStyle(palette.ink).lineLimit(1)
                }
                Text(matchNote(hit)).font(.system(size: 11)).foregroundStyle(segment == .review ? palette.amber : palette.ink3).lineLimit(1)
            }
        } else if segment == .missing {
            Text(item.note ?? L.t("Apple Music 国区目录里没搜到", "Not in the Apple Music catalog"))
                .font(.system(size: 12)).foregroundStyle(palette.ink3).lineLimit(1)
        } else {
            Text("").font(.system(size: 12))
        }
    }

    private func matchNote(_ hit: CatalogHit) -> String {
        if segment == .review, let reason = item.reason { return reason }
        var parts: [String] = []
        if let year = hit.year { parts.append(String(year)) }
        if let ms = hit.durationMs, item.durationMs > 0 {
            let diff = Double(ms - item.durationMs) / 1000
            parts.append(abs(diff) < 0.5 ? L.t("时长一致", "same length") : String(format: L.t("时长差 %+.0f 秒", "%+.0fs"), diff))
        }
        if duplicate { parts.append(L.t("iPod 上已有专辑版本", "album copy already on iPod")) }
        if let note = item.note { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var trailing: some View {
        switch segment {
        case .review:
            HStack(spacing: 2) {
                Button(L.t("采用", "Use"), action: onAccept).buttonStyle(QuietButtonStyle())
                Button(L.t("不用", "Skip"), action: onReject).buttonStyle(QuietButtonStyle())
            }
        case .ready:
            Text(downloaded ? L.t("已下载", "Downloaded") : "")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(palette.ink2)
        case .done:
            Label(L.t("已无损", "Lossless"), systemImage: "checkmark").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.ink2)
        default:
            EmptyView()
        }
    }
}

// MARK: Confirm

struct UpgradeSheet: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette

    var body: some View {
        let items = app.upgrade.toWrite
        let bytes = items.reduce(Int64(0)) { total, item in
            guard let url = UpgradePaths.download(root: app.model.root, dbid: item.dbid) else { return total }
            return total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        let writing = app.upgradeWriting
        ModalCard(onDismiss: { if !writing { app.upgradeConfirm = false } }) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "waveform").font(.system(size: 20, weight: .medium)).foregroundStyle(palette.ink)
                    .frame(width: 44, height: 44).background(Circle().fill(palette.field))
                Text(L.t("把 \(items.count) 首换成无损版本？", "Replace \(L.songs(items.count)) with lossless versions?"))
                    .font(.system(size: 18, weight: .semibold)).tracking(-0.3).foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                Text(L.t("下载的文件约 \(L.mb(bytes))，写入时会按需转成 16-bit / 44.1 kHz", "About \(L.mb(bytes)) downloaded; converted to 16-bit / 44.1 kHz where needed"))
                    .font(.system(size: 12)).foregroundStyle(palette.ink2).padding(.top, 4)
                VStack(alignment: .leading, spacing: 10) {
                    note("arrow.triangle.2.circlepath", L.t("在 iPod 里原地替换文件：播放次数、评分、加入日期和播放列表不变。", "Files are swapped in place: play counts, ratings, date added and playlists stay."))
                    note("laptopcomputer", L.t("替换前把原文件拷贝到 Mac 的 “iPod Exports” 文件夹。", "The originals are copied to “iPod Exports” on this Mac first."))
                    note("checkmark.shield", L.t("先备份 iPod 数据库，写完核对曲目数、文件和播放次数。", "The iPod database is backed up first; song count, files and play counts are checked afterwards."))
                    if app.upgrade.fillAlbumInfo {
                        note("square.stack", L.t("同时补全专辑名、曲序、年份和封面。", "Album, track number, year and artwork are filled in too."))
                    }
                }
                .padding(.top, 20)
                if case .writing(let done, let total, let what) = app.upgrade.activity {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(done), total: Double(max(total, 1))).tint(palette.ink)
                        Text("\(what) · \(done) / \(total)").font(.system(size: 11)).foregroundStyle(palette.ink2).monospacedDigit()
                        Text(L.t("写入中请不要拔掉 iPod。", "Keep the iPod connected.")).font(.system(size: 11)).foregroundStyle(palette.amber)
                    }
                    .padding(.top, 20)
                }
                HStack(spacing: 10) {
                    Spacer()
                    Button(L.t("取消", "Cancel")) { app.upgradeConfirm = false }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                        .disabled(writing)
                    Button { app.confirmUpgradeWrite() } label: {
                        HStack(spacing: 8) {
                            if writing { ProgressView().controlSize(.small) }
                            Text(writing ? L.t("正在写入", "Writing") : L.t("替换", "Replace"))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 34))
                    .disabled(writing || !app.canWriteUpgrades)
                }
                .padding(.top, 26)
            }
            .padding(30)
            .frame(width: 420)
        }
    }

    private func note(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(palette.ink2).frame(width: 18)
            Text(text).font(.system(size: 12)).foregroundStyle(palette.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }
}
