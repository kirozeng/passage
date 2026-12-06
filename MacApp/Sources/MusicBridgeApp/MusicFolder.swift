import Foundation

/// Where the music lives: the download folders (`AM-DL*`), "iPod Exports" and
/// "iPod Upgrades". Defaults to the project folder and can be moved anywhere,
/// an external disk included. App data (work/, config.yaml, tools) stays put.
enum MusicFolder {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    nonisolated static let exportsName = "iPod Exports"
    nonisolated static let upgradesName = "iPod Upgrades"
    nonisolated static let downloadsName = "AM-DL downloads"
    /// The downloader's save-folder keys and their folder names.
    nonisolated static let saveFolders = [("alac-save-folder", "AM-DL downloads"), ("atmos-save-folder", "AM-DL-Atmos downloads"),
                                          ("aac-save-folder", "AM-DL-AAC downloads"), ("mv-save-folder", "AM-DL-MV downloads")]

    nonisolated static func size(_ bytes: Int64) -> String { bytes < 1_000_000_000 ? L.mb(bytes) : L.gb(bytes) }

    nonisolated static func settingFile(root: URL) -> URL { root.appendingPathComponent("work/music-folder.txt") }

    /// The folder chosen by the user, or nil for the project folder.
    nonisolated static func custom(root: URL) -> URL? {
        guard let text = try? String(contentsOf: settingFile(root: root), encoding: .utf8) else { return nil }
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    nonisolated static func base(root: URL) -> URL { custom(root: root) ?? root }
    nonisolated static func downloads(root: URL) -> URL { base(root: root).appendingPathComponent(downloadsName, isDirectory: true) }

    /// False when the chosen folder is on a disk that isn't connected.
    nonisolated static func isReachable(root: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: base(root: root).path, isDirectory: &directory) && directory.boolValue
    }

    nonisolated static func unreachable(root: URL) -> Failure {
        Failure(message: L.t("音乐库在 \(base(root: root).path)，但这个位置现在打不开（外接硬盘没连接？）。连上后再试，或在设置里换回别的位置。",
                             "The music library is at \(base(root: root).path), which isn't available right now (is the drive connected?)."))
    }

