import AppKit
import SwiftUI

/// Root of the redesigned window.
struct AppShell: View {
    @ObservedObject var app: AppState
    @ObservedObject var l10n = L.shared
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let scheme = l10n.appearance.colorScheme ?? systemScheme
        ShellContent(app: app)
            .environment(\.palette, Palette(scheme: scheme))
            .preferredColorScheme(l10n.appearance.colorScheme)
            // Rebuild every string when the language changes.
            .id(l10n.language)
    }
}

private struct ShellContent: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let stageWidth: CGFloat = 372

    private var isEmpty: Bool { app.library.loaded && app.library.albums.isEmpty && !app.model.busy }

    var body: some View {
        ZStack {
            AmbientBackground(covers: app.library.albums.compactMap(\.cover), focus: app.focusCover, dimmed: isEmpty)
            HStack(spacing: 0) {
                ZStack {
                    if isEmpty {
                        EmptyLibrary(app: app).transition(.opacity.combined(with: .scale(scale: 0.98)))
                    } else {
                        LibraryColumn(app: app).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                DeviceStage(app: app).frame(width: Self.stageWidth)
            }
            .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: isEmpty)

            Toolbar(app: app, showsField: !isEmpty)

            ToastView(app: app)

            if let request = app.removal {
                RemovalSheet(app: app, request: request)
                    .transition(.opacity)
                    .zIndex(11)
            }
            if app.sync.phase == .confirm {
                SyncSheet(app: app)
                    .transition(.opacity)
                    .zIndex(10)
            }
            if app.sync.phase == .initialize, case .initialize(let request)? = app.model.nativePresentation {
                ModalCard(onDismiss: { app.sync.cancel() }) {
                    NativeInitializationView(model: app.model, request: request)
                }
                .transition(.opacity).zIndex(10)
            }
        }
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.sync.phase)
        .frame(minWidth: 1040, minHeight: 680)
        .background(palette.base)
        .ignoresSafeArea()
        .sheet(isPresented: $app.logsOpen) { LogsView(app: app) }
    }
}

// MARK: Ambient

/// The library's own colours, heavily blurred and slowly drifting.
/// Resting on an album floods the window with that cover's colour.
struct AmbientBackground: View {
    let covers: [URL]
    let focus: URL?
    let dimmed: Bool
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    private static let spots: [(x: CGFloat, y: CGFloat)] = [(0.15, 0.1), (0.55, 0.0), (0.95, 0.35), (0.2, 0.95), (0.75, 1.0)]

    var body: some View {
        GeometryReader { geo in
            // CoverBloom images are pre-blurred, so the drift only moves layers;
            // nothing is re-blurred per frame.
            let side = max(geo.size.width, geo.size.height) * 1.25
            ZStack {
                ForEach(Array(sampled.enumerated()), id: \.offset) { index, url in
                    let spot = Self.spots[index % Self.spots.count]
                    CoverBloom(url: url)
                        .frame(width: side, height: side)
                        .position(x: geo.size.width * spot.x, y: geo.size.height * spot.y)
                        .offset(x: drift ? side * 0.03 : 0, y: drift ? side * 0.02 : 0)
                        .scaleEffect(drift ? 1.08 : 1)
                        .opacity(palette.ambientOpacity * (dimmed ? 0.35 : 1))
                }
                if let focus {
                    CoverBloom(url: focus)
                        .frame(width: side * 1.25, height: side * 1.25)
                        .position(x: geo.size.width * 0.45, y: geo.size.height * 0.4)
                        .opacity(palette.ambientOpacity + 0.1)
                        .transition(.opacity)
                        .id(focus)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .overlay(palette.veil)
        .animation(.easeInOut(duration: 0.9), value: focus)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 40).repeatForever(autoreverses: true)) { drift = true }
        }
        .allowsHitTesting(false)
    }

    private var sampled: [URL] {
        guard covers.count > 5 else { return covers }
        let step = covers.count / 5
        return (0..<5).map { covers[$0 * step] }
    }
}

// MARK: Toolbar

