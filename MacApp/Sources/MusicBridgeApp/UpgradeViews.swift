import AppKit
import SwiftUI

// MARK: Actions

extension AppState {
    var upgradeWriting: Bool { if case .writing = upgrade.activity { return true } else { return false } }

    /// Album+song keys of every Mac library song.
    var librarySongKeys: Set<String> { Set(library.albums.flatMap(\.songKeys)) }

    var canMergeDuplicates: Bool {
        canModifyIPod && !upgrade.busy && !model.upgradeDownloading && !upgrade.duplicateGroups.isEmpty
    }

    func confirmDuplicateMerge() {
        guard let device = model.device, canMergeDuplicates else { return }
        model.importing = true
        upgrade.mergeDuplicates(device: device, total: library.deviceTracks.count) { [weak self] result in
            guard let self else { return }
            self.model.importing = false
            withAnimation(Motion.spring) { self.duplicateConfirm = false }
            self.library.refreshDevice(self.model.device, force: true)
            switch result {
            case .success(let done):
                self.model.log("iPod 清理重复：移除 \(done.removed) 首；数据库备份：\(done.backup.path)")
                self.show(.success, title: L.t("已清理 \(done.removed) 首重复", "Removed \(L.songs(done.removed)) duplicates"),
                          detail: L.t("保留的那首接过了播放次数和播放列表，移除的文件已拷贝到 “iPod Exports”。iPod 现在有 \(done.total) 首。",
                                      "The kept copies took over play counts and playlists; removed files were copied to “iPod Exports”. The iPod now has \(L.songs(done.total))."))
            case .failure(let error):
                self.model.log("iPod 清理重复失败：\(error.localizedDescription)")
                self.show(.warning, title: L.t("清理没有完成", "Couldn't remove the duplicates"), detail: error.localizedDescription)
            }
        }
    }

    /// Lossy songs still on the iPod that were not upgraded.
    var remainingLossy: [IPodTrack] {
        let ids = Set(upgrade.pending.map(\.dbid))
        return library.deviceTracks.filter { ids.contains($0.dbid) }
    }

