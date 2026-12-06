import AVFoundation
import Combine
import Foundation
import SwiftUI

/// Where upgrade downloads live. They stay out of every `AM-DL*` folder so the
/// regular sync never mistakes them for new songs.
enum UpgradePaths {
    /// amdl can only write inside `AM-DL downloads`; each finished song is
    /// moved out of this folder at once, and both the library wall and the
    /// sync skip it in the meantime.
    nonisolated static let incomingFolder = "iPod 升级下载"
    nonisolated static func folder(root: URL) -> URL { MusicFolder.base(root: root).appendingPathComponent(MusicFolder.upgradesName, isDirectory: true) }
    /// Files prepared for the iPod (16-bit copies, covers). Removed after writing.
    nonisolated static func staging(root: URL) -> URL { folder(root: root).appendingPathComponent(".ready", isDirectory: true) }
    nonisolated static func store(root: URL) -> URL { root.appendingPathComponent("work/ipod-upgrade.json") }

    nonisolated static func isIncoming(_ url: URL) -> Bool {
        url.pathComponents.contains(incomingFolder) && url.pathComponents.contains("AM-DL downloads")
    }

    /// The downloaded file for an iPod song, named after its database id.
    nonisolated static func download(root: URL, dbid: String) -> URL? {
        let folder = folder(root: root)
        return ["m4a", "mp4", "flac"].map { folder.appendingPathComponent("\(dbid).\($0)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Moves a just-downloaded song out of the incoming folder.
    nonisolated static func adopt(_ file: URL, dbid: String, root: URL) throws -> URL {
        let fm = FileManager.default
        let folder = folder(root: root)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("\(dbid).\(file.pathExtension.lowercased())")
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: file, to: target)
        return target
    }
}

/// One lossy song on the iPod and what the catalog offers for it.
struct UpgradeItem: Codable, Identifiable, Equatable {
    enum State: String, Codable { case waiting, matched, review, notFound, failed }

    let dbid: String
    var title: String
    var artist: String
    var durationMs: Int
    var oldCodec: String
    var oldBitrate: Int
    var plays: Int
    var state: State = .waiting
    var hit: CatalogHit?
    /// Why a near miss was not accepted automatically.
    var reason: String?
    /// Problems after matching (download or write).
    var note: String?
    /// The user approved a near miss.
    var accepted = false
    var upgraded = false
    var id: String { dbid }

    var usable: Bool { hit != nil && (state == .matched || (state == .review && accepted)) }
    /// Low bitrates are where lossless is clearly audible.
    var recommended: Bool { oldBitrate > 0 && oldBitrate < 256 }
    var oldSpec: String { oldBitrate > 0 ? "\(oldCodec) \(oldBitrate)k" : oldCodec }
}

private struct UpgradeFile: Codable { var schema = 1; var items: [UpgradeItem] }

/// Replaces lossy songs on the iPod with lossless Apple Music versions, in place:
/// match → download → (convert) → swap the file inside the same database entry,
/// so play counts, ratings, date added and playlists stay.
@MainActor
final class UpgradeCoordinator: ObservableObject {
    enum Activity: Equatable { case idle, matching(Int, Int), writing(Int, Int, String) }

    @Published private(set) var items: [UpgradeItem] = []
    @Published private(set) var downloaded: Set<String> = []
    /// Loose lossy songs whose title and artist also exist in an album on the
    /// iPod: probably duplicates, so they are flagged and never preselected.
    @Published private(set) var duplicates: Set<String> = []
    @Published private(set) var activity: Activity = .idle
    @Published var selection: Set<String> = []
    @Published var fillAlbumInfo = UserDefaults.standard.object(forKey: "upgrade.fillAlbumInfo") as? Bool ?? true {
        didSet { UserDefaults.standard.set(fillAlbumInfo, forKey: "upgrade.fillAlbumInfo") }
    }

    let root: URL
    private var task: Task<Void, Never>?

    init(root: URL) {
        self.root = root
        if let data = try? Data(contentsOf: UpgradePaths.store(root: root)),
           let file = try? JSONDecoder().decode(UpgradeFile.self, from: data) { items = file.items }
        scanDownloads()
    }

    var busy: Bool { activity != .idle }

    nonisolated static func isLossy(_ track: IPodTrack) -> Bool {
        let type = track.filetype.lowercased()
        if type.contains("lossless") || type.contains("wav") || type.contains("aiff") { return false }
        if track.path?.lowercased().hasSuffix(".mp3") == true { return true }
        // Lossless files written by the sync are labelled "AAC" too; the bitrate tells them apart.
        let rate = track.bitrate ?? 0
        return rate > 0 && rate < 500
    }

    private static func codec(_ track: IPodTrack) -> String {
        if track.path?.lowercased().hasSuffix(".mp3") == true || track.filetype.lowercased().contains("mpeg") { return "MP3" }
        return "AAC"
    }

    // MARK: Lists

    var pending: [UpgradeItem] { items.filter { !$0.upgraded } }
    var done: [UpgradeItem] { items.filter(\.upgraded) }
    var waiting: [UpgradeItem] { pending.filter { $0.state == .waiting } }
    var ready: [UpgradeItem] { pending.filter(\.usable) }
    var review: [UpgradeItem] { pending.filter { $0.state == .review } }
    var missing: [UpgradeItem] { pending.filter { $0.state == .notFound || $0.state == .failed } }

    func isDownloaded(_ item: UpgradeItem) -> Bool { downloaded.contains(item.dbid) }

    /// Selected songs that still need downloading / are ready to write.
    var toDownload: [UpgradeItem] { ready.filter { selection.contains($0.dbid) && !isDownloaded($0) } }
    var toWrite: [UpgradeItem] { ready.filter { selection.contains($0.dbid) && isDownloaded($0) } }

    // MARK: Device

    /// Keeps the list in step with the iPod: new lossy songs appear, upgraded
    /// ones move to "done", deleted ones disappear.
    func sync(with tracks: [IPodTrack]) {
        guard !tracks.isEmpty, !busy else { return }
        let byID = Dictionary(tracks.map { ($0.dbid, $0) }, uniquingKeysWith: { a, _ in a })
        var next: [UpgradeItem] = []
        var known = Set<String>()
        for var item in items {
            guard let track = byID[item.dbid] else { continue }
            known.insert(item.dbid)
            item.plays = track.plays
            if !Self.isLossy(track) {
                item.upgraded = item.upgraded || item.hit != nil
                if !item.upgraded { continue }   // was never ours to upgrade
            }
            next.append(item)
        }
        let fresh = tracks.filter { !known.contains($0.dbid) && Self.isLossy($0) }.map { track in
            UpgradeItem(dbid: track.dbid, title: track.title, artist: track.artist, durationMs: track.duration,
                        oldCodec: Self.codec(track), oldBitrate: track.bitrate ?? 0, plays: track.plays)
        }
        next += fresh
        next.sort { $0.plays != $1.plays ? $0.plays > $1.plays : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if next != items { items = next; save() }
        let key = { (t: IPodTrack) in Self.fold(t.title) + "|" + Self.fold(t.artist) }
        let albumKeys = Set(tracks.filter { $0.hasAlbum && !Self.isLossy($0) }.map(key))
        let dupes = Set(tracks.filter { !$0.hasAlbum && Self.isLossy($0) && albumKeys.contains(key($0)) }.map(\.dbid))
        if dupes != duplicates { duplicates = dupes }
    }

    private nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    func isDuplicate(_ item: UpgradeItem) -> Bool { duplicates.contains(item.dbid) }

    func scanDownloads() {
        let folder = UpgradePaths.folder(root: root)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let found = Set(names.filter { !$0.hasPrefix(".") }.map { ($0 as NSString).deletingPathExtension })
        if found != downloaded { downloaded = found }
    }

    private func save() {
        let url = UpgradePaths.store(root: root)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(UpgradeFile(items: items)) { try? data.write(to: url, options: .atomic) }
    }

    private func update(_ id: String, _ change: (inout UpgradeItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.dbid == id }) else { return }
        change(&items[index])
    }

    // MARK: Review

    func accept(_ item: UpgradeItem) {
        update(item.dbid) { $0.accepted = true }
        selection.insert(item.dbid)
        save()
    }

    func reject(_ item: UpgradeItem) {
        update(item.dbid) { $0.accepted = false; $0.state = .notFound }
        selection.remove(item.dbid)
        save()
    }

    func toggle(_ item: UpgradeItem) {
        if selection.contains(item.dbid) { selection.remove(item.dbid) } else { selection.insert(item.dbid) }
    }

    /// Recommended, confidently matched songs.
    func selectRecommended() {
        selection = Set(ready.filter { $0.recommended && $0.state == .matched && !isDuplicate($0) }.map(\.dbid))
    }

    // MARK: Matching

    /// Searches the Apple Music catalog for every song not searched yet.
    func matchAll(onFinish: @escaping (Int, Int, Int) -> Void) {
        let queue = items.filter { !$0.upgraded && $0.state == .waiting }
        guard !queue.isEmpty, !busy else { return }
        activity = .matching(0, queue.count)
        task = Task { [weak self] in
            let client = AppleMusicCatalogClient()
            var token: String?
            var found = 0, near = 0, none = 0
            for (index, item) in queue.enumerated() {
                guard !Task.isCancelled, let self else { return }
                do {
                    if token == nil { token = try await client.developerToken() }
                    let result = try await client.lookup(title: item.title, artist: item.artist,
                                                         durationMs: item.durationMs > 0 ? item.durationMs : nil, token: token!)
                    self.update(item.dbid) {
                        $0.hit = result.hit
                        $0.reason = result.reason
                        $0.state = result.hit == nil ? .notFound : result.confident ? .matched : .review
                    }
                    if result.hit == nil { none += 1 } else if result.confident { found += 1 } else { near += 1 }
                    if result.confident, result.hit != nil, item.recommended, !self.isDuplicate(item) { self.selection.insert(item.dbid) }
                } catch {
                    if Task.isCancelled { break }
                    // A failed search leaves the song waiting so it is retried next time.
                }
                self.activity = .matching(index + 1, queue.count)
                if index % 10 == 9 { self.save() }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard let self else { return }
            self.save()
            self.activity = .idle
            onFinish(found, near, none)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        save()
        activity = .idle
    }

    // MARK: Writing

    struct WriteOutcome { var upgraded = 0; var skipped: [String] = []; var error: String?; var exports: Int = 0 }

    /// Prepares each downloaded song for the iPod and swaps it in, 20 at a time.
    /// The iPod database is backed up first and every original is copied to the
    /// Mac before its entry is touched.
    func write(_ ids: [String], device: IPodDevice, tracks: [IPodTrack], profile: IPodProfile,
               onFinish: @escaping (WriteOutcome) -> Void) {
        guard !busy else { return }
        let plan = items.filter { ids.contains($0.dbid) && $0.usable && downloaded.contains($0.dbid) }
        guard !plan.isEmpty else { return }
        let root = root, fill = fillAlbumInfo
        let byID = Dictionary(tracks.map { ($0.dbid, $0) }, uniquingKeysWith: { a, _ in a })
        var total = tracks.count
        activity = .writing(0, plan.count, "")
        task = Task { [weak self] in
            var outcome = WriteOutcome()
            var backedUp = false
            for start in stride(from: 0, to: plan.count, by: 20) {
                guard !Task.isCancelled else { break }
                let batch = Array(plan[start..<min(start + 20, plan.count)])
                self?.activity = .writing(start, plan.count, L.t("正在准备文件", "Preparing files"))
                let prepared = await Task.detached(priority: .userInitiated) {
                    batch.map { item in Result { try UpgradePreparer.prepare(item, root: root, profile: profile, fill: fill) } }
                }.value
                var ready: [UpgradePlanItem] = []
                for (item, result) in zip(batch, prepared) {
                    switch result {
                    case .success(let entry): ready.append(entry)
                    case .failure(let error):
                        outcome.skipped.append(item.title)
                        self?.update(item.dbid) { $0.note = error.localizedDescription }
                    }
                }
                guard !ready.isEmpty else { continue }
                self?.activity = .writing(start, plan.count, L.t("正在写入 iPod", "Writing to the iPod"))
                let originals = ready.compactMap { byID[$0.dbid] }
                let firstBatch = !backedUp
                let currentTotal = total
                let result = await Task.detached(priority: .userInitiated) { () -> Result<IPodUpgradeResult, Error> in
                    do {
                        _ = try IPodExport.copy(originals, from: device, root: root)
                        return .success(try NativeLibraryService(root: root).upgrade(ready, expectedTotal: currentTotal,
                                                                                     backup: firstBatch, on: device))
                    } catch { return .failure(error) }
                }.value
                guard let self else { return }
                switch result {
                case .success(let done):
                    backedUp = true
                    total = done.total
                    outcome.upgraded += ready.count
                    outcome.exports += originals.count
                    for entry in ready {
                        self.update(entry.dbid) { $0.upgraded = true; $0.note = nil }
                        self.selection.remove(entry.dbid)
                        // The song now lives on the iPod and the original is in "iPod Exports";
                        // the download would otherwise sit unseen in "iPod Upgrades".
                        if entry.staged { try? FileManager.default.removeItem(at: entry.file) }
                        if let cover = entry.cover { try? FileManager.default.removeItem(at: cover) }
                        if let download = UpgradePaths.download(root: root, dbid: entry.dbid) { try? FileManager.default.removeItem(at: download) }
                    }
                    self.save()
                case .failure(let error):
                    outcome.error = error.localizedDescription
                    Task.detached { IPodFlush.flush(device) }
                    self.activity = .idle
                    self.save()
                    onFinish(outcome)
                    return
                }
            }
            Task.detached { IPodFlush.flush(device) }
            self?.scanDownloads()
            self?.activity = .idle
            self?.save()
            onFinish(outcome)
        }
    }
}

/// What the helper needs to swap one song.
struct UpgradePlanItem: @unchecked Sendable {
    let dbid: String
    let file: URL
    /// The file is a 16-bit copy made for the iPod and can be deleted afterwards.
    let staged: Bool
    let cover: URL?
    let fields: [String: Any]

    var json: [String: Any] {
        var value: [String: Any] = ["dbid": dbid, "file": file.path, "fields": fields]
        if let cover { value["cover"] = cover.path }
        return value
    }
}


enum UpgradePreparer {
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    /// Picks or makes the file the iPod can play (ALAC 16-bit at a supported
    /// rate) and gathers the fields to write.
    nonisolated static func prepare(_ item: UpgradeItem, root: URL, profile: IPodProfile, fill: Bool) throws -> UpgradePlanItem {
        guard let source = UpgradePaths.download(root: root, dbid: item.dbid), let hit = item.hit else {
            throw Failure(message: L.t("找不到下载的文件", "The downloaded file is missing"))
        }
        try FileManager.default.createDirectory(at: UpgradePaths.staging(root: root), withIntermediateDirectories: true)
        let spec = try NativeAudioTools.probe(source)
        guard spec.isLossless else {
            throw Failure(message: L.t("Apple Music 只提供有损版本，保留原文件", "Apple Music only has a lossy version; the original stays"))
        }
        guard let bits = spec.bits, bits >= 16, spec.channels <= 2 else {
            throw Failure(message: L.t("下载的文件规格无法识别", "Couldn't read the downloaded file's format"))
        }
        var file = source, staged = false
        let fits = profile.losslessSpecifications.contains { $0.bits == bits && $0.rate == spec.rate && $0.channels == spec.channels }
        if !(fits && spec.codec == "alac") {
            // Same rule as the regular import: keep 44.1 kHz-family audio at 44.1, else the highest allowed rate.
            let rates = profile.losslessSpecifications.map(\.rate).filter { $0 <= spec.rate }
            let rate = spec.rate % 44100 == 0 && rates.contains(44100) ? 44100 : rates.max() ?? 44100
            let target = NativeAudioSpec(codec: "alac", bits: 16, rate: rate, channels: spec.channels)
            guard profile.losslessSpecifications.contains(target), spec.rate >= 44100 else {
                throw Failure(message: L.t("这台 iPod 放不了这个规格", "This iPod can't play this format"))
            }
            let staging = UpgradePaths.staging(root: root).appendingPathComponent("\(item.dbid).m4a")
            try? FileManager.default.removeItem(at: staging)
            let input = NativeAudioItem(url: source, sourceRoot: UpgradePaths.folder(root: root),
                                        signature: try NativeAudioTools.signature(source), spec: spec,
                                        disposition: .deferred, reason: "", target: target)
            _ = try NativeAudioTools.convert(input, to: staging, target: target)
            file = staging; staged = true
        }
        let audio = try AVAudioFile(forReading: file)
        let durationMs = Int(Double(audio.length) / audio.processingFormat.sampleRate * 1000)
        let bytes = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.doubleValue ?? 0
        guard durationMs > 1000, bytes > 0 else { throw Failure(message: L.t("下载的文件不完整", "The download is incomplete")) }
        var fields: [String: Any] = [
            "filetype": "Apple Lossless audio file",
            "bitrate": Int((bytes * 8 / Double(durationMs)).rounded()),
            "duration": durationMs,
            "sampleRate": Int(audio.processingFormat.sampleRate)
        ]
        var cover: URL?
        if fill {
            if let album = hit.album, !album.isEmpty { fields["album"] = album; fields["albumArtist"] = hit.artist }
            if let number = hit.trackNumber { fields["trackNumber"] = number }
            if let disc = hit.discNumber { fields["discNumber"] = disc }
            if let year = hit.year { fields["year"] = year }
            if let genre = hit.genre { fields["genre"] = genre }
            let art = UpgradePaths.staging(root: root).appendingPathComponent("\(item.dbid).jpg")
            try? FileManager.default.removeItem(at: art)
            if (try? NativeAudioTools.run("ffmpeg", ["-v", "error", "-y", "-i", source.path, "-map", "0:v:0", "-frames:v", "1",
                                                       "-vf", "scale=600:600:force_original_aspect_ratio=decrease", art.path], timeout: 30)) != nil,
               FileManager.default.fileExists(atPath: art.path) {
                cover = art
            }
        }
        return UpgradePlanItem(dbid: item.dbid, file: file, staged: staged, cover: cover, fields: fields)
    }
}

struct IPodUpgradeResult: Sendable {
    let upgraded: Int
    let total: Int
    let backup: URL?
}
