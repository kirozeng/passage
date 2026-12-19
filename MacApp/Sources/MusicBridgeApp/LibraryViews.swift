import AppKit
import SwiftUI

/// Album wall sizing, shared by the library grid and the iPod rows.
enum AlbumGrid {
    static let minimum: CGFloat = 138, maximum: CGFloat = 190, spacing: CGFloat = 26, rowSpacing: CGFloat = 34
    /// Caption under a cover plus the gap to the next row (estimate for list sizing).
    static let captionAndSpacing: CGFloat = 80
    static let columns = [GridItem(.adaptive(minimum: minimum, maximum: maximum), spacing: spacing, alignment: .top)]

    /// What `columns` produces at `width`: as many minimum-width columns as fit, each up to the maximum.
    static func layout(width: CGFloat) -> (count: Int, size: CGFloat) {
        let count = max(1, Int((width + spacing) / (minimum + spacing)))
        return (count, min(maximum, (width - spacing * CGFloat(count - 1)) / CGFloat(count)))
    }
}

/// Left column: title, filter and the album wall grouped by artist.
struct LibraryColumn: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var wallScroll = ScrollMetrics()

    private var showingDetail: Bool { app.openAlbum != nil || (app.upgradeOpen && app.source == .ipod) }

    var body: some View {
        ZStack {
            // Keep the wall mounted underneath detail pages so its scroll position
            // is preserved when returning from an album or the upgrade view.
            wall
                .allowsHitTesting(!showingDetail)
                .disabled(showingDetail)
                .accessibilityHidden(showingDetail)
                .opacity(showingDetail ? 0 : 1)
            if let ref = app.openAlbum {
                AlbumDetail(app: app, ref: ref)
                    .id(ref)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.985)), removal: .opacity))
            } else if app.upgradeOpen && app.source == .ipod {
                UpgradePage(app: app)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.985)), removal: .opacity))
            }
        }
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.openAlbum)
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.upgradeOpen)
    }

    private var wall: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if app.source == .ipod {
                        IPodContent(app: app, open: { open(.ipod($0)) })
                            .transition(.opacity)
                    } else {
                        libraryContent.transition(.opacity)
                    }
                }
                .padding(.horizontal, 48)
                .padding(.top, 92)
                .padding(.bottom, 130)
                .background(ScrollProbe(metrics: wallScroll))
                .id(Self.top)
                .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.filter)
                .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.source)
                .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.library.albums.map(\.id))
            }
            // Past the big title, the tabs and filter move up beside the link field.
            .onAppear {
                wallScroll.track(past: 150) { next in
                    if next != app.headerCollapsed { withAnimation(Motion.pick(Motion.snappy, reduced: reduceMotion)) { app.headerCollapsed = next } }
                }
            }
            // Soft dissolve at both edges instead of a hard line.
            .mask(
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black.opacity(0.35), location: 0.06),
                    .init(color: .black, location: 0.13), .init(color: .black, location: 0.86),
                    .init(color: .black.opacity(0.35), location: 0.94), .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            )
            .overlay(alignment: .trailing) {
                FastScrollBar(metrics: wallScroll).padding(.top, Toolbar.height + 10).padding(.bottom, 28).padding(.trailing, 4)
            }
            // A new tab, filter or search starts at the top instead of mid-list.
            .onChange(of: app.source) { _, _ in scrollToTop(proxy, animated: false) }
            .onChange(of: app.filter) { _, _ in if app.headerCollapsed { scrollToTop(proxy) } }
            .onChange(of: app.ipodQuery) { _, _ in if app.headerCollapsed { scrollToTop(proxy, animated: false) } }
            .onChange(of: app.scrollTopRequest) { _, _ in scrollToTop(proxy) }
            .onDisappear { app.headerCollapsed = false }
            .background {
                if !showingDetail {
                    Button("") { scrollToTop(proxy) }
                        .keyboardShortcut(.upArrow, modifiers: .command)
                        .opacity(0).allowsHitTesting(false)
                }
            }
        }
    }

    private static let top = "wall-top"

    private func scrollToTop(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated {
            withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { proxy.scrollTo(Self.top, anchor: .top) }
        } else {
            proxy.scrollTo(Self.top, anchor: .top)
        }
    }

    @ViewBuilder private var libraryContent: some View {
        VStack(alignment: .leading, spacing: 0) {
                if app.model.busy && app.activeDownloadID == nil {
                    FetchingCard(fraction: app.downloadFraction)
                        .frame(width: 160)
                        .padding(.top, 34)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
                ForEach(Array(app.sections.enumerated()), id: \.element.artist) { index, section in
                    sectionView(section.artist, section.albums, index: index)
                }
                if app.sections.isEmpty && app.library.loaded {
                    Text(app.filter == .onDevice ? L.t("还没有专辑完整同步到 iPod。", "No album is fully on the iPod yet.")
                                                 : L.t("全部都在 iPod 上了。", "Everything is already on the iPod."))
                        .font(.system(size: 13)).foregroundStyle(palette.ink2)
                        .padding(.top, 60).frame(maxWidth: .infinity)
                        .transition(.opacity)
                }
        }
    }

    private func open(_ ref: AlbumRef) {
        app.hoverCover(nil)
        withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { app.openAlbum = ref }
    }

    private var hasIPodLibrary: Bool { app.model.device != nil && app.model.deviceScanned }

    private func tab(_ source: LibrarySource, _ title: String) -> some View {
        Button {
            withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { app.source = source }
        } label: {
            Text(title)
                .font(.system(size: 44, weight: .bold)).tracking(-1.4)
                .foregroundStyle(app.source == source ? palette.ink : palette.ink3.opacity(0.7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }


    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    tab(.library, L.t("曲库", "Library"))
                    if hasIPodLibrary { tab(.ipod, "iPod").transition(.opacity.combined(with: .offset(x: -8))) }
                }
                .animation(Motion.spring, value: hasIPodLibrary)
                Text(app.source == .ipod ? ipodMeta : meta).font(.system(size: 12)).foregroundStyle(palette.ink2)
                    .contentTransition(.numericText())
            }
            Spacer()
            if app.source == .library { FilterControl(app: app).transition(.opacity) } else { IPodSearchField(app: app).transition(.opacity) }
        }
    }

    private var meta: String {
        let albums = app.library.albums
        let songs = albums.reduce(0) { $0 + $1.trackCount }
        let bytes = albums.reduce(Int64(0)) { $0 + $1.bytes }
        guard !albums.isEmpty else { return L.t("还没有下载的音乐", "Nothing downloaded yet") }
        return [L.albums(albums.count), L.songs(songs), L.gb(bytes)].joined(separator: " · ")
    }

    private var ipodMeta: String {
        let tracks = app.library.deviceTracks
        return [L.albums(app.ipodAlbums.count), L.songs(tracks.count), L.gb(tracks.reduce(Int64(0)) { $0 + $1.size })].joined(separator: " · ")
    }

    private func sectionView(_ artist: String, _ albums: [LibraryAlbum], index: Int) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                Text(artist).font(.system(size: 24, weight: .semibold)).tracking(-0.5).foregroundStyle(palette.ink)
                Spacer()
                Text(sectionMeta(albums)).font(.system(size: 12)).foregroundStyle(palette.ink3)
            }
            LazyVGrid(columns: AlbumGrid.columns, alignment: .leading, spacing: AlbumGrid.rowSpacing) {
                ForEach(albums) { album in
                    AlbumCard(album: album, state: app.state(of: album),
                              fraction: album.id == app.activeDownloadID ? app.downloadFraction : 1,
                              onOpen: { open(.local(album.id)) }) { hovering in
                        if !showingDetail { app.hoverCover(hovering ? album.cover : nil) }
                    }
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                }
            }
        }
        .padding(.top, 46)
    }

    private func sectionMeta(_ albums: [LibraryAlbum]) -> String {
        if albums.allSatisfy(\.isPlaylist) {
            return L.t("\(albums.count) 个歌单", albums.count == 1 ? "1 playlist" : "\(albums.count) playlists")
        }
        let years = albums.compactMap(\.year)
        let span: String
        if let lo = years.min(), let hi = years.max() { span = lo == hi ? "\(lo) · " : "\(lo)–\(hi) · " } else { span = "" }
        return span + L.albums(albums.count)
    }
}