    nonisolated static func set(_ folder: URL?, root: URL) throws {
        let file = settingFile(root: root)
        if let folder, realPath(folder) != realPath(root) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (realPath(folder) + "\n").write(to: file, atomically: true, encoding: .utf8)
        } else if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// The real path on disk (no symlinks; keeps /private on macOS, unlike
    /// `resolvingSymlinksInPath`), which the iPod helper also checks against.
    nonisolated static func realPath(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.standardizedFileURL.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The music folders present in a folder.
    nonisolated static func items(in folder: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return entries.filter { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("AM-DL") || name == exportsName || name == upgradesName else { return false }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Points the downloader's save folders at the current location: plain
    /// names inside the project folder (as before), absolute paths elsewhere.
    nonisolated static func configuring(_ configuration: String, root: URL) -> String {
        let custom = custom(root: root)
        var result = configuration
        for (key, name) in saveFolders {
            let value = custom.map { "\"" + realPath($0) + "/" + name + "\"" } ?? name
            let line = "\(key): \(value)"
            if let range = result.range(of: "(?m)^\(key):[^\\n]*", options: .regularExpression) {
                result.replaceSubrange(range, with: line)
            } else {
                result += (result.hasSuffix("\n") ? "" : "\n") + line + "\n"
            }
        }
        return result
    }
}

/// What moving the music to another folder involves, worked out before asking.
struct MusicMovePlan: Sendable, Identifiable {
    enum Kind: Sendable { case move, adopt, switchOnly }
    let id = UUID()
    let source: URL
    let destination: URL
    let kind: Kind
    /// Folders to move (in `source`); for `adopt`, the ones found at the destination.
    let items: [URL]
    let bytes: Int64
    let files: Int
    let sameVolume: Bool
    let freeBytes: Int64?
    let toDefault: Bool
}

struct MusicMoveProgress: Sendable, Equatable {
    var done: Int64
    var total: Int64
    var name: String
    var deleting = false
}

enum MusicFolderMover {
    typealias Failure = MusicFolder.Failure

    /// Checks the destination and measures what would move. Read-only.
    nonisolated static func plan(root: URL, to chosen: URL, devicePath: String?) throws -> MusicMovePlan {
        let fm = FileManager.default
        let source = URL(fileURLWithPath: MusicFolder.realPath(MusicFolder.base(root: root)), isDirectory: true)
        let destinationPath = MusicFolder.realPath(chosen)
        let destination = URL(fileURLWithPath: destinationPath, isDirectory: true)
        let toDefault = destinationPath == MusicFolder.realPath(root)
        func inside(_ path: String, _ folder: String) -> Bool { path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }

        guard destinationPath != source.path else {
            throw Failure(message: L.t("音乐库已经在这个位置了。", "The music library is already here."))
        }
        if destinationPath.contains(where: { "\"#\\\n\r".contains($0) }) {
            throw Failure(message: L.t("文件夹路径里有 \" # \\ 这类字符，下载器认不出来。换个名字简单的文件夹。", "The folder path contains characters the downloader can't use (\" # \\)."))
        }
        var directory: ObjCBool = false
        guard fm.fileExists(atPath: destinationPath, isDirectory: &directory), directory.boolValue else {
            throw Failure(message: L.t("找不到这个文件夹。", "That folder doesn't exist."))
        }
        guard fm.isWritableFile(atPath: destinationPath) else {
            throw Failure(message: L.t("没有这个文件夹的写入权限。", "This folder isn't writable."))
        }
        if let devicePath, inside(destinationPath, MusicFolder.realPath(URL(fileURLWithPath: devicePath))) {
            throw Failure(message: L.t("不能把音乐库放在 iPod 上。", "The library can't live on the iPod."))
        }
        if !toDefault, inside(destinationPath, MusicFolder.realPath(root.appendingPathComponent("work"))) {
            throw Failure(message: L.t("这个文件夹是软件自己的数据目录，换一个。", "That folder holds the app's own data; pick another."))
        }
        let sourceItems = MusicFolder.items(in: source)
        if let parent = sourceItems.first(where: { inside(destinationPath, MusicFolder.realPath($0)) }) {
            throw Failure(message: L.t("不能放进现有音乐库的 “\(parent.lastPathComponent)” 里面。", "It can't go inside “\(parent.lastPathComponent)”."))
        }
        let existing = MusicFolder.items(in: destination)
        let sameVolume = volume(source) != nil && volume(source) == volume(destination)
        // "Important usage" capacity is 0 on removable drives; fall back to the plain figure there.
        let capacity = try? destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let free = (capacity?.volumeAvailableCapacityForImportantUsage).flatMap { $0 > 0 ? $0 : nil }
            ?? (capacity?.volumeAvailableCapacity).map(Int64.init)

        if !existing.isEmpty {
            // Merging two libraries is not attempted; an existing library there is either adopted or left alone.
            guard sourceItems.isEmpty else {
                throw Failure(message: L.t("目标文件夹里已经有 “\(existing.map(\.lastPathComponent).joined(separator: "”“"))”。请选一个空文件夹，或先把它们移走。",
                                           "That folder already has “\(existing.map(\.lastPathComponent).joined(separator: "”, “"))”. Pick an empty folder or move them first."))
            }
            let size = measure(existing)
            return MusicMovePlan(source: source, destination: destination, kind: .adopt, items: existing, bytes: size.bytes, files: size.files,
                                 sameVolume: sameVolume, freeBytes: free, toDefault: toDefault)
        }
        if sourceItems.isEmpty {
            return MusicMovePlan(source: source, destination: destination, kind: .switchOnly, items: [], bytes: 0, files: 0,
                                 sameVolume: sameVolume, freeBytes: free, toDefault: toDefault)
        }
        let size = measure(sourceItems)
        // Keep some room on the destination: 5% of the library, 64 MB to 512 MB.
        let margin = min(512 * 1024 * 1024, max(64 * 1024 * 1024, size.bytes / 20))
        if !sameVolume, let free, free < size.bytes + margin {
            throw Failure(message: L.t("目标磁盘空间不够：需要 \(MusicFolder.size(size.bytes + margin))，只剩 \(MusicFolder.size(free))。",
                                       "Not enough space: \(MusicFolder.size(size.bytes + margin)) needed, \(MusicFolder.size(free)) free."))
        }
        return MusicMovePlan(source: source, destination: destination, kind: .move, items: sourceItems, bytes: size.bytes, files: size.files,
                             sameVolume: sameVolume, freeBytes: free, toDefault: toDefault)
    }

    struct Outcome: Sendable { var leftovers: [String] = [] }

    /// Moves the music and switches the setting. Within one disk the folders
    /// are renamed. Across disks every file is copied into a hidden staging
    /// folder and checked (count and sizes) before anything is switched; the
    /// originals are deleted only after the switch, and only when asked.
    nonisolated static func run(_ plan: MusicMovePlan, root: URL, deleteOriginals: Bool,
                                progress: @escaping @Sendable (MusicMoveProgress) -> Void) throws -> Outcome {
        let fm = FileManager.default
        switch plan.kind {
        case .adopt, .switchOnly:
            try MusicFolder.set(plan.toDefault ? nil : plan.destination, root: root)
            return Outcome()
        case .move:
            break
        }
        for item in plan.items where fm.fileExists(atPath: plan.destination.appendingPathComponent(item.lastPathComponent).path) {
            throw Failure(message: L.t("目标文件夹里已经有 “\(item.lastPathComponent)”。", "“\(item.lastPathComponent)” already exists there."))
        }
        if plan.sameVolume {
            var moved: [(URL, URL)] = []
            do {
                for item in plan.items {
                    let target = plan.destination.appendingPathComponent(item.lastPathComponent, isDirectory: true)
                    progress(MusicMoveProgress(done: 0, total: plan.bytes, name: item.lastPathComponent))
                    try fm.moveItem(at: item, to: target)
                    moved.append((item, target))
                }
                try MusicFolder.set(plan.toDefault ? nil : plan.destination, root: root)
            } catch {
                for (original, target) in moved.reversed() { try? fm.moveItem(at: target, to: original) }
                throw Failure(message: L.t("移动没有完成，已放回原处：\(error.localizedDescription)", "The move didn't finish and was undone: \(error.localizedDescription)"))
            }
            return Outcome()
        }

        let staging = plan.destination.appendingPathComponent(".Music Bridge 迁移中", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var done: Int64 = 0
        var reported = Date.distantPast
        do {
            for item in plan.items {
                let target = staging.appendingPathComponent(item.lastPathComponent, isDirectory: true)
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                guard let walker = fm.enumerator(at: item, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]) else {
                    throw Failure(message: L.t("读不了 “\(item.lastPathComponent)”。", "Couldn't read “\(item.lastPathComponent)”."))
                }
                let prefix = item.path.count + 1
                for case let file as URL in walker {
                    if Task.isCancelled { throw CancellationError() }
                    let relative = String(file.path.dropFirst(prefix))
                    let copy = target.appendingPathComponent(relative)
                    let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
                    if values.isDirectory == true && values.isSymbolicLink != true {
                        try fm.createDirectory(at: copy, withIntermediateDirectories: true)
                        continue
                    }
                    try fm.copyItem(at: file, to: copy)
                    if values.isSymbolicLink != true {
                        let size = Int64(values.fileSize ?? 0)
                        let copied = Int64((try copy.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? -1)
                        guard copied == size else {
                            throw Failure(message: L.t("“\(relative)” 拷贝后大小不符。", "“\(relative)” didn't copy completely."))
                        }
                        done += size
                    }
                    // A few updates a second are enough for the bar.
                    if Date().timeIntervalSince(reported) > 0.1 {
                        reported = Date()
                        progress(MusicMoveProgress(done: done, total: plan.bytes, name: file.lastPathComponent))
                    }
                }
            }
            let copied = measure(plan.items.map { staging.appendingPathComponent($0.lastPathComponent) })
            let original = measure(plan.items)
            guard copied.files == original.files, copied.bytes == original.bytes else {
                throw Failure(message: L.t("拷贝后核对不符（文件数或大小不一致）。", "The copy didn't match the original (file count or size)."))
            }
            for item in plan.items {
                try fm.moveItem(at: staging.appendingPathComponent(item.lastPathComponent), to: plan.destination.appendingPathComponent(item.lastPathComponent))
            }
            try? fm.removeItem(at: staging)
            try MusicFolder.set(plan.toDefault ? nil : plan.destination, root: root)
        } catch {
            // Nothing was switched yet: drop the partial copy and keep using the original.
            try? fm.removeItem(at: staging)
            for item in plan.items {
                let placed = plan.destination.appendingPathComponent(item.lastPathComponent)
                if MusicFolder.custom(root: root).map(MusicFolder.realPath) != plan.destination.path { try? fm.removeItem(at: placed) }
            }
            if error is CancellationError { throw Failure(message: L.t("已停止，音乐库还在原来的位置。", "Stopped; the library stays where it was.")) }
            throw error
        }
        var outcome = Outcome()
        if deleteOriginals {
            progress(MusicMoveProgress(done: plan.bytes, total: plan.bytes, name: "", deleting: true))
            for item in plan.items {
                do { try fm.removeItem(at: item) } catch { outcome.leftovers.append(item.lastPathComponent) }
            }
        }
        return outcome
    }

    nonisolated static func measure(_ folders: [URL]) -> (bytes: Int64, files: Int) {
        var bytes: Int64 = 0, files = 0
        for folder in folders {
            guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { continue }
            for case let file as URL in walker {
                guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else { continue }
                bytes += Int64(values.fileSize ?? 0); files += 1
            }
        }
        return (bytes, files)
    }

    private nonisolated static func volume(_ url: URL) -> String? {
        guard let id = (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier else { return nil }
        return String(describing: id)
    }
}
