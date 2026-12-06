import AVFoundation
import AppKit
import SwiftUI

/// One row of the song list, for either a downloaded album or an iPod album.
private struct SongRow: Identifiable {
    let id: String
    let number: Int
    let title: String
    let artist: String?
    let duration: Int?          // ms
    let spec: String?
    let bytes: Int64?
    let needsDecision: Bool
    let onIPod: IPodTrack?
    let file: URL?

    /// Everything that doesn't earn a column, shown on hover.
    var details: String {
        var lines: [String] = []
        if let file { lines.append(file.lastPathComponent) } else if let path = onIPod?.path { lines.append(path) }
        if let track = onIPod {
            if let added = track.added { lines.append(L.t("加入 iPod：", "Added to iPod: ") + SongRow.dates.string(from: added)) }
            if let played = track.lastPlayed { lines.append(L.t("上次播放：", "Last played: ") + SongRow.dates.string(from: played)) }
        }
        return lines.joined(separator: "\n")
    }

    static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

/// Fixed column widths so every row and the header line up.
private enum SongColumns {
    static let number: CGFloat = 22
    static let format: CGFloat = 132
    static let size: CGFloat = 58
    static let plays: CGFloat = 40
    static let duration: CGFloat = 44
    static let status: CGFloat = 18
    static let spacing: CGFloat = 12
}

/// The album page: large cover, facts, and the song list. Opens in place of the wall.
struct AlbumDetail: View {
    @ObservedObject var app: AppState
    let ref: AlbumRef
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var durations: [String: Int] = [:]
    @State private var shown = false

    private var local: LibraryAlbum? {
        if case .local(let id) = ref { return app.library.albums.first { $0.id == id } }
        return nil
    }
    private var ipod: IPodAlbum? {
        if case .ipod(let id) = ref { return app.ipodAlbums.first { $0.id == id } }
        return nil
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            scroll
            // Pinned so it stays reachable while the song list scrolls.
            Button { close() } label: {
                Label(app.source == .ipod ? "iPod" : L.t("曲库", "Library"), systemImage: "chevron.left")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(QuietButtonStyle())
            .keyboardShortcut(.escape, modifiers: [])
            .padding(.leading, 38).padding(.top, 58)
            .opacity(shown ? 1 : 0)
        }
    }