    /// Hands the songs that weren't upgraded to the regular delete confirmation.
    func requestRemainingRemoval() {
        guard !upgrade.busy, !model.upgradeDownloading else { return }
        requestRemoval(remainingLossy, title: L.t("未升级的有损歌曲", "Songs not upgraded"))
    }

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
            if outcome.added + outcome.replaced > 0 { self.library.rescan() }
            let skipped = outcome.skipped.isEmpty ? "" : L.t(" \(outcome.skipped.count) 首没换：\(outcome.skipped.prefix(3).joined(separator: "、"))\(outcome.skipped.count > 3 ? " 等" : "")。",
                                                            " \(outcome.skipped.count) kept as they were.")
            var placed: [String] = []
            if outcome.added > 0 { placed.append(L.t("新增 \(outcome.added) 首", "\(outcome.added) added")) }
            if outcome.replaced > 0 { placed.append(L.t("替换 \(outcome.replaced) 首较差的版本（旧文件在废纸篓）", "\(outcome.replaced) replaced a worse copy (old files in the Trash)")) }
            if outcome.kept > 0 { placed.append(L.t("\(outcome.kept) 首曲库里已有同等或更好的版本", "\(outcome.kept) already there in equal or better quality")) }
            if !outcome.placeErrors.isEmpty { placed.append(L.t("\(outcome.placeErrors.count) 首没能放进曲库", "\(outcome.placeErrors.count) couldn't be added")) }
            let library = placed.isEmpty ? "" : L.t(" Mac 曲库：", " Mac library: ") + placed.joined(separator: L.t("，", ", ")) + L.t("。", ".")
            self.model.log("iPod 音质升级：替换 \(outcome.upgraded) 首，跳过 \(outcome.skipped.count) 首" + (outcome.error.map { "；出错：\($0)" } ?? "") + library)
            if let error = outcome.error {
                self.show(.warning, title: L.t("升级没有全部完成", "The upgrade didn't finish"),
                          detail: L.t("已替换 \(outcome.upgraded) 首。", "\(L.songs(outcome.upgraded)) were replaced. ") + error)
            } else {
                self.show(.success, title: L.t("已把 \(outcome.upgraded) 首换成无损", "\(L.songs(outcome.upgraded)) now lossless"),
                          detail: L.t("原文件已拷贝到 “iPod Exports”，播放次数和播放列表不变。", "The originals were copied to “iPod Exports”; play counts and playlists are unchanged.") + library + skipped)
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
    /// The segment bar has scrolled under the toolbar: a copy stays pinned on top.
    @State private var pinned = false
    @StateObject private var scroll = ScrollMetrics()
    /// Where the segment bar sits in the scrolled content.
    @State private var barTop: CGFloat = 400
    private static let pinLine: CGFloat = 54

    enum Segment: CaseIterable { case ready, review, missing, waiting, duplicates, done }

    private var upgrade: UpgradeCoordinator { app.upgrade }

    private func items(_ segment: Segment) -> [UpgradeItem] {
        switch segment {
        case .ready: return upgrade.ready
        case .review: return upgrade.review
        case .missing: return upgrade.missing
        case .waiting: return upgrade.waiting
        case .duplicates: return []
        case .done: return upgrade.done
        }
    }

    private func count(_ segment: Segment) -> Int {
        segment == .duplicates ? upgrade.duplicateCount : items(segment).count
    }

    private func title(_ segment: Segment) -> String {
        switch segment {
        case .ready: return L.t("可升级", "Ready")
        case .review: return L.t("需确认", "Check")
        case .missing: return L.t("找不到", "Not Found")
        case .waiting: return L.t("未匹配", "Unmatched")
        case .duplicates: return L.t("重复", "Duplicates")
        case .done: return L.t("已完成", "Done")
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header.id("upgrade-top")
                    steps.padding(.top, 26).id("upgrade-steps")
                    segments.padding(.top, 34)
                        .background {
                            GeometryReader { geo in
                                Color.clear
                                    .preference(key: UpgradeBarOffsetKey.self, value: geo.frame(in: .named("upgrade")).minY)
                                    .onAppear { barTop = geo.frame(in: .named("upgrade-content")).minY }
                                    .onChange(of: geo.frame(in: .named("upgrade-content")).minY) { _, top in barTop = top }
                            }
                        }
                    list.padding(.top, 10)
                }
                .padding(.horizontal, 48).padding(.top, 92).padding(.bottom, 130)
                .coordinateSpace(name: "upgrade-content")
                .background(ScrollProbe(metrics: scroll))
            }
            .coordinateSpace(name: "upgrade")
            // Only crossing the line re-renders; ordinary scrolling doesn't.
            .modifier(UpgradeBarTracker(barTop: barTop, line: Self.pinLine) { next in
                if next != pinned { withAnimation(Motion.pick(Motion.snappy, reduced: reduceMotion)) { pinned = next } }
            })
            .mask(
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                    .init(color: .black, location: 0.88), .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            )
            .overlay(alignment: .trailing) {
                FastScrollBar(metrics: scroll).padding(.top, pinned ? 150 : 64).padding(.bottom, 28).padding(.trailing, 4)
            }
            .overlay(alignment: .top) {
                if pinned {
                    pinnedBar { withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { proxy.scrollTo("upgrade-top", anchor: .top) } }
                        .transition(.opacity.combined(with: .offset(y: -8)))
                }
            }
            .onChange(of: segment) { _, _ in
                // A new segment starts at its first row, not mid-list.
                if pinned { proxy.scrollTo("upgrade-steps", anchor: .top) }
            }
        }
        .onAppear {
            upgrade.scanDownloads()
            if count(segment) == 0, let first = Segment.allCases.first(where: { count($0) > 0 }) { segment = first }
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
            let remaining = upgrade.pending.count
            if !upgrade.done.isEmpty && remaining > 0 {
                Button { app.requestRemainingRemoval() } label: {
                    Label(L.t("删除其余 \(remaining) 首未升级的歌…", "Remove the other \(L.songs(remaining)) not upgraded…"), systemImage: "trash")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(QuietButtonStyle())
                .padding(.leading, -10)
                .disabled(!app.canModifyIPod || upgrade.busy || app.model.upgradeDownloading)
                .help(L.t("已升级 \(upgrade.done.count) 首。其余有损歌曲（可升级、需确认、找不到、未匹配）一起从 iPod 删除，删除前会再确认。",
                          "\(L.songs(upgrade.done.count)) upgraded. The other lossy songs are removed from the iPod together; you confirm first."))
            }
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

    // MARK: Pinned bar

    /// Segments and the actions for the selection, kept in reach while the list scrolls.
    private func pinnedBar(toTop: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            segmentBar(compact: true)
            HStack(spacing: 10) {
                Text(pinnedStatus).font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(1)
                    .contentTransition(.numericText())
                Spacer(minLength: 8)
                if app.model.upgradeDownloading {
                    Button(L.t("停止下载", "Stop")) { app.model.stop() }.buttonStyle(QuietButtonStyle())
                } else if !upgrade.toDownload.isEmpty {
                    Button(L.t("下载所选 \(upgrade.toDownload.count) 首", "Download \(upgrade.toDownload.count)")) { app.downloadUpgrades() }
                        .buttonStyle(QuietButtonStyle())
                        .disabled(upgrade.busy || app.model.busy)
                }
                Button(L.t("写入 iPod…", "Write…")) { withAnimation(Motion.spring) { app.upgradeConfirm = true } }
                    .buttonStyle(PrimaryButtonStyle(height: 28))
                    .disabled(!app.canWriteUpgrades)
                Button(action: toTop) { Image(systemName: "arrow.up").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(QuietButtonStyle())
                    .help(L.t("回到顶部", "Back to top"))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.veil))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.line))
                .shadow(color: .black.opacity(palette.dark ? 0.35 : 0.08), radius: 14, y: 6)
        )
        .padding(.horizontal, 34).padding(.top, Self.pinLine)
    }

    private var pinnedStatus: String {
        if case .writing(let done, let total, let what) = upgrade.activity { return "\(what) · \(done) / \(total)" }
        if case .matching(let done, let total) = upgrade.activity { return L.t("正在匹配 · \(done) / \(total)", "Matching · \(done) / \(total)") }
        if app.model.upgradeDownloading { return app.model.taskDetail.isEmpty ? L.t("正在下载", "Downloading") : app.model.taskDetail }
        let selected = upgrade.selection.count
        if selected == 0 { return L.t("还没勾选歌曲", "Nothing selected") }
        return L.t("已选 \(selected) 首 · \(upgrade.toWrite.count) 首可写入", "\(selected) selected · \(upgrade.toWrite.count) ready to write")
    }

    // MARK: List

    private var segments: some View { segmentBar(compact: false) }

    /// `compact`: the pinned copy, without the settings checkboxes.
    private func segmentBar(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            tabRow(compact: compact)
            // On a line of their own so the tabs keep their full names in a narrow window.
            if segment == .ready && !compact {
                HStack(spacing: 18) { upgradeOptions }.padding(.leading, 8)
            }
        }
    }

    @ViewBuilder private var upgradeOptions: some View {
            Toggle(isOn: Binding(get: { upgrade.organizeIntoLibrary }, set: { upgrade.organizeIntoLibrary = $0 })) {
                Text(L.t("也整理进 Mac 曲库", "Also add to the Mac library")).font(.system(size: 12)).foregroundStyle(palette.ink2)
            }
            .toggleStyle(.checkbox)
            .help(L.t("写入 iPod 后，把无损文件按新下载的方式放进曲库；曲库里已有同一首时只留音质更好的。iPod 上的歌名、专辑等改成和文件一致，同步时不会重复。",
                      "After writing, the lossless file joins the library like a new download; if the album already has the song, only the better file stays. The iPod entry takes the file's tags so syncing won't add it twice."))
            Toggle(isOn: Binding(get: { upgrade.fillAlbumInfo || upgrade.organizeIntoLibrary }, set: { upgrade.fillAlbumInfo = $0 })) {
                Text(L.t("补全专辑信息和封面", "Fill in album info & artwork")).font(.system(size: 12)).foregroundStyle(palette.ink2)
            }
            .toggleStyle(.checkbox)
            .disabled(upgrade.organizeIntoLibrary)
            .help(L.t("用 Apple Music 的专辑名、曲序、年份和封面替换空白信息。整理进曲库时总是补全。", "Use Apple Music's album, track number, year and artwork. Always on when adding to the library."))
    }

    private func tabRow(compact: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(Segment.allCases, id: \.self) { value in
                let count = count(value)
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
                Button(L.t("选推荐", "Recommended")) { withAnimation(Motion.snappy) { upgrade.selectRecommended() } }
                    .buttonStyle(QuietButtonStyle())
                    .help(L.t("低于 256 kbps、匹配可靠且不重复的歌。", "Under 256 kbps, confidently matched, not duplicates."))
                Button(L.t("全选", "All")) { withAnimation(Motion.snappy) { upgrade.selection = Set(upgrade.ready.map(\.dbid)) } }
                    .buttonStyle(QuietButtonStyle())
                Button(L.t("清空", "None")) { withAnimation(Motion.snappy) { upgrade.selection = [] } }
                    .buttonStyle(QuietButtonStyle())
            }
            if segment == .duplicates {
                Button(L.t("清理 \(upgrade.duplicateCount) 首重复…", "Remove \(upgrade.duplicateCount) duplicates…")) {
                    withAnimation(Motion.spring) { app.duplicateConfirm = true }
                }
                .buttonStyle(PrimaryButtonStyle(height: 28))
                .disabled(!app.canMergeDuplicates)
            }
        }
    }

    @ViewBuilder private var list: some View {
        let rows = items(segment)
        if segment == .duplicates {
            LazyVStack(spacing: 0) {
                ForEach(upgrade.duplicateGroups) { DuplicateRow(group: $0) }
            }
        } else if rows.isEmpty {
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

/// Reports whether the segment bar has scrolled above `line`.
private struct UpgradeBarTracker: ViewModifier {
    let barTop: CGFloat
    let line: CGFloat
    let action: (Bool) -> Void
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: Bool.self, of: { barTop - $0.contentOffset.y < line }) { _, past in action(past) }
        } else {
            content.onPreferenceChange(UpgradeBarOffsetKey.self) { offset in action(offset < line) }
        }
    }
}

