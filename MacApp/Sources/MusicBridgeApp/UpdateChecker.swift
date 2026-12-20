import Foundation

/// The newest app release published on this fork's GitHub repository, as
/// offered to the user by the update banner. Component-pack tags are ignored.
struct AppRelease: Equatable {
    let major: Int
    let minor: Int
    let tag: String
    let title: String
    let pageURL: URL

    var displayVersion: String { "v\(major).\(minor)" }
}

enum UpdateChecker {
    /// Release tags look like "app-2026-12-04-v82": the trailing number
    /// packs major and minor together (82 = 8.2, 8 = 8.0). Returns nil
    /// for anything that is not an app release tag.
    static func version(fromTag tag: String) -> (major: Int, minor: Int)? {
        guard tag.hasPrefix("app-"), let dash = tag.lastIndex(of: "v") else { return nil }
        let digits = tag[tag.index(after: dash)...]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
        if digits.count == 1, let major = Int(digits) { return (major, 0) }
        guard let major = Int(digits.dropLast()), let minor = Int(digits.suffix(1)) else { return nil }
        return (major, minor)
    }

    /// The running app's own version, from the bundle's
    /// CFBundleShortVersionString ("8.2"). Nil when the bundle carries
    /// no version (bare test builds), which disables the update check.
    static func version(fromShortVersion string: String) -> (major: Int, minor: Int)? {
        let parts = string.split(separator: ".")
        guard let first = parts.first, let major = Int(first) else { return nil }
        if parts.count > 1, let minor = Int(parts[1]) { return (major, minor) }
        return (major, 0)
    }

    static func currentVersion() -> (major: Int, minor: Int)? {
        guard let string = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else { return nil }
        return version(fromShortVersion: string)
    }

    static func isNewer(_ candidate: (major: Int, minor: Int), than current: (major: Int, minor: Int)) -> Bool {
        candidate.major != current.major ? candidate.major > current.major : candidate.minor > current.minor
    }

    /// Picks the newest app release out of a GitHub releases-list
    /// response, skipping drafts, prereleases and component packs.
    static func pickAppRelease(from data: Data) -> AppRelease? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var best: AppRelease?
        for entry in list {
            if (entry["draft"] as? Bool) == true || (entry["prerelease"] as? Bool) == true { continue }
            guard let tag = entry["tag_name"] as? String,
                  let version = version(fromTag: tag),
                  let urlString = entry["html_url"] as? String,
                  let url = URL(string: urlString) else { continue }
            let release = AppRelease(major: version.major, minor: version.minor, tag: tag,
                                     title: (entry["name"] as? String) ?? tag, pageURL: url)
            if let current = best, !isNewer((release.major, release.minor), than: (current.major, current.minor)) { continue }
            best = release
        }
        return best
    }
}
