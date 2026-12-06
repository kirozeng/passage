import Foundation
import SwiftUI

/// Interface language. `.system` follows the first preferred macOS language.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, zh, en
    var id: String { rawValue }
}

/// Window appearance. The design is dark-first.
enum AppAppearance: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self { case .dark: return .dark; case .light: return .light; case .system: return nil }
    }
}

/// Bilingual strings live side by side at the call site (`L.t("曲库", "Library")`),
/// so a missing translation is impossible to ship unnoticed.
@MainActor
final class L: ObservableObject {
    static let shared = L()
    private let defaults = UserDefaults.standard

    @Published var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: "appLanguage"); L.isEnglish = resolveEnglish() }
    }
    @Published var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: "appAppearance") }
    }

    /// Read from any context; updated only on the main actor.
    nonisolated(unsafe) private(set) static var isEnglish = false

    private init() {
        language = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .system
        appearance = AppAppearance(rawValue: defaults.string(forKey: "appAppearance") ?? "") ?? .dark
        L.isEnglish = resolveEnglish()
    }

    private func resolveEnglish() -> Bool {
        switch language {
        case .zh: return false
        case .en: return true
        case .system: return !(Locale.preferredLanguages.first ?? "zh").hasPrefix("zh")
        }
    }

    nonisolated static func t(_ zh: String, _ en: String) -> String { isEnglish ? en : zh }

    /// "12 首" / "12 songs" (singular aware).
    nonisolated static func songs(_ n: Int) -> String { isEnglish ? "\(n) \(n == 1 ? "song" : "songs")" : "\(n) 首" }
    nonisolated static func albums(_ n: Int) -> String { isEnglish ? "\(n) \(n == 1 ? "album" : "albums")" : "\(n) 张专辑" }
    nonisolated static func gb(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }
    /// One decimal under 100 MB so similar songs can be told apart.
    nonisolated static func fileSize(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        return mb < 100 ? String(format: "%.1f MB", mb) : String(format: "%.0f MB", mb)
    }
    nonisolated static func mb(_ bytes: Int64) -> String {
        bytes >= 1_000_000_000 ? gb(bytes) : String(format: "%.0f MB", Double(bytes) / 1_000_000)
    }

    /// Engine messages are written in Chinese. In English mode translate the
    /// ones a user is likely to meet; anything else keeps its original text
    /// under an English heading rather than being silently dropped.
    nonisolated static func engineText(_ text: String) -> String {
        guard isEnglish else { return text }
        let known: [(String, String)] = [
            ("Apple 账号尚未登录", "Apple account is not signed in. Open Settings and sign in."),
            ("Apple 账号未登录", "Apple account is not signed in"),
            ("设备暂时无法导入", "The iPod can't be written right now"),
            ("请确认 iPod 已以可写方式挂载后重试。", "Make sure the iPod is mounted as writable, then try again."),
            ("这台设备暂不支持", "This device isn't supported yet"),
            ("未能安全弹出", "Couldn't eject the iPod safely"),
            ("删除未确认完成", "The removal couldn't be confirmed"),
            ("iPod 曲库已变化，请刷新后再删除。", "The iPod library changed. Refresh and try again."),
            ("有歌曲已不在 iPod 上，请刷新后再删除。", "Some songs are no longer on the iPod. Refresh and try again."),
            ("删除后回读不符", "The iPod didn't read back as expected after removing. Keep it connected and check the backup."),
            ("当前版本只支持原生 iPod 曲库同步。", "This version only syncs to the stock iPod library."),
            ("原生导入预览未完成", "Couldn't prepare the sync preview"),
            ("原生导入未完成", "Sync didn't finish"),
            ("设备已变化", "The iPod changed"),
            ("请重新连接并预览。", "Reconnect it and preview again."),
            ("转换阶段未确认完成", "Conversion step didn't finish"),
            ("下载未完成", "Download didn't finish"),
            ("没有可下载的链接", "That doesn't look like a supported link"),
            ("具体机型尚未确认或未适配", "The iPod model isn't confirmed or supported yet."),
            ("尚未安装原生导入引擎", "The sync engine (podkit 0.6.0) isn't installed."),
            ("原生导入需要 podkit 0.6.0", "Sync needs podkit 0.6.0; this version isn't supported."),
            ("原生音乐库不可用或设备已变化", "The iPod library isn't available or the device changed."),
            ("导入计划无法确认", "The sync plan couldn't be confirmed or would modify existing songs, so nothing was written."),
            ("设备音乐库或待导入文件已变化", "The iPod library or your files changed. Preview again."),
            ("原生同步未完整成功", "Sync didn't fully complete. Keep the iPod connected; a database backup is in work/native-imports."),
            ("原生数据库备份未通过", "The database backup failed, so nothing was written."),
            ("音频处理需要 FFmpeg 与 ffprobe。", "FFmpeg and ffprobe are required."),
        ]
        for (zh, en) in known where text.hasPrefix(zh) { return en }
        return text
    }
}