/// A single album: cover with its own coloured glow, title, year/count and a sync mark.
/// Every card reserves the same square for its artwork (portrait covers sit in it
/// bottom-left), so captions line up across a row.
struct AlbumCard: View {
    let album: LibraryAlbum
    let state: AlbumSyncState
    let fraction: Double
    var onOpen: () -> Void = {}
    let onHover: (Bool) -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var appeared: Bool

    init(album: LibraryAlbum, state: AlbumSyncState, fraction: Double, onOpen: @escaping () -> Void = {}, onHover: @escaping (Bool) -> Void) {
        self.album = album; self.state = state; self.fraction = fraction; self.onOpen = onOpen; self.onHover = onHover
        _appeared = State(initialValue: AlbumCard.seen.contains(album.id))
    }

    /// Cards animate in once per album per launch, not every time the lazy grid recreates them.
    @MainActor private static var seen: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottomLeading) { art }
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                HStack(spacing: 6) {
                    Text(caption).font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(1)
                        .contentTransition(.numericText())
                    Spacer(minLength: 4)
                    if state == .needsDecision, let bits = album.spec?.bits {
                        Text("\(bits)-bit").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.amber)
                    }
                    SyncMark(state: state)
                }
            }
            .padding(.top, 12)
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 10)
        .onAppear {
            guard !appeared else { return }
            AlbumCard.seen.insert(album.id)
            withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { appeared = true }
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .onHover { inside in
            withAnimation(Motion.pick(.spring(response: 0.38, dampingFraction: 0.78), reduced: reduceMotion)) { hovering = inside }
            onHover(inside)
        }
        .help(album.folder.path)
        .contextMenu {
            Button(L.t("查看歌曲", "Show Songs")) { onOpen() }
            Button(L.t("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([album.folder]) }
        }
    }

    private var caption: String {
        if state == .downloading {
            let done = Int((fraction * Double(max(album.trackCount, 1))).rounded(.down))
            return L.t("下载中 · \(done)", "Downloading · \(done)")
        }
        return [album.year.map(String.init), L.songs(album.trackCount)].compactMap { $0 }.joined(separator: " · ")
    }

    private var downloading: Bool { state == .downloading }
    private var develop: Double { downloading ? max(0.05, fraction) : 1 }

    private var art: some View {
        CoverImage(url: album.cover, contentMode: .fit)
            .saturation(develop)
            .blur(radius: downloading ? (1 - develop) * 12 : 0)
            .opacity(0.25 + 0.75 * develop)
            .overlay(alignment: .bottom) { hoverSpec }
            .overlay(alignment: .bottomLeading) {
                if downloading {
                    GeometryReader { geo in
                        Rectangle().fill(.white).frame(width: geo.size.width * fraction, height: 2)
                            .shadow(color: .white, radius: 5)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
            // Pre-blurred bloom behind the cover; sized so its colour sits just under the artwork.
            .background {
                GeometryReader { geo in
                    CoverBloom(url: album.cover)
                        .frame(width: geo.size.width * 2.1, height: geo.size.height * 2.1)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2 + (hovering ? 16 : 10))
                        .opacity((hovering ? palette.glowOpacity + 0.3 : palette.glowOpacity) * develop)
                }
            }
            .scaleEffect(hovering ? 1.045 : 1, anchor: .bottom)
            .offset(y: hovering ? -3 : 0)
            .animation(.easeOut(duration: 0.6), value: develop)
    }

    private var hoverSpec: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let spec = album.spec {
                Text("\(spec.codec.uppercased()) \(spec.bits.map { "\($0)-bit / " } ?? "")\(String(format: "%g", Double(spec.rate) / 1000)) kHz")
            }
            Text(L.mb(album.bytes) + (album.artist.contains(", ") ? " · " + album.artist : ""))
                .lineLimit(1)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.bottom, 9).padding(.top, 30)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        .opacity(hovering ? 1 : 0)
        .offset(y: hovering ? 0 : 4)
    }
}

/// The iPod tab: its albums as a wall, then every other song as a selectable list.
struct IPodContent: View {
    @ObservedObject var app: AppState
    let open: (String) -> Void
    @Environment(\.palette) private var palette

    /// Measured width of the column, for laying albums out in rows.
    @State private var width: CGFloat = 0

    private enum Row: Identifiable {
        case banner, albumsTitle(Int), albums([IPodAlbum], first: Bool), songsTitle(Int), songs([IPodTrack]), empty
        var id: String {
            switch self {
            case .banner: return "banner"
            case .albumsTitle: return "albums-title"
            case .albums(let list, _): return "albums-" + (list.first?.id ?? "")
            case .songsTitle: return "songs-title"
            case .songs(let list): return "songs-" + (list.first?.dbid ?? "")
            case .empty: return "empty"
            }
        }
    }

    private var layout: (count: Int, size: CGFloat) { AlbumGrid.layout(width: width) }

    // One lazy list for albums and songs. A lazy grid followed by a lazy list
    // re-estimates the grid when its last row leaves the screen and throws the
    // scroll position back by thousands of points.
    private var rows: [Row] {
        let albums = app.ipodSections.flatMap(\.albums), loose = app.ipodLooseTracks
        var rows: [Row] = []
        if app.ipodQuery.isEmpty { rows.append(.banner) }
        if !albums.isEmpty {
            rows.append(.albumsTitle(albums.count))
            let count = layout.count
            for start in stride(from: 0, to: albums.count, by: count) {
                rows.append(.albums(Array(albums[start..<min(start + count, albums.count)]), first: start == 0))
            }
        }
        if !loose.isEmpty {
            rows.append(.songsTitle(loose.count))
            // Songs go in blocks about as tall as a row of albums, so the list's
            // estimate for rows not built yet stays close and the scroll bar holds still.
            let block = max(1, Int(((layout.size + AlbumGrid.captionAndSpacing) / IPodSongRow.height).rounded()))
            for start in stride(from: 0, to: loose.count, by: block) {
                rows.append(.songs(Array(loose[start..<min(start + block, loose.count)])))
            }
        }
        if albums.isEmpty && loose.isEmpty { rows.append(.empty) }
        return rows
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if width > 0 {
                ForEach(rows) { row in view(for: row) }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
    }

    @ViewBuilder private func view(for row: Row) -> some View {
        switch row {
        case .banner:
            UpgradeBanner(app: app)
        case .albumsTitle(let count):
            sectionTitle(L.t("专辑", "Albums"), L.albums(count))
        case .albums(let list, let first):
            let size = layout.size
            HStack(alignment: .top, spacing: AlbumGrid.spacing) {
                ForEach(list) { album in
                    IPodAlbumCard(album: album, canRemove: app.canModifyIPod,
                                  onOpen: { open(album.id) },
                                  onRemove: { app.requestRemoval(album.tracks, title: album.title) })
                        .frame(width: size)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, first ? 20 : AlbumGrid.rowSpacing)
        case .songsTitle(let count):
            sectionTitle(L.t("其他歌曲", "Other Songs"), L.songs(count)).padding(.bottom, 12)
        case .songs(let list):
            VStack(spacing: 0) {
                ForEach(list) { track in
                    IPodSongRow(track: track, selected: app.ipodSelection.contains(track.dbid), canRemove: app.canModifyIPod) {
                        withAnimation(Motion.snappy) {
                            if app.ipodSelection.contains(track.dbid) { app.ipodSelection.remove(track.dbid) } else { app.ipodSelection.insert(track.dbid) }
                        }
                    } onRemove: { app.requestRemoval([track], title: track.title) }
                }
            }
        case .empty:
            VStack(spacing: 10) {
                Image(systemName: app.ipodQuery.isEmpty ? "music.note.list" : "magnifyingglass")
                    .font(.system(size: 28)).foregroundStyle(palette.ink3)
                Text(emptyTitle).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.ink)
                Text(emptyDetail).font(.system(size: 12)).foregroundStyle(palette.ink2)
                    .multilineTextAlignment(.center).frame(maxWidth: 360)
                if app.library.readingDevice {
                    ProgressView().controlSize(.small)
                } else if app.model.device != nil {
                    Button(L.t("刷新设备", "Refresh device")) { app.model.requestDeviceRefresh() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                }
            }
            .padding(.top, 60).frame(maxWidth: .infinity)
        }
    }

    private var emptyTitle: String {
        if !app.ipodQuery.isEmpty { return L.t("没有找到匹配的歌曲", "No matching songs") }
        if app.library.readingDevice { return L.t("正在读取 iPod 曲库", "Reading the iPod library") }
        return L.t("这台 iPod 还没有歌曲", "This iPod has no songs yet")
    }

    private var emptyDetail: String {
        if !app.ipodQuery.isEmpty { return L.t("换一个歌名或歌手关键词试试。", "Try another title or artist keyword.") }
        if app.model.device?.hasNativeDatabase == false { return L.t("设备已连接，但尚未建立可浏览的原生音乐库；可以从右侧选择导入方式。", "The device is connected, but no browsable native library exists yet. Choose an import mode on the right.") }
        return L.t("同步完成后，歌曲会出现在这里。", "Songs will appear here after the first sync.")
    }

    private func sectionTitle(_ title: String, _ meta: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 24, weight: .semibold)).tracking(-0.5).foregroundStyle(palette.ink)
            Spacer()
            Text(meta).font(.system(size: 12)).foregroundStyle(palette.ink3)
        }
        .padding(.top, 46)
    }
}

