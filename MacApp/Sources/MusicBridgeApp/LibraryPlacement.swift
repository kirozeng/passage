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
        /// "3/7" → 3.
        func number(_ raw: String) -> Int { raw.range(of: "^[0-9]+", options: .regularExpression).flatMap { Int(raw[$0]) } ?? 0 }
        var result = SongTags()
        result.title = text("title")
        result.artist = text("artist")
        result.album = text("album")
        result.albumArtist = text("album_artist", "albumartist")
        result.genre = text("genre")
        let date = text("date", "year")
        if let match = date.range(of: "[12][0-9]{3}", options: .regularExpression) { result.year = Int(date[match]) ?? 0 }
        result.track = number(text("track", "tracknumber"))
        result.disc = number(text("disc", "discnumber"))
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
/// already has the song in that album, only the better file stays. The choice
/// is made once, before the iPod is written, so the iPod entry can take the
/// tags of whichever file stays.
enum LibraryPlacer {
    enum Plan: Sendable {
        case add(URL)
        /// Move the download in and send the worse library copies to the Trash.
        case replace([URL], URL)
        /// The library copy is as good or better; the download is discarded.
        case keep
    }
    enum Outcome { case added, replaced, kept }

    /// Characters the downloader replaces in folder and file names.
    nonisolated static func clean(_ name: String) -> String {
        var value = name.trimmed
        for character in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"] { value = value.replacingOccurrences(of: character, with: "_") }
        while value.hasPrefix(".") { value.removeFirst() }
        return String(value.prefix(120)).trimmed
    }

    /// Lossless before lossy, then bit depth, sample rate, embedded cover and
    /// how much of the tagging is filled in.
    nonisolated static func rank(_ spec: NativeAudioSpec?, _ tags: SongTags?) -> (Int, Int, Int, Int, Int) {
        (spec?.isLossless == true ? 1 : 0, spec?.bits ?? 0, spec?.rate ?? 0, tags?.hasCover == true ? 1 : 0, tags?.filled ?? 0)
    }

    /// Decides where `file` goes. Returns the plan and the tags the iPod entry
    /// must carry: the download's, or those of the library copy that stays.
    nonisolated static func plan(_ file: URL, spec: NativeAudioSpec, tags: SongTags, albums: [LibraryAlbum], root: URL) -> (Plan, SongTags) {
        let fold = LibraryStore.fold
        let artistName = clean(tags.albumArtist.isEmpty ? tags.artist : tags.albumArtist)
        let albumName = clean(tags.album), album = fold(albumName), artist = fold(artistName)
        let title = clean(tags.title)
        // Reuse the album folder the library already has, wherever it sits.
        let existing = albums.first { fold($0.title) == album && fold($0.artist) == artist }
            ?? albums.first { fold($0.title) == album && $0.songKeys.contains(LibraryStore.key(album: $0.title, song: title)) }
        let folder = existing?.folder ?? MusicFolder.downloads(root: root)
            .appendingPathComponent(artistName.isEmpty ? "Unknown Artist" : artistName, isDirectory: true)
            .appendingPathComponent(albumName, isDirectory: true)
        let name = tags.track > 0 ? String(format: "%02d. %@", tags.track, title) : title
        let destination = folder.appendingPathComponent(name).appendingPathExtension(file.pathExtension.lowercased())
        let key = LibraryStore.key(album: folder.lastPathComponent, song: LibraryStore.songTitle(from: destination))
        let copies = existing.map { zip($0.tracks, $0.songKeys).filter { $0.1 == key }.map(\.0) } ?? []
        let ranked = copies.map { url -> (url: URL, tags: SongTags?, rank: (Int, Int, Int, Int, Int)) in
            let copyTags = try? SongTags.read(url)
            return (url, copyTags, rank(try? NativeAudioTools.probe(url), copyTags))
        }
        if let best = ranked.max(by: { $0.rank < $1.rank }), best.rank >= rank(spec, tags) {
            return (.keep, best.tags.flatMap { $0.complete ? $0 : nil } ?? tags)
        }
        return (copies.isEmpty ? .add(destination) : .replace(copies, destination), tags)
    }

    nonisolated static func carryOut(_ plan: Plan, file: URL, root: URL) throws -> Outcome {
        let fm = FileManager.default
        let destination: URL, worse: [URL]
        switch plan {
        case .keep:
            try? fm.removeItem(at: file)
            return .kept
        case .add(let url): (destination, worse) = (url, [])
        case .replace(let copies, let url): (destination, worse) = (url, copies)
        }
        guard MusicFolder.isReachable(root: root) else { throw MusicFolder.unreachable(root: root) }
        for copy in worse where fm.fileExists(atPath: copy.path) { try fm.trashItem(at: copy, resultingItemURL: nil) }
        let folder = destination.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.trashItem(at: destination, resultingItemURL: nil) }
        try fm.moveItem(at: file, to: destination)
        if !LibraryStore.coverNames.contains(where: { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }) {
            // Fails quietly when the file has no embedded artwork.
            _ = try? NativeAudioTools.run("ffmpeg", ["-v", "error", "-n", "-i", destination.path, "-map", "0:v:0", "-frames:v", "1",
                                                     folder.appendingPathComponent("cover.jpg").path], timeout: 30)
        }
        return worse.isEmpty ? .added : .replaced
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
    nonisolated static func rank(_ t: IPodTrack) -> (Int, Int, Int, Int, Int, Int) {
        let lossless = lossless(t)
        return (lossless ? 1 : 0, lossless ? 0 : (t.bitrate ?? 0) / 16, t.hasArtwork ? 1 : 0, t.hasAlbum ? 1 : 0, t.bitrate ?? 0, t.plays)
    }

    /// `libraryKeys`: album+song keys of the Mac library. An iPod entry that
    /// stands for a Mac file is never dropped (the next sync would add it
    /// again); when several entries stand for the same file, the best one does.
    nonisolated static func groups(_ tracks: [IPodTrack], libraryKeys: Set<String>) -> [DuplicateGroup] {
        let fold = LibraryStore.fold
        var buckets: [String: [IPodTrack]] = [:]
        for track in tracks where (track.mediaType == 0 || track.mediaType & 1 != 0) && track.duration > 0 {
            let title = fold(track.title), artist = fold(track.artist)
            if !title.isEmpty && !artist.isEmpty { buckets[title + "|" + artist, default: []].append(track) }
        }
        let best = { (list: [IPodTrack]) in list.max { rank($0) < rank($1) }! }
        var result: [DuplicateGroup] = []
        for bucket in buckets.values where bucket.count > 1 {
            var clusters: [[IPodTrack]] = []
            for track in bucket.sorted(by: { $0.duration < $1.duration }) {
                if let first = clusters.last?.first, track.duration - first.duration <= 3000 { clusters[clusters.count - 1].append(track) }
                else { clusters.append([track]) }
            }
            for cluster in clusters where cluster.count > 1 {
                let protected = Dictionary(grouping: cluster) { LibraryStore.key(album: $0.album, song: $0.title) }
                    .filter { libraryKeys.contains($0.key) }.values.map(best)
                let keep = best(protected.isEmpty ? cluster : protected)
                let stay = Set(protected.map(\.dbid) + [keep.dbid])
                let drop = cluster.filter { !stay.contains($0.dbid) }
                if !drop.isEmpty { result.append(DuplicateGroup(keep: keep, drop: drop)) }
            }
        }
        return result.sorted { $0.keep.title.localizedStandardCompare($1.keep.title) == .orderedAscending }
    }
}
