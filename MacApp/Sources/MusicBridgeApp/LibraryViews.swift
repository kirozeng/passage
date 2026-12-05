import AppKit
import SwiftUI

/// Left column: title, filter and the album wall grouped by artist.
struct LibraryColumn: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNS

    private let columns = [GridItem(.adaptive(minimum: 138, maximum: 190), spacing: 26, alignment: .top)]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                header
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
            .padding(.horizontal, 48)
            .padding(.top, 92)
            .padding(.bottom, 130)
            .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.filter)
            .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.library.albums.map(\.id))
        }
        // Soft dissolve at both edges instead of a hard line.
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black.opacity(0.35), location: 0.06),
                .init(color: .black, location: 0.13), .init(color: .black, location: 0.86),
                .init(color: .black.opacity(0.35), location: 0.94), .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        )
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L.t("曲库", "Library"))
                    .font(.system(size: 44, weight: .bold)).tracking(-1.4)
                    .foregroundStyle(palette.ink)
                Text(meta).font(.system(size: 12)).foregroundStyle(palette.ink2)
                    .contentTransition(.numericText())
            }
            Spacer()
            filterControl
        }
    }

    private var meta: String {
        let albums = app.library.albums
        let songs = albums.reduce(0) { $0 + $1.trackCount }
        let bytes = albums.reduce(Int64(0)) { $0 + $1.bytes }
        guard !albums.isEmpty else { return L.t("还没有下载的音乐", "Nothing downloaded yet") }
        return [L.albums(albums.count), L.songs(songs), L.gb(bytes)].joined(separator: " · ")
    }

    private var filterControl: some View {
        let pendingSongs = app.library.albums.reduce(0) { $0 + max(0, $1.trackCount - $1.onDevice) }
        let onSongs = app.library.albums.reduce(0) { $0 + min($1.onDevice, $1.trackCount) }
        // Counts only mean something once the iPod's track list has been read.
        let known = app.model.deviceScanned && !app.library.readingDevice
        return HStack(spacing: 2) {
            filterButton(.all, L.t("全部", "All"), nil)
            filterButton(.pending, L.t("待同步", "To sync"), known ? pendingSongs : nil)
            filterButton(.onDevice, L.t("已在 iPod", "On iPod"), known ? onSongs : nil)
        }
        .padding(3)
        .background(Capsule().fill(palette.field))
    }

    private func filterButton(_ filter: AppState.Filter, _ title: String, _ count: Int?) -> some View {
        let selected = app.filter == filter
        return Button {
            withAnimation(Motion.pick(Motion.snappy, reduced: reduceMotion)) { app.filter = filter }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                if let count, count > 0 { Text("\(count)").opacity(0.6).contentTransition(.numericText()) }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(selected ? palette.buttonInk : palette.ink2)
            .padding(.horizontal, 11).frame(height: 24)
            .background {
                if selected { Capsule().fill(palette.button).matchedGeometryEffect(id: "filter", in: filterNS) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sectionView(_ artist: String, _ albums: [LibraryAlbum], index: Int) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                Text(artist).font(.system(size: 24, weight: .semibold)).tracking(-0.5).foregroundStyle(palette.ink)
                Spacer()
                Text(sectionMeta(albums)).font(.system(size: 12)).foregroundStyle(palette.ink3)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 34) {
                ForEach(albums) { album in
                    AlbumCard(album: album, state: app.state(of: album),
                              fraction: album.id == app.activeDownloadID ? app.downloadFraction : 1) { hovering in
                        withAnimation(Motion.soft) { app.focusCover = hovering ? album.cover : nil }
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
struct AlbumCard: View {
    let album: LibraryAlbum
    let state: AlbumSyncState
    let fraction: Double
    let onHover: (Bool) -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            art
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
        .onAppear { withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { appeared = true } }
        .onHover { inside in
            withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { hovering = inside }
            onHover(inside)
        }
        .help(album.folder.path)
        .contextMenu {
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

    private var develop: Double { state == .downloading ? max(0.05, fraction) : 1 }

    private var art: some View {
        ZStack {
            // Glow: the cover itself, blurred, sitting underneath.
            CoverImage(url: album.cover, size: 160)
                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .scaleEffect(0.86)
                .offset(y: hovering ? 16 : 10)
                .blur(radius: 22)
                .saturation(1.7)
                .opacity((hovering ? palette.glowOpacity + 0.25 : palette.glowOpacity) * develop)

            CoverImage(url: album.cover)
                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                .saturation(develop)
                .blur(radius: (1 - develop) * 12)
                .opacity(0.25 + 0.75 * develop)
                .overlay(alignment: .bottom) { hoverSpec }
                .overlay(alignment: .bottomLeading) {
                    if state == .downloading {
                        GeometryReader { geo in
                            Rectangle().fill(.white).frame(width: geo.size.width * fraction, height: 2)
                                .shadow(color: .white, radius: 5)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
        }
        .scaleEffect(hovering ? 1.015 : 1)
        .offset(y: hovering ? -4 : 0)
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