private struct IPodSongRow: View {
    static let height: CGFloat = 38
    let track: IPodTrack
    let selected: Bool
    let canRemove: Bool
    let onToggle: () -> Void
    let onRemove: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().strokeBorder(palette.ink3, lineWidth: 1).opacity(selected ? 0 : (hovering ? 1 : 0.35))
                if selected {
                    Circle().fill(palette.ink)
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(palette.buttonInk)
                }
            }
            .frame(width: 16, height: 16)
            Text(track.title.isEmpty ? L.t("未命名", "Untitled") : track.title)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(track.artist).font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(L.fileSize(track.size)).font(.system(size: 11)).foregroundStyle(palette.ink3).monospacedDigit()
                .frame(width: 64, alignment: .trailing)
            Text(track.plays > 0 ? L.t("\(track.plays) 次", "\(track.plays)×") : "").font(.system(size: 11)).foregroundStyle(palette.ink3).monospacedDigit()
                .frame(width: 48, alignment: .trailing)
                .help(L.t("在 iPod 上播放的次数", "Plays on the iPod"))
            Text(track.duration > 0 ? L.duration(ms: track.duration) : "").font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(palette.ink2).frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 12).frame(height: Self.height)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selected ? palette.ink.opacity(palette.dark ? 0.1 : 0.07) : hovering ? palette.field : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L.t("从 iPod 删除", "Remove from iPod"), action: onRemove).disabled(!canRemove)
        }
    }
}

