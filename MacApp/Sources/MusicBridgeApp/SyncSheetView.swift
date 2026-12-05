import AppKit
import SwiftUI

/// "Sync to iPod" confirmation: three numbers, one optional choice, one promise.
struct SyncSheet: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette

    private var sync: SyncCoordinator { app.sync }

    var body: some View {
        ModalCard(onDismiss: { sync.cancel() }) {
            VStack(alignment: .leading, spacing: 0) {
                Text(L.t("同步到 iPod", "Sync to iPod")).font(.system(size: 19, weight: .semibold)).tracking(-0.3)
                    .foregroundStyle(palette.ink)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(palette.ink2).padding(.top, 4)

                HStack(alignment: .top, spacing: 0) {
                    stat("+\(sync.confirmCount)", L.t("首新增", "new songs")).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1.4)
                    stat("0", L.t("删除", "deleted")).frame(maxWidth: .infinity, alignment: .leading)
                    stat("0", L.t("修改", "changed")).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 24).padding(.bottom, 22)
                .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 0.5) }

                if !sync.convertible.isEmpty { decisionRow.padding(.top, 18) }
                if sync.blockedCount > 0 {
                    row(icon: "minus.circle", text: L.t("\(sync.blockedCount) 首无法确认音频规格，这次会跳过。", "\(L.songs(sync.blockedCount)) couldn't be checked and will be skipped."))
                        .padding(.top, 14)
                }
                row(icon: "checkmark.shield", text: L.t("写入前自动备份曲库与封面索引，完成后核对曲目数。", "The iPod library is backed up first and the song count is verified afterwards."))
                    .padding(.top, 16)

                HStack(spacing: 10) {
                    Spacer()
                    Button(L.t("取消", "Cancel")) { sync.cancel() }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                    Button { sync.confirm() } label: {
                        Text(L.t("同步 \(sync.confirmCount) 首", "Sync \(L.songs(sync.confirmCount))")).contentTransition(.numericText())
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 34))
                    .keyboardShortcut(.defaultAction)
                    .disabled(sync.confirmCount == 0)
                }
                .padding(.top, 26)
            }
            .padding(30)
            .frame(width: 440)
            .animation(Motion.spring, value: sync.downconvert)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let device = app.model.device, let total = device.totalBytes {
            parts.append(L.gb(total))
        }
        if let count = app.library.deviceTrackCount { parts.append(L.t("现有 \(count) 首", "\(count) songs on it")) }
        if sync.existingCount > 0 { parts.append(L.t("\(sync.existingCount) 首已存在会跳过", "\(sync.existingCount) already there")) }
        return parts.joined(separator: " · ")
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 40, weight: .semibold)).tracking(-1.6).foregroundStyle(palette.ink)
                .contentTransition(.numericText())
            Text(label).font(.system(size: 12)).foregroundStyle(palette.ink2)
        }
    }

    private var decisionRow: some View {
        let albums = sync.convertibleAlbums
        let name = albums.count == 1 ? L.t("《\(albums[0])》", "“\(albums[0])”") : L.t("\(albums.count) 张专辑", "\(albums.count) albums")
        let bits = sync.convertible.first?.spec?.bits.map { "\($0)-bit" } ?? L.t("高规格", "high-resolution")
        let target = sync.convertible.first?.target.map { "\($0.bits ?? 16)-bit / \(String(format: "%g", Double($0.rate) / 1000)) kHz" } ?? "16-bit / 44.1 kHz"
        return HStack(alignment: .top, spacing: 12) {
            Circle().fill(palette.amber).frame(width: 7, height: 7).shadow(color: palette.amber, radius: 4).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(L.t("\(name)\(sync.convertible.count) 首是 \(bits)", "\(name): \(L.songs(sync.convertible.count)) are \(bits)"))
                    .font(.system(size: 13)).foregroundStyle(palette.ink)
                Text(L.t("这台 iPod 的导入目标是 \(target)。可以另存一份降规格的副本一并导入，原文件不会改动。",
                         "This iPod's target is \(target). A converted copy can be added; your original files stay untouched."))
                    .font(.system(size: 12)).foregroundStyle(palette.ink2).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { sync.downconvert }, set: { value in withAnimation(Motion.spring) { sync.downconvert = value } }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }

    private func row(icon: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12)).foregroundStyle(palette.ink2)
    }
}

