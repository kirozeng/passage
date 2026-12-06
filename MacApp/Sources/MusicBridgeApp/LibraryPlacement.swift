import Foundation

/// The tags a downloaded file carries. The sync matches iPod songs to Mac
/// files by title, artist and album and refuses to run when genre, year,
/// track, disc, album artist or compilation differ, so an upgraded iPod entry
/// that should line up with a Mac file has to carry exactly these values.
struct SongTags: Sendable, Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var albumArtist = ""
    var genre = ""
    var year = 0
    var track = 0
    var disc = 0
    var compilation = false
    var hasCover = false

    /// Title, artist and album: what the sync and the library need to place the song.
    var complete: Bool { !title.trimmed.isEmpty && !artist.trimmed.isEmpty && !album.trimmed.isEmpty }
    var filled: Int { [title, artist, album, albumArtist, genre].filter { !$0.trimmed.isEmpty }.count + (year > 0 ? 1 : 0) + (track > 0 ? 1 : 0) }

    nonisolated static func read(_ url: URL) throws -> SongTags {
        let data = try NativeAudioTools.run("ffprobe", ["-v", "error", "-show_entries", "format_tags:stream=codec_type",
                                                        "-of", "json", url.path], timeout: 10)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NativeAudioError.unreadable }
        let format = json["format"] as? [String: Any]
        var tags: [String: String] = [:]
        for (key, value) in format?["tags"] as? [String: Any] ?? [:] { tags[key.lowercased()] = "\(value)" }
        let streams = json["streams"] as? [[String: Any]] ?? []
        func text(_ keys: String...) -> String { keys.lazy.compactMap { tags[$0]?.trimmed }.first { !$0.isEmpty } ?? "" }
        func number(_ keys: String...) -> Int {
            let raw = keys.lazy.compactMap { tags[$0]?.trimmed }.first { !$0.isEmpty } ?? ""
            guard let match = raw.range(of: "^[0-9]+", options: .regularExpression) else { return 0 }
            return Int(raw[match]) ?? 0
        }
        var result = SongTags()
        result.title = text("title")
        result.artist = text("artist")
        result.album = text("album")
        result.albumArtist = text("album_artist", "albumartist")
        result.genre = text("genre")
        let date = text("date", "year")
        if let match = date.range(of: "[12][0-9]{3}", options: .regularExpression) { result.year = Int(date[match]) ?? 0 }
        result.track = number("track", "tracknumber")
        result.disc = number("disc", "discnumber")
        result.compilation = ["1", "true", "yes"].contains(text("compilation").lowercased())
        result.hasCover = streams.contains { ($0["codec_type"] as? String) == "video" }
        return result
    }

    /// Fields for the iPod entry, equal to what the sync reads from the file.
    var ipodFields: [String: Any] {
        ["title": title, "artist": artist, "album": album, "albumArtist": albumArtist, "genre": genre,
         "year": year, "trackNumber": track, "discNumber": disc, "compilation": compilation]
    }
}

/// Puts a lossless download into the Mac library the way the downloader would
/// (`<artist>/<album>/NN. Title.m4a` plus `cover.jpg`). When the library
/// already has the song in that album, only the better file stays.
enum LibraryPlacer {
    enum Outcome: Equatable {
        case added(URL)
        /// The new file replaced a worse copy, which went to the Trash.
        case replaced(URL)
        /// The library copy was as good or better; the download was discarded.
        case kept(URL)
    }

    /// Characters the downloader replaces in folder and file names.
    nonisolated static func clean(_ name: String) -> String {
        var value = name.trimmed
        for character in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"] { value = value.replacingOccurrences(of: character, with: "_") }
        while value.hasPrefix(".") { value.removeFirst() }
        return String(value.prefix(120)).trimmed
    }

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    /// Lossless before lossy, then bit depth, sample rate, embedded cover and
    /// how much of the tagging is filled in.
    struct Quality: Comparable {
        let lossless: Int, bits: Int, rate: Int, cover: Int, tags: Int
        static func < (a: Quality, b: Quality) -> Bool {
            (a.lossless, a.bits, a.rate, a.cover, a.tags) < (b.lossless, b.bits, b.rate, b.cover, b.tags)
        }
        nonisolated static func of(_ url: URL) -> Quality {
            let spec = try? NativeAudioTools.probe(url)
            let tags = try? SongTags.read(url)
            return Quality(lossless: spec?.isLossless == true ? 1 : 0, bits: spec?.bits ?? 0, rate: spec?.rate ?? 0,
                           cover: tags?.hasCover == true ? 1 : 0, tags: tags?.filled ?? 0)
        }
    }

    struct Target { let folder: URL; let destination: URL; let copies: [URL] }

    /// Where the song goes and which library files already hold it.
    nonisolated static func target(for tags: SongTags, file: URL, root: URL) -> Target {
        let artistName = clean(tags.albumArtist.isEmpty ? tags.artist : tags.albumArtist)
        let albumName = clean(tags.album)
        let albums = LibraryStore.scanFolders(root: root)
        // Reuse the album folder the library already has, wherever it sits.
        let existingAlbum = albums.first { fold($0.title) == fold(albumName) && fold($0.artist) == fold(artistName) }
            ?? albums.first { fold($0.title) == fold(albumName) && $0.songKeys.contains(LibraryStore.key(album: $0.title, song: clean(tags.title))) }
        let folder = existingAlbum?.folder ?? MusicFolder.downloads(root: root)
            .appendingPathComponent(artistName.isEmpty ? "Unknown Artist" : artistName, isDirectory: true)
            .appendingPathComponent(albumName, isDirectory: true)
        let base = tags.track > 0 ? String(format: "%02d. %@", tags.track, clean(tags.title)) : clean(tags.title)
        let destination = folder.appendingPathComponent(base).appendingPathExtension(file.pathExtension.lowercased())
        let key = LibraryStore.key(album: folder.lastPathComponent, song: LibraryStore.songTitle(from: destination))
        let copies = albums.filter { $0.folder.standardizedFileURL == folder.standardizedFileURL }
            .flatMap { album in zip(album.tracks, album.songKeys).filter { $0.1 == key }.map(\.0) }
        return Target(folder: folder, destination: destination, copies: copies)
    }