    private var scroll: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if local != nil || ipod != nil {
                    hero
                    list.padding(.top, 34)
                } else {
                    Text(L.t("这张专辑已经不在了。", "This album is no longer here."))
                        .font(.system(size: 13)).foregroundStyle(palette.ink2).padding(.top, 40)
                }
            }
            .padding(.horizontal, 48).padding(.top, 104).padding(.bottom, 120)
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 12)
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                                     .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .onAppear { withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { shown = true } }
        .task(id: local?.id) { await loadDurations() }
    }

    private func close() { withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { app.openAlbum = nil } }

    // MARK: Hero

    private var cover: URL? { local?.cover ?? ipod?.cover }
    private var title: String { local?.title ?? ipod?.title ?? "" }
    private var artist: String { local.map { $0.isPlaylist ? L.t("歌单", "Playlist") : $0.artist } ?? ipod?.artist ?? "" }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 28) {
            // Fixed square slot; the artwork keeps its own proportions inside it.
            Color.clear
                .frame(width: 210, height: 210)
                .overlay(alignment: .bottomLeading) {
                    Group {
                        if cover != nil {
                            CoverImage(url: cover, size: 600, contentMode: .fit)
                        } else {
                            ArtworkPlaceholder(title: title).aspectRatio(1, contentMode: .fit)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
                    .background {
                        GeometryReader { geo in
                            CoverBloom(url: cover)
                                .frame(width: geo.size.width * 2.1, height: geo.size.height * 2.1)
                                .position(x: geo.size.width / 2, y: geo.size.height / 2 + 16)
                                .opacity(palette.glowOpacity + 0.15)
                        }
                    }
                }

            VStack(alignment: .leading, spacing: 6) {
                Text(app.source == .ipod ? L.t("iPod 上的专辑", "ON THE IPOD") : (local?.isPlaylist == true ? L.t("歌单", "PLAYLIST") : L.t("专辑", "ALBUM")))
                    .font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(palette.ink3)
                Text(title).font(.system(size: 30, weight: .bold)).tracking(-0.8).foregroundStyle(palette.ink)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(artist).font(.system(size: 15, weight: .medium)).foregroundStyle(palette.ink2)
                Text(facts).font(.system(size: 12)).foregroundStyle(palette.ink3).padding(.top, 2)
                actions.padding(.top, 14)
            }
            Spacer(minLength: 0)
        }
    }

    private var facts: String {
        var parts: [String] = []
        if let year = local?.year ?? ipod?.year { parts.append(String(year)) }
        parts.append(L.songs(rows.count))
        let total = rows.compactMap(\.duration).reduce(0, +)
        if total > 0 { parts.append(L.longDuration(ms: total)) }
        parts.append(L.mb(local?.bytes ?? ipod?.bytes ?? 0))
        if let spec = local?.spec { parts.append(Self.specText(spec)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var actions: some View {
        let present = rows.compactMap(\.onIPod)
        HStack(spacing: 8) {
            if let local {
                Button { NSWorkspace.shared.activateFileViewerSelecting([local.folder]) } label: {
                    Label(L.t("在访达中显示", "Show in Finder"), systemImage: "folder")
                }
                .buttonStyle(PillButtonStyle())
            }
            if !present.isEmpty {
                Button { app.requestRemoval(present, title: title) } label: {
                    Label(present.count == rows.count ? L.t("从 iPod 删除专辑", "Remove Album from iPod")
                                                      : L.t("从 iPod 删除 \(present.count) 首", "Remove \(present.count) from iPod"),
                          systemImage: "trash")
                }
                .buttonStyle(PillButtonStyle())
                .disabled(!app.canModifyIPod)
            }
        }
    }

    // MARK: Songs

    private var rows: [SongRow] {
        if let local {
            let matches = app.ipodTracks(for: local)
            return local.tracks.enumerated().map { index, url in
                let spec = index < local.trackSpecs.count ? local.trackSpecs[index] : nil
                let decision = spec.map { NativeAudioPlanner.decision(spec: $0, extension: url.pathExtension.lowercased(), profile: app.profile).0 }
                let number = Int(url.lastPathComponent.prefix { $0.isNumber }) ?? index + 1
                let bytes = index < local.trackBytes.count ? local.trackBytes[index] : nil
                return SongRow(id: url.path, number: number, title: LibraryStore.songTitle(from: url), artist: nil,
                               duration: durations[url.path],
                               spec: spec.map { Self.specText($0, bytes: bytes, duration: durations[url.path]) },
                               bytes: bytes, needsDecision: decision == .deferred,
                               onIPod: index < matches.count ? matches[index] : nil, file: url)
            }
        }
        if let ipod {
            return ipod.tracks.enumerated().map { index, track in
                SongRow(id: track.dbid, number: track.trackNumber > 0 ? track.trackNumber : index + 1, title: track.title,
                        artist: track.artist != ipod.artist && !track.artist.isEmpty ? track.artist : nil,
                        duration: track.duration > 0 ? track.duration : nil,
                        spec: Self.specText(track), bytes: track.size > 0 ? track.size : nil,
                        needsDecision: false, onIPod: track, file: nil)
            }
        }
        return []
    }

    private var list: some View {
        let rows = rows
        // Play counts come from the iPod, so the column appears only when there are any.
        let showPlays = rows.contains { ($0.onIPod?.playCount ?? 0) > 0 }
        let showStatus = app.source == .library && app.model.device != nil
        return VStack(spacing: 0) {
            SongHeader(showPlays: showPlays)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                SongRowView(row: row, index: index, showStatus: showStatus, showPlays: showPlays,
                            canRemove: app.canModifyIPod) {
                    if let track = row.onIPod { app.requestRemoval([track], title: row.title) }
                }
            }
        }
    }

    private func loadDurations() async {
        guard let local else { return }
        let urls = local.tracks
        let found = await Task.detached(priority: .utility) { () -> [String: Int] in
            var result: [String: Int] = [:]
            for url in urls {
                if let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 {
                    result[url.path] = Int(Double(file.length) / file.processingFormat.sampleRate * 1000)
                }
            }
            return result
        }.value
        withAnimation(Motion.fade) { durations = found }
    }

    static func specText(_ spec: NativeAudioSpec) -> String {
        "\(spec.codec.uppercased())\(spec.bits.map { " \($0)-bit" } ?? "") / \(String(format: "%g", Double(spec.rate) / 1000)) kHz"
    }

    /// Lossy files are described by bitrate, lossless ones by depth and rate.
    static func specText(_ spec: NativeAudioSpec, bytes: Int64?, duration: Int?) -> String {
        guard spec.bits == nil, let bytes, let duration, duration > 0 else { return specText(spec) }
        return "\(spec.codec.uppercased()) · \(Int((Double(bytes) * 8 / Double(duration)).rounded())) kbps"
    }

    static func specText(_ track: IPodTrack) -> String? {
        let type = track.filetype.lowercased()
        let codec = type.contains("lossless") ? "ALAC" : type.contains("aac") ? "AAC" : type.contains("mpeg") ? "MP3"
            : type.contains("wav") ? "WAV" : type.contains("aiff") ? "AIFF" : track.filetype.replacingOccurrences(of: " audio file", with: "")
        let lossless = ["ALAC", "WAV", "AIFF"].contains(codec)
        if !lossless, let rate = track.bitrate, rate > 0 { return "\(codec) · \(rate) kbps" }
        if track.sampleRate > 0 { return "\(codec) / \(String(format: "%g", Double(track.sampleRate) / 1000)) kHz" }
        return codec.isEmpty ? nil : codec
    }
}

private struct SongHeader: View {
    let showPlays: Bool
    @Environment(\.palette) private var palette
    var body: some View {
        HStack(spacing: SongColumns.spacing) {
            Text("#").frame(width: SongColumns.number, alignment: .trailing)
            Text(L.t("标题", "Title"))
            Spacer(minLength: 12)
            Text(L.t("格式", "Format")).frame(width: SongColumns.format, alignment: .leading)
            Text(L.t("大小", "Size")).frame(width: SongColumns.size, alignment: .trailing)
            if showPlays { Text(L.t("播放", "Plays")).frame(width: SongColumns.plays, alignment: .trailing) }
            Text(L.t("时长", "Time")).frame(width: SongColumns.duration, alignment: .trailing)
            Color.clear.frame(width: SongColumns.status, height: 1)
        }
        .font(.system(size: 10.5, weight: .semibold)).tracking(0.4).textCase(.uppercase)
        .foregroundStyle(palette.ink3)
        .padding(.horizontal, 12).frame(height: 30)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 0.5) }
    }
}

