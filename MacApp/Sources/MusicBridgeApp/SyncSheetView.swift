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
                    stat("\(sync.existingCount)", L.t("首已存在", "already there")).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 24).padding(.bottom, 22)
                .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 0.5) }

                if !sync.convertible.isEmpty { decisionRow.padding(.top, 18) }
                if sync.blockedCount > 0 {
                    row(icon: "minus.circle", text: L.t("\(sync.blockedCount) 首无法确认音频规格，这次会跳过。", "\(L.songs(sync.blockedCount)) couldn't be checked and will be skipped."))
                        .padding(.top, 14)
                }
                row(icon: "checkmark.shield", text: L.t("本次仅新增，不会删除或修改设备上已有歌曲；写入前自动备份并核对曲目数。", "This run only adds songs; existing songs are not deleted or modified. The library is backed up first."))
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
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
            header
            section(L.t("Apple Music", "Apple Music")) {
                accountRow
                divider
                row(icon: "waveform", title: L.t("音质上限", "Quality")) {
                    Segmented(selection: Binding(get: { app.model.quality }, set: { app.model.quality = $0 }),
                              options: [(AudioQuality.lossless, L.t("无损 48k", "Lossless 48k")), (.hiRes, L.t("高解析 192k", "Hi-Res 192k"))])
                }
            }
            section(L.t("下载策略", "Download strategy")) {
                row(icon: "arrow.down.circle", title: L.t("优先通道", "Preferred channel"), detail: L.t("Apple 负责匹配；网易云可作为已登录账号的备用源。", "Apple matches first; NetEase can fill gaps when signed in.")) {
                    Segmented(selection: Binding(get: { app.model.downloadStrategy }, set: { app.model.downloadStrategy = $0 }),
                              options: [(.appleFirst, L.t("Apple", "Apple")), (.neteaseFirst, L.t("网易云", "NetEase"))])
                }
                divider
                Toggle(isOn: Binding(get: { app.model.fallbackEnabled }, set: { app.model.fallbackEnabled = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("Apple 没货时使用备用源", "Use a fallback when Apple has no match"))
                        Text(L.t("只使用已匹配的网易云曲目，不会自动引入新平台。", "Only exact matched NetEase tracks are used."))
                            .font(.system(size: 11.5)).foregroundStyle(palette.ink2)
                    }
                }
                .toggleStyle(.switch).tint(palette.button).padding(12)
                divider
                Toggle(L.t("保留原始封面", "Keep original cover"), isOn: Binding(get: { app.model.originalCover }, set: { app.model.originalCover = $0 }))
                    .toggleStyle(.switch).tint(palette.button).padding(12)
                Toggle(L.t("导入 iPod 时写入 256px 封面", "Write 256px covers to iPod"), isOn: Binding(get: { app.model.ipodCover256 }, set: { app.model.ipodCover256 = $0 }))
                    .toggleStyle(.switch).tint(palette.button).padding(12)
            }
            section(L.t("曲库", "Library")) {
                Button {
                    let folder = MusicFolder.downloads(root: app.model.root)
                    NSWorkspace.shared.open(FileManager.default.fileExists(atPath: folder.path) ? folder : MusicFolder.base(root: app.model.root))
                } label: {
                    row(icon: "folder", title: "AM-DL downloads", detail: libraryDetail) {
                        Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink3)
                    }
                }
                .buttonStyle(RowButtonStyle())
                divider
                MusicFolderRow(app: app)
            }
            section(L.t("完整工作台", "Full workspace")) {
                Button {
                    app.settingsOpen = false
                    app.fullWorkspaceOpen = true
                } label: {
                    row(icon: "rectangle.3.group", title: L.t("打开完整工作台", "Open full workspace"),
                        detail: L.t(".ncm 解码、网易云扫码登录、设备选择、导入方式、备用源和封面策略都在这里。",
                                     ".ncm decoding, NetEase QR login, device selection, import modes, fallback and cover settings live here.")) {
                        Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink3)
                    }
                }
                .buttonStyle(RowButtonStyle())
                divider
                Button {
                    app.settingsOpen = false
                    app.model.startNeteaseLogin()
                    app.fullWorkspaceOpen = true
                } label: {
                    row(icon: "qrcode", title: L.t("网易云扫码登录", "NetEase QR login"), detail: app.model.neteaseNickname ?? L.t("尚未登录", "Not signed in")) {
                        Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink3)
                    }
                }
                .buttonStyle(RowButtonStyle())
            }
            section(L.t("组件", "Components")) {
                HStack(spacing: 6) {
                    chip(L.t("下载服务", "Downloader"), ok: app.model.wrapperReady)
                    chip("FFmpeg", ok: ffmpegOK)
                    chip(podkitOK ? "podkit 0.6" : "podkit", ok: podkitOK)
                    Spacer(minLength: 0)
                }
                .padding(10)
            }
            section(L.t("界面", "Appearance")) {
                row(icon: "globe", title: L.t("语言", "Language")) {
                    Segmented(selection: $l10n.language,
                              options: [(AppLanguage.system, L.t("自动", "Auto")), (.zh, "中文"), (.en, "EN")])
                }
                divider
                row(icon: "circle.lefthalf.filled", title: L.t("外观", "Theme")) {
                    Segmented(selection: $l10n.appearance,
                              options: [(AppAppearance.system, L.t("自动", "Auto")), (.dark, L.t("深色", "Dark")), (.light, L.t("浅色", "Light"))])
                }
            }
            HStack {
                Button { app.settingsOpen = false; app.logsOpen = true } label: {
                    Label(L.t("运行日志", "Activity Log"), systemImage: "text.alignleft")
                }
                .buttonStyle(QuietButtonStyle())
                Spacer()
                Text(version).font(.system(size: 11)).foregroundStyle(palette.ink3).monospacedDigit()
            }
            .padding(.horizontal, 4)
            }
            .font(.system(size: 13))
            .padding(18)
        }
        .frame(width: 430)
        .background(palette.base)
        .presentationBackground(palette.base)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 12) {
            Group {
                if let icon = NSImage(named: "MusicBridgeIcon") ?? Bundle.main.image(forResource: "MusicBridgeIcon") {
                    Image(nsImage: icon).resizable()
                } else {
                    RoundedRectangle(cornerRadius: 9).fill(palette.field)
                }
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Music Bridge").font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.ink)
                Text(L.t("Apple Music → iPod classic", "Apple Music → iPod classic")).font(.system(size: 12)).foregroundStyle(palette.ink2)
            }
            Spacer()
        }
    }

    private var accountRow: some View {
        let signedIn = app.model.appleLoginState == .signedIn
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(signedIn ? palette.ink : palette.field)
                Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(signedIn ? palette.buttonInk : palette.ink2)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(signedIn ? L.t("已登录", "Signed in") : L.t("未登录", "Not signed in"))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                Text(accountDetail).font(.system(size: 11.5)).foregroundStyle(palette.ink2).lineLimit(1)
            }
            Spacer()
            Button(signedIn ? L.t("重新登录", "Re-sign in") : L.t("登录", "Sign in")) {
                app.settingsOpen = false; app.model.openAppleLogin()
            }
            .buttonStyle(PillButtonStyle(prominent: !signedIn))
            .disabled(app.model.componentsMissing)
        }
        .padding(.horizontal, 12).frame(height: 54)
    }

    private var accountDetail: String {
        switch app.model.appleLoginState {
        case .signedIn:
            let regions = app.model.appleRegions.map { $0.uppercased() }.joined(separator: ", ")
            return regions.isEmpty ? L.t("可以下载", "Ready to download") : L.t("地区 ", "Region ") + regions
        case .signedOut: return L.t("登录后才能下载", "Sign in to download")
        case .unknown: return app.model.appleServiceSeenReady ? L.t("下载服务空闲", "Download service idle") : L.t("登录后才能下载", "Sign in to download")
        }
    }

    private var libraryDetail: String {
        let albums = app.library.albums
        return [L.albums(albums.count), L.gb(albums.reduce(Int64(0)) { $0 + $1.bytes })].joined(separator: " · ")
    }

    private var version: String {
        "v" + ((Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "–")
    }

    private var ffmpegOK: Bool { (try? NativeAudioTools.tool("ffprobe")) != nil }
    private var podkitOK: Bool { NativeIPodImporter(root: app.model.root).engineURL() != nil }

    private var divider: some View { Rectangle().fill(palette.line).frame(height: 0.5).padding(.leading, 44) }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink3).padding(.leading, 4)
            VStack(spacing: 0, content: content)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.field))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line, lineWidth: 0.5))
        }
    }

    private func row<Trailing: View>(icon: String, title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink2).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).foregroundStyle(palette.ink)
                if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(palette.ink2) }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 12).frame(minHeight: detail == nil ? 44 : 52)
        .contentShape(Rectangle())
    }

    private func chip(_ title: String, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? Color(red: 0.3, green: 0.78, blue: 0.45) : palette.amber).frame(width: 6, height: 6)
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1)
        }
        .padding(.horizontal, 10).frame(height: 28)
        .fixedSize()
        .background(Capsule().fill(palette.track.opacity(0.6)))
        .help(ok ? L.t("正常", "Ready") : L.t("未就绪", "Not ready"))
    }
}

/// Compact capsule segmented control sharing the filter's sliding highlight.
struct Segmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    @Environment(\.palette) private var palette
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let selected = option.0 == selection
                Button { withAnimation(Motion.snappy) { selection = option.0 } } label: {
                    Text(option.1).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(selected ? palette.buttonInk : palette.ink2)
                        .padding(.horizontal, 9).frame(height: 22)
                        .background { if selected { Capsule().fill(palette.button).matchedGeometryEffect(id: "seg", in: ns) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(palette.track.opacity(0.7)))
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(prominent ? palette.buttonInk : palette.ink)
            .padding(.horizontal, 12).frame(height: 26)
            .background(Capsule().fill(prominent ? palette.button : palette.track))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

struct RowButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.ink.opacity(configuration.isPressed ? 0.08 : hover ? 0.04 : 0)))
            .onHover { hover = $0 }
    }
}