private struct UpgradeBarOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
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
        if duplicate { parts.append(L.t("iPod 上已有更好的一份", "a better copy is already on the iPod")) }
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
                    if app.upgrade.organizeIntoLibrary {
                        note("music.note.house", L.t("无损文件放进 Mac 曲库（同一首只留音质更好的，旧的进废纸篓）；iPod 上的歌名、专辑、曲序等改成和文件一致。",
                                                     "The lossless files join the Mac library (only the better copy of a song stays; the other goes to the Trash). The iPod entries take the files' tags."))
                    } else if app.upgrade.fillAlbumInfo {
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

// MARK: Duplicates

private struct DuplicateRow: View {
    let group: DuplicateGroup
    @Environment(\.palette) private var palette

    private func spec(_ track: IPodTrack) -> String {
        let format = DuplicateFinder.lossless(track) ? L.t("无损", "Lossless") : (track.bitrate ?? 0) > 0 ? "\(track.bitrate ?? 0)k" : L.t("有损", "Lossy")
        var parts = [format, track.hasAlbum ? track.album : L.t("无专辑", "No album")]
        if !track.hasArtwork { parts.append(L.t("无封面", "No artwork")) }
        if track.plays > 0 { parts.append(L.t("\(track.plays) 次", "\(track.plays)×")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.keep.title).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1)
                Text(group.keep.artist).font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(1)
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.ink).frame(width: 12)
                    Text(L.t("保留：", "Keep: ") + spec(group.keep)).font(.system(size: 12)).foregroundStyle(palette.ink).lineLimit(1)
                }
                ForEach(group.drop) { track in
                    HStack(spacing: 6) {
                        Image(systemName: "minus").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.ink3).frame(width: 12)
                        Text(L.t("移除：", "Remove: ") + spec(track)).font(.system(size: 12)).foregroundStyle(palette.ink3).lineLimit(1)
                    }
                }
            }
            .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