/// Everything that used to be a settings page, in one popover.
struct SettingsPanel: View {
    @ObservedObject var app: AppState
    @ObservedObject var l10n = L.shared
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            group(L.t("APPLE 账号", "APPLE ACCOUNT")) {
                kv(L.t("状态", "Status"), accountStatus, ok: app.model.appleLoginState == .signedIn)
                HStack {
                    Spacer()
                    Button(app.model.appleLoginState == .signedIn ? L.t("重新登录", "Sign in again") : L.t("登录", "Sign in")) {
                        app.settingsOpen = false; app.model.openAppleLogin()
                    }
                    .controlSize(.small)
                    .disabled(app.model.componentsMissing)
                }
                Picker(L.t("音质上限", "Quality"), selection: Binding(get: { app.model.quality }, set: { app.model.quality = $0 })) {
                    Text(L.t("无损 · 最高 48 kHz", "Lossless · up to 48 kHz")).tag(AudioQuality.lossless)
                    Text(L.t("高解析度 · 最高 192 kHz", "Hi-Res · up to 192 kHz")).tag(AudioQuality.hiRes)
                }
                .pickerStyle(.menu).controlSize(.small)
            }
            group(L.t("曲库", "LIBRARY")) {
                HStack {
                    Text(L.t("位置", "Location")).foregroundStyle(palette.ink2)
                    Spacer()
                    Button("AM-DL downloads ›") {
                        let folder = app.model.root.appendingPathComponent("AM-DL downloads")
                        NSWorkspace.shared.open(FileManager.default.fileExists(atPath: folder.path) ? folder : app.model.root)
                    }
                    .buttonStyle(.link)
                }
            }
            group(L.t("组件", "COMPONENTS")) {
                kv(L.t("下载服务", "Download service"), app.model.wrapperReady ? L.t("运行中", "Running") : L.t("未运行", "Not running"), ok: app.model.wrapperReady)
                kv("FFmpeg", ffmpegOK ? L.t("已安装", "Installed") : L.t("未找到", "Not found"), ok: ffmpegOK)
                kv("podkit", podkitOK ? "0.6.0" : L.t("未找到", "Not found"), ok: podkitOK)
            }
            group(L.t("界面", "APPEARANCE")) {
                Picker(L.t("语言", "Language"), selection: $l10n.language) {
                    Text(L.t("跟随系统", "System")).tag(AppLanguage.system)
                    Text("中文").tag(AppLanguage.zh)
                    Text("English").tag(AppLanguage.en)
                }
                .pickerStyle(.menu).controlSize(.small)
                Picker(L.t("外观", "Theme"), selection: $l10n.appearance) {
                    Text(L.t("深色", "Dark")).tag(AppAppearance.dark)
                    Text(L.t("浅色", "Light")).tag(AppAppearance.light)
                    Text(L.t("跟随系统", "System")).tag(AppAppearance.system)
                }
                .pickerStyle(.segmented).controlSize(.small)
                HStack {
                    Spacer()
                    Button(L.t("运行日志…", "Activity log…")) { app.settingsOpen = false; app.logsOpen = true }
                        .buttonStyle(.link)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.vertical, 6)
        .frame(width: 310)
    }

    private var accountStatus: String {
        switch app.model.appleLoginState {
        case .signedIn:
            let regions = app.model.appleRegions.map { $0.uppercased() }.joined(separator: ", ")
            return L.t("已登录", "Signed in") + (regions.isEmpty ? "" : L.t(" · 地区 ", " · ") + regions)
        case .signedOut: return L.t("未登录", "Signed out")
        case .unknown: return app.model.appleServiceSeenReady ? L.t("服务未启动", "Service idle") : L.t("未登录", "Signed out")
        }
    }

    private var ffmpegOK: Bool { (try? NativeAudioTools.tool("ffprobe")) != nil }
    private var podkitOK: Bool { NativeIPodImporter(root: app.model.root).engineURL() != nil }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 11, weight: .semibold)).tracking(0.5).foregroundStyle(palette.ink3)
            content()
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 0.5).padding(.horizontal, 12) }
    }

    private func kv(_ key: String, _ value: String, ok: Bool) -> some View {
        HStack {
            Text(key).foregroundStyle(palette.ink2)
            Spacer()
            Circle().fill(ok ? palette.ink : palette.amber).frame(width: 6, height: 6)
            Text(value).foregroundStyle(palette.ink)
        }
    }
}