    /// The library copy that will stay instead of `file`, if any.
    nonisolated static func keptCopy(instead file: URL, tags: SongTags, root: URL) -> URL? {
        let copies = target(for: tags, file: file, root: root).copies
        guard !copies.isEmpty else { return nil }
        let best = copies.map { ($0, Quality.of($0)) }.max { $0.1 < $1.1 }!
        return best.1 >= Quality.of(file) ? best.0 : nil
    }

    nonisolated static func place(_ file: URL, tags: SongTags, root: URL) throws -> Outcome {
        guard tags.complete else { throw UpgradePreparer.Failure(message: L.t("下载的文件缺少歌名、艺人或专辑", "The download has no title, artist or album")) }
        guard MusicFolder.isReachable(root: root) else { throw MusicFolder.unreachable(root: root) }
        let fm = FileManager.default
        let target = target(for: tags, file: file, root: root)
        let folder = target.folder, destination = target.destination, copies = target.copies
        var outcome = Outcome.added(destination)
        if !copies.isEmpty {
            let incoming = Quality.of(file)
            let best = copies.map { ($0, Quality.of($0)) }.max { $0.1 < $1.1 }!
            if best.1 >= incoming {
                try? fm.removeItem(at: file)
                return .kept(best.0)
            }
            for copy in copies { try fm.trashItem(at: copy, resultingItemURL: nil) }
            outcome = .replaced(destination)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.trashItem(at: destination, resultingItemURL: nil) }
        try fm.moveItem(at: file, to: destination)
        let covers = ["cover.jpg", "cover.png", "Cover.jpg", "folder.jpg"].map { folder.appendingPathComponent($0) }
        if tags.hasCover, !covers.contains(where: { fm.fileExists(atPath: $0.path) }) {
            _ = try? NativeAudioTools.run("ffmpeg", ["-v", "error", "-n", "-i", destination.path, "-map", "0:v:0", "-frames:v", "1",
                                                     folder.appendingPathComponent("cover.jpg").path], timeout: 30)
        }
        return outcome
    }
}

/// Songs that are on the iPod more than once: same title and artist and
/// nearly the same length.
struct DuplicateGroup: Identifiable, Equatable, Sendable {
    let keep: IPodTrack
    let drop: [IPodTrack]
    var id: String { keep.dbid }
}

enum DuplicateFinder {
    nonisolated static func lossless(_ track: IPodTrack) -> Bool {
        track.filetype.lowercased().contains("lossless") || (!UpgradeCoordinator.isLossy(track) && (track.bitrate ?? 0) >= 500)
    }

    /// Best sound first (lossless, then bitrate for lossy files), then the
    /// copy with artwork and album info, then the most played.
    nonisolated static func better(_ a: IPodTrack, _ b: IPodTrack) -> Bool {
        func rank(_ t: IPodTrack) -> [Int] {
            let lossless = lossless(t)
            return [lossless ? 1 : 0, lossless ? 0 : (t.bitrate ?? 0) / 16, t.hasArtwork ? 1 : 0, t.hasAlbum ? 1 : 0,
                    t.sampleRate, t.bitrate ?? 0, t.plays]
        }
        return rank(b).lexicographicallyPrecedes(rank(a))
    }

    /// `libraryKeys`: album+song keys of the Mac library. An iPod entry that
    /// stands for a Mac file is never dropped (the next sync would add it
    /// again); when several entries stand for the same file, the best one does.
    nonisolated static func groups(_ tracks: [IPodTrack], libraryKeys: Set<String>) -> [DuplicateGroup] {
        let music = tracks.filter { ($0.mediaType == 0 || $0.mediaType & 1 != 0) && $0.duration > 0 }
        let fold = LibraryPlacer.fold
        var buckets: [String: [IPodTrack]] = [:]
        for track in music {
            let title = fold(track.title), artist = fold(track.artist)
            guard !title.isEmpty, !artist.isEmpty else { continue }
            buckets[title + "|" + artist, default: []].append(track)
        }
        var result: [DuplicateGroup] = []
        for bucket in buckets.values where bucket.count > 1 {
            var clusters: [[IPodTrack]] = []
            for track in bucket.sorted(by: { $0.duration < $1.duration }) {
                if let first = clusters.last?.first, track.duration - first.duration <= 3000 { clusters[clusters.count - 1].append(track) }
                else { clusters.append([track]) }
            }
            for cluster in clusters where cluster.count > 1 {
                let best = { (list: [IPodTrack]) in list.reduce(list[0]) { better($1, $0) ? $1 : $0 } }
                var protected: [IPodTrack] = []
                let byKey = Dictionary(grouping: cluster.filter { libraryKeys.contains(LibraryStore.key(album: $0.album, song: $0.title)) },
                                       by: { LibraryStore.key(album: $0.album, song: $0.title) })
                for members in byKey.values { protected.append(best(members)) }
                let keep = protected.isEmpty ? best(cluster) : best(protected)
                let stay = Set(protected.map(\.dbid) + [keep.dbid])
                let drop = cluster.filter { !stay.contains($0.dbid) }
                if !drop.isEmpty { result.append(DuplicateGroup(keep: keep, drop: drop)) }
            }
        }
        return result.sorted { $0.keep.title.localizedStandardCompare($1.keep.title) == .orderedAscending }
    }
}