struct DuplicateSheet: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette

    var body: some View {
        let count = app.upgrade.duplicateCount
        let busy = app.upgrade.activity == .merging
        ModalCard(onDismiss: { if !busy { app.duplicateConfirm = false } }) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "square.on.square").font(.system(size: 20, weight: .medium)).foregroundStyle(palette.ink)
                    .frame(width: 44, height: 44).background(Circle().fill(palette.field))
                Text(L.t("从 iPod 移除 \(count) 首重复的歌？", "Remove \(L.songs(count)) duplicates from the iPod?"))
                    .font(.system(size: 18, weight: .semibold)).tracking(-0.3).foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                Text(L.t("\(app.upgrade.duplicateGroups.count) 首歌各留一份", "One copy of each of \(L.songs(app.upgrade.duplicateGroups.count)) stays"))
                    .font(.system(size: 12)).foregroundStyle(palette.ink2).padding(.top, 4)
                VStack(alignment: .leading, spacing: 10) {
                    note("star", L.t("留下音质最好的一份；音质相同时留有封面和专辑信息的。", "The best-sounding copy stays; on a tie, the one with artwork and album info."))
                    note("arrow.triangle.merge", L.t("移除的那份的播放次数加到保留的那份上，评分取最高，所在的播放列表也换成保留的那份。", "Play counts of removed copies are added to the kept one, the best rating wins, and playlists point to the kept copy."))
                    note("music.note.house", L.t("和 Mac 曲库对应的那份不会被移除，否则下次同步又会加回来。", "Copies that stand for Mac library songs stay, or the next sync would add them back."))
                    note("laptopcomputer", L.t("移除前把文件拷贝到 Mac 的 “iPod Exports”，并备份 iPod 数据库。", "Removed files are copied to “iPod Exports” and the iPod database is backed up first."))
                }
                .padding(.top, 20)
                HStack(spacing: 10) {
                    Spacer()
                    Button(L.t("取消", "Cancel")) { app.duplicateConfirm = false }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                        .disabled(busy)
                    Button { app.confirmDuplicateMerge() } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(busy ? L.t("正在清理", "Removing") : L.t("移除重复", "Remove"))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 34))
                    .disabled(busy || !app.canMergeDuplicates)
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