/// Search box shown in place of the filter on the iPod tab.
struct IPodSearchField: View {
    @ObservedObject var app: AppState
    var width: CGFloat = 200
    @Environment(\.palette) private var palette
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.ink3)
            TextField(L.t("搜索 iPod", "Search iPod"), text: $app.ipodQuery)
                .textFieldStyle(.plain).font(.system(size: 12))
            if !app.ipodQuery.isEmpty {
                Button { app.ipodQuery = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(palette.ink3)
            }
        }
        .padding(.horizontal, 11).frame(width: width, height: 30)
        .background(Capsule().fill(palette.field))
    }
}

/// Floating bar for the songs ticked on the iPod tab.
struct SelectionBar: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    var body: some View {
        let tracks = app.library.deviceTracks.filter { app.ipodSelection.contains($0.dbid) }
        HStack(spacing: 14) {
            Text(L.t("已选 \(tracks.count) 首", "\(tracks.count) selected")).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                .contentTransition(.numericText())
            Text(L.mb(tracks.reduce(0) { $0 + $1.size })).font(.system(size: 12)).foregroundStyle(palette.ink2)
            Spacer(minLength: 10)
            Button(L.t("取消选择", "Deselect")) { withAnimation(Motion.snappy) { app.ipodSelection = [] } }
                .buttonStyle(QuietButtonStyle())
            Button { app.requestRemoval(tracks, title: L.t("所选歌曲", "Selected songs")) } label: {
                Label(L.t("从 iPod 删除", "Remove from iPod"), systemImage: "trash")
            }
            .buttonStyle(DestructiveButtonStyle())
            .disabled(!app.canModifyIPod)
        }
        .floatingPill()
    }
}