private struct SongRowView: View {
    let row: SongRow
    let index: Int
    let showStatus: Bool
    let showPlays: Bool
    let canRemove: Bool
    let onRemove: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: SongColumns.spacing) {
            Text("\(row.number)").font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(palette.ink3).frame(width: SongColumns.number, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1)
                if let artist = row.artist { Text(artist).font(.system(size: 11.5)).foregroundStyle(palette.ink2).lineLimit(1) }
            }
            Spacer(minLength: 12)
            Text(row.spec ?? "").font(.system(size: 11)).foregroundStyle(row.needsDecision ? palette.amber : palette.ink3).lineLimit(1)
                .frame(width: SongColumns.format, alignment: .leading)
                .help(row.needsDecision ? L.t("超出 iPod 能播放的规格，同步时需要你决定是否转成 16-bit", "Beyond what the iPod plays; syncing asks whether to convert to 16-bit") : "")
            Text(row.bytes.map(L.fileSize) ?? "").font(.system(size: 12)).monospacedDigit().foregroundStyle(palette.ink2)
                .frame(width: SongColumns.size, alignment: .trailing)
            if showPlays {
                Text(row.onIPod.map { $0.plays > 0 ? "\($0.plays)" : "–" } ?? "").font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(palette.ink2).frame(width: SongColumns.plays, alignment: .trailing)
            }
            Text(row.duration.map { L.duration(ms: $0) } ?? "").font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(palette.ink2).frame(width: SongColumns.duration, alignment: .trailing)
            ZStack {
                if hovering, row.onIPod != nil, canRemove {
                    Button(action: onRemove) { Image(systemName: "trash").font(.system(size: 12)) }
                        .buttonStyle(.plain).foregroundStyle(palette.ink2)
                        .help(L.t("从 iPod 删除", "Remove from iPod"))
                        .transition(.opacity)
                } else if showStatus {
                    Circle().fill(row.onIPod != nil ? palette.ink : .clear)
                        .overlay(Circle().strokeBorder(palette.ink3, lineWidth: row.onIPod != nil ? 0 : 1))
                        .frame(width: 7, height: 7)
                        .help(row.onIPod != nil ? L.t("已在 iPod 上", "On the iPod") : L.t("还没同步", "Not synced yet"))
                }
            }
            .frame(width: SongColumns.status)
        }
        .padding(.horizontal, 12).frame(height: row.artist == nil ? 40 : 48)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? palette.field : .clear))
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 0.5).padding(.leading, 48).opacity(hovering ? 0 : 1)
        }
        .contentShape(Rectangle())
        .help(row.details)
        .onHover { inside in withAnimation(Motion.fade) { hovering = inside } }
        .contextMenu {
            if let file = row.file {
                Button(L.t("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            if row.onIPod != nil {
                Button(L.t("从 iPod 删除", "Remove from iPod"), action: onRemove).disabled(!canRemove)
            }
        }
    }
}

