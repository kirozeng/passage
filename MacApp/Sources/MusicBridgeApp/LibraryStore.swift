import Foundation
import SwiftUI

/// One album folder in the local download library (`AM-DL*/<artist>/<album>/`).
struct LibraryAlbum: Identifiable, Equatable, Sendable {
    let id: String
    let folder: URL
    let artist: String
    let title: String
    let tracks: [URL]
    let songKeys: [String]
    let cover: URL?
    let bytes: Int64
    let modified: Date
    /// Playlist downloads land in `AM-DL downloads/Apple Music/<playlist>/`.
    var isPlaylist: Bool { artist == LibraryStore.playlistFolder }
    let trackBytes: [Int64]
    var year: Int?
    /// The album's highest-resolution track, used for the format tag.
    var spec: NativeAudioSpec?
    /// Per-track format, parallel to `tracks`; empty until probed.
    var trackSpecs: [NativeAudioSpec?] = []
    /// Per-track presence on the connected iPod, parallel to `tracks`.
    var presentOnDevice: [Bool] = []

    var trackCount: Int { tracks.count }
    var onDevice: Int { presentOnDevice.filter { $0 }.count }
    var fullyOnDevice: Bool { onDevice >= trackCount && trackCount > 0 }
}

extension LibraryAlbum {
    mutating func apply(year: Int?, specs: [NativeAudioSpec?]) {
        self.year = year
        trackSpecs = specs.count == tracks.count ? specs : []
        spec = specs.compactMap { $0 }.max { ($0.bits ?? 0) < ($1.bits ?? 0) }
    }
}

/// What the album means for the connected iPod.
enum AlbumSyncState: Equatable {
    case onDevice, pending, needsDecision, unsupported, downloading
}

