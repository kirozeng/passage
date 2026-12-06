import Foundation
import SwiftUI

/// An album as it exists on the iPod, built from the iPod's own database.
struct IPodAlbum: Identifiable, Equatable {
    let id: String
    let artist: String
    let title: String
    let tracks: [IPodTrack]
    let year: Int?
    /// Artwork from the matching download folder, when there is one.
    let cover: URL?
    var bytes: Int64 { tracks.reduce(0) { $0 + $1.size } }
    var duration: Int { tracks.reduce(0) { $0 + $1.duration } }
}

enum LibrarySource: String { case library, ipod }

/// Which album the detail page shows.
enum AlbumRef: Hashable {
    case local(String)
    case ipod(String)
}

/// A delete the user has asked for and still has to confirm.
struct RemovalRequest: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let tracks: [IPodTrack]
    var bytes: Int64 { tracks.reduce(0) { $0 + $1.size } }
}

extension IPodAlbum {
    /// Groups iPod tracks into albums under their album artist, matching
    /// local download folders for artwork.
    static func group(_ tracks: [IPodTrack], local: [LibraryAlbum]) -> [IPodAlbum] {
        var covers: [String: URL] = [:]
        for album in local { if let cover = album.cover { covers[LibraryStore.key(album: "", song: album.title)] = cover } }
        var buckets: [String: [IPodTrack]] = [:]
        var names: [String: (artist: String, album: String)] = [:]
        for track in tracks where (track.mediaType == 0 || track.mediaType & 1 != 0) && track.hasAlbum {
            let artist = (track.albumArtist.trimmed.isEmpty ? track.artist : track.albumArtist).trimmed
            let album = track.album.trimmed
            let key = LibraryStore.key(album: artist, song: album)
            buckets[key, default: []].append(track)
            if names[key] == nil { names[key] = (artist, album) }
        }
        return buckets.map { key, list in
            let name = names[key]!
            let sorted = list.sorted { ($0.discNumber, $0.trackNumber, $0.title) < ($1.discNumber, $1.trackNumber, $1.title) }
            let years = list.map(\.year).filter { $0 > 0 }
            return IPodAlbum(id: key, artist: name.artist.isEmpty ? L.t("未知艺人", "Unknown Artist") : name.artist,
                             title: name.album.isEmpty ? L.t("未知专辑", "Unknown Album") : name.album,
                             tracks: sorted, year: years.min(),
                             cover: name.album.isEmpty ? nil : covers[LibraryStore.key(album: "", song: name.album)])
        }
        .sorted {
            if $0.artist != $1.artist { return $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
            if $0.year != $1.year { return ($0.year ?? 9999) < ($1.year ?? 9999) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
}

extension L {
    /// "3:42" / "1:02:10"
    nonisolated static func duration(ms: Int) -> String {
        let total = max(0, ms / 1000)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
    nonisolated static func longDuration(ms: Int) -> String {
        let minutes = max(1, ms / 60000)
        if minutes < 60 { return t("\(minutes) 分钟", "\(minutes) min") }
        return t("\(minutes / 60) 小时 \(minutes % 60) 分", "\(minutes / 60) hr \(minutes % 60) min")
    }
}

/// Pushes the iPod's freshly written database to the disk. FAT volumes can keep
/// writes in the cache for a long time; pulling the cable before they land
/// loses the last database update while the copied audio stays behind.
enum IPodFlush {
    nonisolated static func flush(_ device: IPodDevice) {
        let itunes = device.rootURL.appendingPathComponent("iPod_Control/iTunes")
        for name in ["iTunesDB", "iTunesCDB", "iTunesPrefs"] {
            let fd = open(itunes.appendingPathComponent(name).path, O_RDONLY)
            guard fd >= 0 else { continue }
            _ = fcntl(fd, F_FULLFSYNC)
            close(fd)
        }
        Darwin.sync()
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension IPodTrack {
    /// Whitespace-only album tags count as no album.
    var hasAlbum: Bool { !album.trimmed.isEmpty }
}

/// Copies songs off the iPod before they are deleted, so a delete never
/// destroys the only copy. Files go to "<project>/iPod Exports/<artist>/".
enum IPodExport {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    nonisolated static func folder(root: URL) -> URL { MusicFolder.base(root: root).appendingPathComponent(MusicFolder.exportsName, isDirectory: true) }

    nonisolated static func copy(_ tracks: [IPodTrack], from device: IPodDevice, root: URL) throws -> URL {
        let fm = FileManager.default
        let base = folder(root: root)
        for track in tracks {
            guard let relative = track.path, relative.hasPrefix("iPod_Control/Music/"),
                  !relative.split(separator: "/").contains("..") else {
                throw Failure(message: L.t("找不到《\(track.title)》在 iPod 上的文件，已停止删除。", "Couldn't find the file for “\(track.title)” on the iPod. Nothing was removed."))
            }
            let source = device.rootURL.appendingPathComponent(relative)
            let artist = clean(track.artist.trimmed.isEmpty ? L.t("未知艺人", "Unknown Artist") : track.artist)
            let folder = base.appendingPathComponent(artist, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = clean(track.title.trimmed.isEmpty ? source.deletingPathExtension().lastPathComponent : track.title)
            var target = folder.appendingPathComponent(name).appendingPathExtension(source.pathExtension)
            var n = 2
            while fm.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent("\(name) \(n)").appendingPathExtension(source.pathExtension); n += 1
            }
            do {
                try fm.copyItem(at: source, to: target)
            } catch {
                throw Failure(message: L.t("拷贝《\(track.title)》失败，已停止删除：\(error.localizedDescription)", "Couldn't copy “\(track.title)”, so nothing was removed: \(error.localizedDescription)"))
            }
            let a = (try? fm.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value
            let b = (try? fm.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value
            guard let a, a > 0, a == b else {
                throw Failure(message: L.t("《\(track.title)》拷贝后大小不符，已停止删除。", "“\(track.title)” didn't copy completely, so nothing was removed."))
            }
        }
        return base
    }

    nonisolated private static func clean(_ text: String) -> String {
        let cleaned = text.trimmed.replacingOccurrences(of: "/", with: "／").replacingOccurrences(of: ":", with: "：")
        return String((cleaned.hasPrefix(".") ? "_" + cleaned : cleaned).prefix(120))
    }
}