/// Stand-in artwork for iPod albums without a matching download.
struct ArtworkPlaceholder: View {
    let title: String
    @Environment(\.palette) private var palette
    var body: some View {
        let hue = Double(abs(title.hashValue % 360)) / 360
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.35, brightness: palette.dark ? 0.42 : 0.82),
                                    Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.45, brightness: palette.dark ? 0.25 : 0.65)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(title.prefix(1)).uppercased())
                .font(.system(size: 44, weight: .bold)).foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// "Remove from iPod" confirmation.
struct RemovalSheet: View {
    @ObservedObject var app: AppState
    let request: RemovalRequest
    @Environment(\.palette) private var palette
    @State private var exportFirst = true

    private var onlyOnIPod: Int { request.tracks.filter { !app.hasLocalCopy($0) }.count }

    var body: some View {
        ModalCard(onDismiss: { if !app.removing { app.cancelRemoval() } }) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "trash").font(.system(size: 20, weight: .medium)).foregroundStyle(palette.ink)
                    .frame(width: 44, height: 44).background(Circle().fill(palette.field))
                Text(request.tracks.count == 1 ? L.t("从 iPod 删除《\(request.title)》？", "Remove “\(request.title)” from the iPod?")
                                               : L.t("从 iPod 删除 \(request.tracks.count) 首歌？", "Remove \(L.songs(request.tracks.count)) from the iPod?"))
                    .font(.system(size: 18, weight: .semibold)).tracking(-0.3).foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                Text(request.tracks.count == 1 ? L.mb(request.bytes)
                     : "\(request.title) · " + L.mb(request.bytes))
                    .font(.system(size: 12)).foregroundStyle(palette.ink2).padding(.top, 4)
                VStack(alignment: .leading, spacing: 10) {
                    if onlyOnIPod == 0 {
                        note("laptopcomputer", L.t("这些歌在这台 Mac 的曲库里都有，之后可以再同步回去。", "These songs are in the library on this Mac; you can sync them back later."))
                    } else {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(palette.amber).frame(width: 18)
                            Text(onlyOnIPod == request.tracks.count
                                 ? L.t("这些歌只在 iPod 上，Mac 上没有副本。", "These songs exist only on the iPod; this Mac has no copy.")
                                 : L.t("其中 \(onlyOnIPod) 首只在 iPod 上，Mac 上没有副本。", "\(L.songs(onlyOnIPod)) exist only on the iPod; this Mac has no copy."))
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Toggle(isOn: $exportFirst) {
                            Text(L.t("删除前先拷贝到 Mac（“iPod Exports” 文件夹）", "Copy them to this Mac first (“iPod Exports” folder)"))
                                .font(.system(size: 12)).foregroundStyle(palette.ink)
                        }
                        .toggleStyle(.checkbox)
                        .padding(.leading, 28)
                    }
                    note("checkmark.shield", L.t("删除前会备份 iPod 数据库，完成后核对曲目数。", "The iPod database is backed up first and the song count is verified."))
                }
                .padding(.top, 20)
                HStack(spacing: 10) {
                    Spacer()
                    Button(L.t("取消", "Cancel")) { app.cancelRemoval() }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                        .disabled(app.removing)
                    Button { app.confirmRemoval(exportFirst: exportFirst) } label: {
                        HStack(spacing: 8) {
                            if app.removing { ProgressView().controlSize(.small) }
                            Text(app.removing ? L.t("正在删除", "Removing")
                                 : (onlyOnIPod > 0 && !exportFirst) ? L.t("永久删除", "Delete Permanently")
                                 : (onlyOnIPod > 0 ? L.t("拷贝并删除", "Copy & Remove") : L.t("删除", "Remove")))
                        }
                    }
                    .buttonStyle(DestructiveButtonStyle())
                    .disabled(app.removing)
                }
                .padding(.top, 26)
            }
            .padding(30)
            .frame(width: 400)
        }
    }

    private func note(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(palette.ink2).frame(width: 18)
            Text(text).font(.system(size: 12)).foregroundStyle(palette.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20).frame(minHeight: 34)
            .background(Capsule().fill(Color(red: 0.86, green: 0.24, blue: 0.22)))
            .opacity(enabled ? 1 : 0.6)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}
