import Foundation

/// A link waiting its turn. Links are downloaded one at a time, in the
/// order they were pasted.
struct QueuedLink: Identifiable, Codable, Equatable {
    var id = UUID()
    let url: String
    let kind: Kind
    let name: String

    enum Kind: String, Codable { case album, song, playlist }

    /// Builds a queue entry from a pasted link, or nil when the link is not
    /// something the downloader understands.
    init?(link: URL) {
        guard PlaylistSource.identify(link.absoluteString) != nil else { return nil }
        url = link.absoluteString
        if PlaylistSource.isAppleSongURL(link) { kind = .song }
        else if PlaylistSource.isAppleAlbumURL(link) || link.path.contains("album") { kind = .album }
        else { kind = .playlist }
        name = Self.name(from: link, kind: kind)
    }

    /// Apple Music links carry a readable slug ("/album/abbey-road/1441164426");
    /// other services only have ids, so the host stands in.
    private static func name(from url: URL, kind: Kind) -> String {
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host?.contains("apple.com") == true,
           let marker = parts.firstIndex(where: { ["album", "song", "playlist"].contains($0) }),
           marker + 1 < parts.count {
            let slug = parts[marker + 1].removingPercentEncoding ?? parts[marker + 1]
            // "/album/<slug>/<id>": the slug is the name even when it is a number ("21").
            let hasID = marker + 2 < parts.count
            if !slug.hasPrefix("pl."), hasID || !slug.allSatisfy(\.isNumber) {
                let words = slug.replacingOccurrences(of: "-", with: " ")
                // Slugs are lower-cased; restore title case for Latin names.
                return words.allSatisfy(\.isASCII) ? words.capitalized : words
            }
            return L.t("Apple Music \(kind == .song ? "单曲" : kind == .album ? "专辑" : "歌单")",
                       "Apple Music \(kind == .song ? "song" : kind == .album ? "album" : "playlist")")
        }
        switch url.host?.lowercased() ?? "" {
        case let host where host.contains("163"): return L.t("网易云音乐", "NetEase Cloud Music")
        case let host where host.contains("qq.com"): return L.t("QQ 音乐", "QQ Music")
        case let host where host.contains("kugou"): return L.t("酷狗音乐", "Kugou")
        default: return url.host ?? url.absoluteString
        }
    }

    var kindLabel: String {
        switch kind {
        case .album: return L.t("专辑", "Album")
        case .song: return L.t("单曲", "Song")
        case .playlist: return L.t("歌单", "Playlist")
        }
    }

    /// Every supported link in a block of pasted text (share text, several
    /// lines of links, …), in order and without repeats.
    static func links(in text: String) -> (links: [QueuedLink], unrecognized: Int) {
        let expression = try? NSRegularExpression(pattern: "https?://[^\\s<>\"，。！？）]+")
        var found: [QueuedLink] = [], seen: Set<String> = [], bad = 0
        for match in expression?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            guard let range = Range(match.range, in: text) else { continue }
            guard let url = PlaylistSource.extractURL(String(text[range])), let link = QueuedLink(link: url) else { bad += 1; continue }
            if seen.insert(link.url).inserted { found.append(link) }
        }
        return (found, bad)
    }
}

/// Remembers waiting links across launches.
enum DownloadQueueStore {
    private static let key = "downloadQueue.v1"
    static func load() -> [QueuedLink] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([QueuedLink].self, from: data)) ?? []
    }
    static func save(_ queue: [QueuedLink]) {
        if queue.isEmpty { UserDefaults.standard.removeObject(forKey: key); return }
        if let data = try? JSONEncoder().encode(queue) { UserDefaults.standard.set(data, forKey: key) }
    }
}