struct Toolbar: View {
    @ObservedObject var app: AppState
    let showsField: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        VStack {
            HStack(spacing: 0) {
                ZStack {
                    if showsField {
                        LinkField(app: app, large: false).frame(width: 420).transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .frame(maxWidth: .infinity)
                HStack(spacing: 4) {
                    Spacer()
                    Button { app.settingsOpen.toggle() } label: {
                        HStack(spacing: 7) {
                            Circle().fill(app.model.needsAppleLogin ? palette.amber : palette.ink).frame(width: 6, height: 6)
                                .shadow(color: app.model.needsAppleLogin ? palette.amber : .clear, radius: 4)
                            Text(app.model.needsAppleLogin ? L.t("未登录", "Signed out") : "Apple ID")
                        }
                    }
                    .buttonStyle(QuietButtonStyle())
                    Button { app.settingsOpen.toggle() } label: { Image(systemName: "gearshape").font(.system(size: 13)) }
                        .buttonStyle(QuietButtonStyle())
                        .popover(isPresented: $app.settingsOpen, arrowEdge: .bottom) { SettingsPanel(app: app) }
                        .help(L.t("设置", "Settings"))
                }
                .padding(.trailing, 14)
                .frame(width: ShellContent.stageWidth)
            }
            .padding(.top, 12)
            Spacer()
        }
    }
}

/// The one input of the app. Paste a link and press Return.
struct LinkField: View {
    @ObservedObject var app: AppState
    let large: Bool
    @Environment(\.palette) private var palette
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: app.model.busy ? "arrow.down.circle" : "link")
                .font(.system(size: large ? 15 : 13, weight: .medium))
                .foregroundStyle(palette.ink3)
                .symbolEffect(.pulse, isActive: app.model.busy)
            content
        }
        .padding(.horizontal, large ? 18 : 12)
        .frame(height: large ? 48 : 34)
        .glass(large ? 24 : 17)
        .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 16, y: 8)
        .scaleEffect(focused ? 1.02 : 1)
        .animation(Motion.spring, value: focused)
        .animation(Motion.spring, value: app.model.busy)
    }

    @ViewBuilder private var content: some View {
        let font = Font.system(size: large ? 15 : 13)
        if app.model.componentsMissing {
            Text(app.model.provisioning ? L.t("正在安装下载组件…", "Installing download components…") : L.t("需要先安装下载组件", "Download components are needed"))
                .font(font).foregroundStyle(palette.ink2)
            Spacer()
            if app.model.provisioning { ProgressView().controlSize(.small) }
            else { pillButton(L.t("安装", "Install")) { app.model.provisionComponents() } }
        } else if app.model.needsAppleLogin {
            Text(L.t("登录 Apple 账号后即可下载", "Sign in to Apple to download")).font(font).foregroundStyle(palette.ink3)
            Spacer()
            pillButton(L.t("登录", "Sign in")) { app.model.openAppleLogin() }
        } else if app.model.busy {
            VStack(alignment: .leading, spacing: 3) {
                Text(downloadLine).font(.system(size: large ? 14 : 12, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1)
                    .contentTransition(.numericText())
                ProgressBarLine(fraction: app.downloadFraction, tint: palette.ink, track: palette.track).frame(height: 2)
            }
            Button { app.stopDownload() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(QuietButtonStyle()).help(L.t("停止下载", "Stop download"))
        } else {
            TextField("", text: $text, prompt: Text(large ? "music.apple.com/…" : L.t("粘贴 Apple Music 链接", "Paste an Apple Music link")).foregroundColor(palette.ink3))
                .textFieldStyle(.plain)
                .font(font)
                .foregroundStyle(palette.ink)
                .focused($focused)
                .onSubmit { app.submitLink(text); text = "" }
            Text("⌘V").font(.system(size: 11)).foregroundStyle(palette.ink3)
        }
    }

    private var downloadLine: String {
        if let total = app.model.queue, total > 0 {
            return L.t("正在下载 · \(min(app.model.completed + 1, total)) / \(total)", "Downloading · \(min(app.model.completed + 1, total)) of \(total)")
        }
        return L.t("正在下载…", "Downloading…")
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.buttonInk)
                .padding(.horizontal, 12).frame(height: 24).background(Capsule().fill(palette.button))
        }
        .buttonStyle(.plain)
    }
}

// MARK: Empty state

struct EmptyLibrary: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(spacing: 0) {
            Text(L.t("从一个链接开始。", "Start with a link."))
                .font(.system(size: 46, weight: .bold)).tracking(-1.5).foregroundStyle(palette.ink)
            Text(L.t("在 Apple Music 里复制专辑、歌曲或歌单的链接，粘贴到这里。", "Copy an album, song or playlist link in Apple Music and paste it here."))
                .font(.system(size: 14)).foregroundStyle(palette.ink2).padding(.top, 12).padding(.bottom, 30)
            LinkField(app: app, large: true).frame(width: 480)
        }
        .multilineTextAlignment(.center)
        .padding(40)
    }
}

// MARK: Toast

struct ToastView: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    var body: some View {
        VStack {
            Spacer()
            HStack {
                if let toast = app.toast {
                    HStack(alignment: .top, spacing: 12) {
                        Circle().fill(palette.amber).frame(width: 7, height: 7).padding(.top, 5)
                            .shadow(color: palette.amber, radius: 4)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(toast.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                            if !toast.detail.isEmpty {
                                Text(toast.detail).font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(3)
                            }
                        }
                        Button { app.dismissToast() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                            .buttonStyle(QuietButtonStyle())
                    }
                    .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 12)
                    .frame(maxWidth: 460, alignment: .leading)
                    .glass(16)
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Spacer()
            }
            .padding(.leading, 28).padding(.bottom, 24)
        }
        .padding(.trailing, ShellContent.stageWidth)
    }
}

// MARK: Modal container

struct ModalCard<Content: View>: View {
    let onDismiss: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.palette) private var palette
    @State private var shown = false
    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.28 : 0).ignoresSafeArea()
                .onTapGesture { onDismiss() }
            content
                .glass(20)
                .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
                .scaleEffect(shown ? 1 : 0.96)
                .offset(y: shown ? 0 : 14)
                .opacity(shown ? 1 : 0)
        }
        .onAppear { withAnimation(Motion.spring) { shown = true } }
    }
}

// MARK: Logs

struct LogsView: View {
    @ObservedObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L.t("运行日志", "Activity log")).font(.title3.weight(.semibold))
                Spacer()
                Button(L.t("关闭", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(app.model.logs.enumerated().reversed()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(22)
        .frame(width: 620, height: 420)
    }
}