/// An album on the iPod: same proportions as the library cards.
struct IPodAlbumCard: View {
    let album: IPodAlbum
    let canRemove: Bool
    let onOpen: () -> Void
    let onRemove: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    Group {
                        if album.cover != nil { CoverImage(url: album.cover, contentMode: .fit) }
                        else { ArtworkPlaceholder(title: album.title).aspectRatio(1, contentMode: .fit) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
                    .background {
                        if album.cover != nil {
                            GeometryReader { geo in
                                CoverBloom(url: album.cover)
                                    .frame(width: geo.size.width * 2.1, height: geo.size.height * 2.1)
                                    .position(x: geo.size.width / 2, y: geo.size.height / 2 + (hovering ? 16 : 10))
                                    .opacity(hovering ? palette.glowOpacity + 0.3 : palette.glowOpacity)
                            }
                        }
                    }
                    .scaleEffect(hovering ? 1.045 : 1, anchor: .bottom)
                    .offset(y: hovering ? -3 : 0)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                Text([album.year.map(String.init), L.songs(album.tracks.count)].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(1)
            }
            .padding(.top, 12)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { inside in withAnimation(Motion.pick(.spring(response: 0.38, dampingFraction: 0.78), reduced: reduceMotion)) { hovering = inside } }
        .contextMenu {
            Button(L.t("查看歌曲", "Show Songs"), action: onOpen)
            Button(L.t("从 iPod 删除专辑…", "Remove Album from iPod…"), action: onRemove).disabled(!canRemove)
        }
    }
}

/// Shown at the top of the wall while a new link is being resolved.
struct FetchingCard: View {
    let fraction: Double
    @Environment(\.palette) private var palette
    @State private var shimmer = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(palette.track)
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    LinearGradient(colors: [.clear, Color.white.opacity(0.12), .clear], startPoint: .leading, endPoint: .trailing)
                        .offset(x: shimmer ? 160 : -160)
                )
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(L.t("正在获取…", "Fetching…")).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: false)) { shimmer = true } }
    }
}