/// Reads the download folders and the iPod's track list. All disk and
/// subprocess work happens off the main actor; results are published.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var albums: [LibraryAlbum] = []
    @Published private(set) var deviceTrackCount: Int?
    @Published private(set) var loaded = false
    /// True while album specs are still being probed; sync counts are provisional.
    @Published private(set) var probing = false
    /// True while the iPod's track list is being read.
    @Published private(set) var readingDevice = false

    private let root: URL
    private var metadataCache: [String: (year: Int?, specs: [NativeAudioSpec?])] = [:]
    private var deviceKeys: Set<String> = []
    private var scanTask: Task<Void, Never>?
    private var deviceTask: Task<Void, Never>?
    private var lastDeviceKey: String?

    init(root: URL) { self.root = root }

    private var cacheURL: URL { root.appendingPathComponent("work/library-cache.json") }
    private var cacheLoaded = false

    // MARK: Library

    func rescan() {
        scanTask?.cancel()
        let root = root, cache = metadataCache, cacheURL = cacheURL, loadDisk = !cacheLoaded
        scanTask = Task { [weak self] in
            let (scanned, disk) = await Task.detached(priority: .utility) {
                (LibraryStore.scanFolders(root: root), loadDisk ? LibraryStore.readCache(cacheURL) : [:])
            }.value
            guard !Task.isCancelled, let self else { return }
            if loadDisk { self.cacheLoaded = true; self.metadataCache.merge(disk) { current, _ in current } }
            var albums = scanned
            for index in albums.indices {
                let key = Self.cacheKey(albums[index])
                if let hit = cache[key] ?? self.metadataCache[key] {
                    albums[index].apply(year: hit.year, specs: hit.specs)
                }
            }
            self.publish(albums)
            // Probe the albums we have not seen before.
            let missing = albums.filter { self.metadataCache[Self.cacheKey($0)] == nil }
            self.probing = !missing.isEmpty
            for album in missing {
                guard let first = album.tracks.first else { continue }
                let tracks = album.tracks
                let result = await Task.detached(priority: .utility) { LibraryStore.probe(first: first, tracks: tracks) }.value
                guard !Task.isCancelled else { return }
                self.metadataCache[Self.cacheKey(album)] = result
                if let index = self.albums.firstIndex(where: { $0.id == album.id }) {
                    var updated = self.albums[index]
                    updated.apply(year: result.year, specs: result.specs)
                    self.albums[index] = updated
                    self.albums = Self.sorted(self.albums)
                }
            }
            self.probing = false
            if !missing.isEmpty {
                let snapshot = self.metadataCache
                Task.detached(priority: .background) { LibraryStore.writeCache(snapshot, to: cacheURL) }
            }
        }
    }

    private func publish(_ scanned: [LibraryAlbum]) {
        var next = scanned
        for index in next.indices { next[index].presentOnDevice = next[index].songKeys.map { deviceKeys.contains($0) } }
        next = Self.sorted(next)
        if next != albums { albums = next }
        loaded = true
    }

    /// Changes whenever a track is added, removed or rewritten.
    private static func cacheKey(_ album: LibraryAlbum) -> String {
        "\(album.id)|\(album.trackCount)|\(album.bytes)|\(Int(album.modified.timeIntervalSince1970))"
    }

    private struct CachedSpec: Codable { let codec: String; let bits: Int?; let rate: Int; let channels: Int }
    private struct CachedAlbum: Codable { let year: Int?; let specs: [CachedSpec?] }

    nonisolated private static func readCache(_ url: URL) -> [String: (year: Int?, specs: [NativeAudioSpec?])] {
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: CachedAlbum].self, from: data) else { return [:] }
        return stored.mapValues { album in
            (album.year, album.specs.map { $0.map { NativeAudioSpec(codec: $0.codec, bits: $0.bits, rate: $0.rate, channels: $0.channels) } })
        }
    }

    nonisolated private static func writeCache(_ cache: [String: (year: Int?, specs: [NativeAudioSpec?])], to url: URL) {
        let stored = cache.mapValues { entry in
            CachedAlbum(year: entry.year, specs: entry.specs.map { $0.map { CachedSpec(codec: $0.codec, bits: $0.bits, rate: $0.rate, channels: $0.channels) } })
        }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Artists by name, albums by year then title, so the grid reads like a discography.
    private static func sorted(_ albums: [LibraryAlbum]) -> [LibraryAlbum] {
        albums.sorted {
            if $0.artist != $1.artist { return $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
            if $0.year != $1.year { return ($0.year ?? 9999) < ($1.year ?? 9999) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    nonisolated static let playlistFolder = "Apple Music"
    nonisolated static let audioExtensions: Set<String> = ["m4a", "mp3", "flac", "aac", "wav", "aif", "aiff", "alac"]

    nonisolated static func scanFolders(root: URL) -> [LibraryAlbum] {
        let fm = FileManager.default
        let sources = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("AM-DL") }
        var byFolder: [URL: [URL]] = [:]
        for source in sources {
            guard let walker = fm.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in walker where audioExtensions.contains(file.pathExtension.lowercased()) {
                byFolder[file.deletingLastPathComponent(), default: []].append(file)
            }
        }
        return byFolder.compactMap { folder, files -> LibraryAlbum? in
            let tracks = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            var bytes: Int64 = 0
            var trackBytes: [Int64] = []
            var newest = Date.distantPast
            for track in tracks {
                let values = try? track.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                trackBytes.append(Int64(values?.fileSize ?? 0))
                bytes += Int64(values?.fileSize ?? 0)
                newest = max(newest, values?.contentModificationDate ?? .distantPast)
            }
            let cover = ["cover.jpg", "cover.png", "Cover.jpg", "folder.jpg"].map { folder.appendingPathComponent($0) }
                .first { fm.fileExists(atPath: $0.path) }
            let title = folder.lastPathComponent
            let artist = folder.deletingLastPathComponent().lastPathComponent
            return LibraryAlbum(id: folder.path, folder: folder, artist: artist,
                                title: title, tracks: tracks,
                                songKeys: tracks.map { key(album: title, song: songTitle(from: $0)) },
                                cover: cover, bytes: bytes, modified: newest, trackBytes: trackBytes)
        }
    }

    /// "08. 晚风.m4a" → "晚风"; "1-03 Song.m4a" → "Song".
    nonisolated static func songTitle(from file: URL) -> String {
        let name = file.deletingPathExtension().lastPathComponent
        if let range = name.range(of: "^[0-9]{1,3}(-[0-9]{1,3})?[.\\s_-]+", options: .regularExpression) {
            return String(name[range.upperBound...])
        }
        return name
    }

    nonisolated static func key(album: String, song: String) -> String {
        func clean(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
                .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        }
        return clean(album) + "\u{1F}" + clean(song)
    }

    /// Year from the first track's tags, format from every track: albums and
    /// playlists can mix 16- and 24-bit files, and the importer decides per file.
    nonisolated static func probe(first file: URL, tracks: [URL]) -> (year: Int?, specs: [NativeAudioSpec?]) {
        // ffprobe is a subprocess per file; run several at once.
        final class Box: @unchecked Sendable { var specs: [NativeAudioSpec?]; init(_ n: Int) { specs = Array(repeating: nil, count: n) } }
        let box = Box(tracks.count), lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: tracks.count) { index in
            let spec = try? NativeAudioTools.probe(tracks[index])
            lock.lock(); box.specs[index] = spec; lock.unlock()
        }
        let specs = box.specs
        var year: Int?
        if let data = try? NativeAudioTools.run("ffprobe", ["-v", "error", "-show_entries", "format_tags=date", "-of", "csv=p=0", file.path], timeout: 8),
           let text = String(data: data, encoding: .utf8), let match = text.range(of: "[12][0-9]{3}", options: .regularExpression) {
            year = Int(text[match])
        }
        return (year, specs)
    }

    // MARK: Device

    /// Re-reads the iPod track list when the device changes or `force` is set.
    func refreshDevice(_ device: IPodDevice?, force: Bool = false) {
        guard let device, device.hasNativeDatabase else {
            deviceTask?.cancel(); readingDevice = false
            if lastDeviceKey != nil { lastDeviceKey = nil; deviceKeys = []; deviceTrackCount = nil; publish(albums) }
            return
        }
        guard force || lastDeviceKey != device.selectionKey else { return }
        lastDeviceKey = device.selectionKey
        deviceTask?.cancel()
        let root = root
        readingDevice = true
        deviceTask = Task { [weak self] in
            let tracks = await Task.detached(priority: .utility) { LibraryStore.readDeviceTracks(root: root, device: device) }.value
            guard !Task.isCancelled, let self else { return }
            self.readingDevice = false
            guard let tracks else { return }
            self.deviceKeys = Set(tracks.map { LibraryStore.key(album: $0.album, song: $0.title) })
            self.deviceTrackCount = tracks.count
            self.publish(self.albums)
        }
    }

    /// Read-only `podkit device music --tracks`. Returns nil when the engine
    /// is missing or the read fails; the UI then simply shows no "on iPod" marks.
    nonisolated static func readDeviceTracks(root: URL, device: IPodDevice) -> [(album: String, title: String)]? {
        guard let engine = NativeIPodImporter(root: root).engineURL() else { return nil }
        let configDir = root.appendingPathComponent("work/native-tools", isDirectory: true)
        let config = configDir.appendingPathComponent("library-read.toml")
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: config.path) {
            try? "version = 1\n".write(to: config, atomically: true, encoding: .utf8)
        }
        let process = Process()
        process.executableURL = engine
        process.arguments = ["--config", config.path, "--device", device.rootURL.path, "--json", "--no-color", "--no-tips", "device", "music", "--tracks"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("musicbridge-tracks-\(UUID()).json")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: out) }
        guard let handle = try? FileHandle(forWritingTo: out) else { return nil }
        defer { try? handle.close() }
        process.standardOutput = handle
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(60)
        while process.isRunning {
            if Date() > deadline { process.terminate(); return nil }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard process.terminationStatus == 0, let data = try? Data(contentsOf: out),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.map { (($0["album"] as? String) ?? "", ($0["title"] as? String) ?? "") }
    }
}