/// 全部 / 待同步 / 已在 iPod. Each instance animates its own selection.
struct FilterControl: View {
    @ObservedObject var app: AppState
    var small = false
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ns

    var body: some View {
        let pendingSongs = app.library.albums.reduce(0) { $0 + max(0, $1.trackCount - $1.onDevice) }
        let onSongs = app.library.albums.reduce(0) { $0 + min($1.onDevice, $1.trackCount) }
        // Counts only mean something once the iPod's track list has been read.
        let known = app.model.deviceScanned && !app.library.readingDevice
        HStack(spacing: 2) {
            button(.all, L.t("全部", "All"), nil)
            button(.pending, L.t("待同步", "To sync"), known ? pendingSongs : nil)
            button(.onDevice, L.t("已在 iPod", "On iPod"), known ? onSongs : nil)
        }
        .padding(small ? 2 : 3)
        .background(Capsule().fill(palette.field))
        .fixedSize()
    }

    private func button(_ filter: AppState.Filter, _ title: String, _ count: Int?) -> some View {
        let selected = app.filter == filter
        return Button {
            withAnimation(Motion.pick(Motion.snappy, reduced: reduceMotion)) { app.filter = filter }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                if let count, count > 0 { Text("\(count)").opacity(0.6).contentTransition(.numericText()) }
            }
            .font(.system(size: small ? 11.5 : 12, weight: .medium))
            .foregroundStyle(selected ? palette.buttonInk : palette.ink2)
            .padding(.horizontal, small ? 9 : 11).frame(height: small ? 22 : 24)
            .background {
                if selected { Capsule().fill(palette.button).matchedGeometryEffect(id: "filter", in: ns) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 曲库 / iPod in toolbar size, shown once the big title has scrolled away.
struct SourceTabs: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            tab(.library, L.t("曲库", "Library"))
            if app.model.device != nil && app.model.deviceScanned { tab(.ipod, "iPod") }
        }
        .fixedSize()
    }

    private func tab(_ source: LibrarySource, _ title: String) -> some View {
        Button {
            withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { app.source = source }
        } label: {
            Text(title).font(.system(size: 15, weight: .bold)).tracking(-0.3)
                .foregroundStyle(app.source == source ? palette.ink : palette.ink3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
