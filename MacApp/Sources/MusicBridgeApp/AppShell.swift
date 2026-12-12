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
                .overlay(alignment: .bottom) { FloatingDock(app: app) }
                DeviceStage(app: app).frame(width: Self.stageWidth)
            }
            .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: isEmpty)

            Toolbar(app: app, showsField: !isEmpty)

            if let request = app.removal {
                RemovalSheet(app: app, request: request)
                    .transition(.opacity)
                    .zIndex(11)
            }
            if let plan = app.musicMove {
                MusicMoveSheet(app: app, plan: plan)
                    .transition(.opacity)
                    .zIndex(12)
            }
            if app.upgradeConfirm {
                UpgradeSheet(app: app)
                    .transition(.opacity)
                    .zIndex(11)
            }
            if app.duplicateConfirm {
                DuplicateSheet(app: app)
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
            if app.quitConfirm {
                QuitIPodSheet(app: app)
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.sync.phase)
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.quitConfirm)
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
    /// Height the toolbar covers at the top of the pages; content that stays put sits below it.
    static let height: CGFloat = 54
    @ObservedObject var app: AppState
    let showsField: Bool
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Scrolled past the big title: tabs to the left of the link field, filter to the right.
    private var collapsed: Bool { showsField && app.headerCollapsed && app.openAlbum == nil && !app.upgradeOpen }

    var body: some View {
        VStack {
            HStack(spacing: 0) {
                HStack(spacing: 14) {
                    if collapsed {
                        SourceTabs(app: app).transition(.opacity.combined(with: .offset(x: -10)))
                    }
                    Spacer(minLength: 0)
                    if showsField {
                        LinkField(app: app, large: false)
                            .frame(minWidth: 240, maxWidth: 420)
                            .layoutPriority(1)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    Spacer(minLength: 0)
                    if collapsed {
                        HStack(spacing: 6) {
                            if app.source == .library { FilterControl(app: app, small: true) } else { IPodSearchField(app: app, width: 160) }
                            Button { app.scrollLibraryToTop() } label: { Image(systemName: "arrow.up").font(.system(size: 11, weight: .semibold)) }
                                .buttonStyle(QuietButtonStyle())
                                .help(L.t("回到顶部 ⌘↑", "Back to top ⌘↑"))
                        }
                        .transition(.opacity.combined(with: .offset(x: 10)))
                    }
                }
                // Clear of the window's traffic lights.
                .padding(.leading, collapsed ? 84 : 0).padding(.trailing, collapsed ? 12 : 0)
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
            .animation(Motion.pick(Motion.snappy, reduced: reduceMotion), value: collapsed)
            .animation(Motion.pick(Motion.snappy, reduced: reduceMotion), value: app.source)
            Spacer()
        }
    }
}

/// The one input of the app. Paste links whenever you like: they line up
/// behind the current download and start on their own.
struct LinkField: View {
    @ObservedObject var app: AppState
    let large: Bool
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    @State private var acknowledged = false
    @State private var queueOpen = false
    @FocusState private var focused: Bool

    private var downloading: Bool { app.model.busy }

    var body: some View {
        HStack(spacing: 9) {
            leadingIcon
            content
        }
        .padding(.horizontal, large ? 18 : 12)
        .frame(height: large ? 48 : 34)
        .glass(large ? 24 : 17)
        .overlay(alignment: .bottom) {
            // Progress runs along the bottom edge so the field stays free for the next link.
            if downloading && !large {
                ProgressBarLine(fraction: app.downloadFraction, tint: palette.ink.opacity(0.85), track: .clear)
                    .frame(height: 2).padding(.horizontal, 16).padding(.bottom, 1)
                    .transition(.opacity)
            }
        }
        .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 16, y: 8)
        .scaleEffect(focused ? 1.02 : 1)
        .animation(Motion.spring, value: focused)
        .animation(Motion.spring, value: downloading)
        .onChange(of: app.queueAck) { _, _ in acknowledge() }
    }

    @ViewBuilder private var leadingIcon: some View {
        let name = acknowledged ? "checkmark.circle.fill" : (downloading ? "arrow.down.circle" : "link")
        Image(systemName: name)
            .font(.system(size: large ? 15 : 13, weight: .medium))
            .foregroundStyle(acknowledged ? palette.ink : palette.ink3)
            .symbolEffect(.pulse, isActive: downloading && !acknowledged)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: large ? 17 : 15)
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
            if !app.downloadQueue.isEmpty { queueBadge }
            pillButton(L.t("登录", "Sign in")) { app.model.openAppleLogin() }
        } else {
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(downloading && !focused ? palette.ink2 : palette.ink3))
                .textFieldStyle(.plain)
                .font(font)
                .foregroundStyle(palette.ink)
                .focused($focused)
                .onSubmit(submit)
                // Pasting a link is enough; no need to press Return.
                .onChange(of: text) { old, new in
                    if new.count - old.count > 8, QueuedLink.links(in: new).links.isEmpty == false { submit() }
                }
                .lineLimit(1)
            if !app.downloadQueue.isEmpty || downloading { queueBadge }
            if downloading {
                Button { app.stopDownload() } label: { Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(QuietButtonStyle())
                    .help(L.t("停止当前下载（排队的链接会暂停）", "Stop this download (the queue pauses)"))
            } else if app.downloadQueue.isEmpty {
                Text("⌘V").font(.system(size: 11)).foregroundStyle(palette.ink3)
            }
        }
    }

    private var prompt: String {
        if downloading && !focused {
            let name = app.currentLink.map { " " + $0.name } ?? ""
            if let total = app.model.queue, total > 0 {
                return L.t("正在下载\(name) · \(min(app.model.completed + 1, total)) / \(total)",
                           "Downloading\(name) · \(min(app.model.completed + 1, total)) of \(total)")
            }
            return L.t("正在下载\(name)…", "Downloading\(name)…")
        }
        if downloading { return L.t("粘贴下一个链接，自动排队", "Paste the next link — it joins the queue") }
        return large ? "music.apple.com/…" : L.t("粘贴 Apple Music 链接", "Paste an Apple Music link")
    }

    /// Waiting links; opens the download list.
    private var queueBadge: some View {
        let waiting = app.downloadQueue.count
        let held = app.queueHold != nil
        return Button { queueOpen.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: held ? "pause.fill" : "list.bullet").font(.system(size: 8.5, weight: .bold))
                Text(waiting > 0 ? L.t("排队 \(waiting)", "\(waiting) queued") : L.t("列表", "List"))
                    .contentTransition(.numericText())
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(held ? palette.amber : palette.ink2)
            .padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(palette.field))
            .scaleEffect(acknowledged ? 1.12 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(app.queueHold ?? L.t("下载列表", "Download list"))
        .popover(isPresented: $queueOpen, arrowEdge: .bottom) { QueuePanel(app: app) }
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
    }

    private func submit() {
        let pasted = text
        text = ""
        app.submitLink(pasted)
    }

    private func acknowledge() {
        withAnimation(Motion.pick(Motion.snappy, reduced: reduceMotion)) { acknowledged = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            withAnimation(Motion.pick(Motion.spring, reduced: reduceMotion)) { acknowledged = false }
        }
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.buttonInk)
                .padding(.horizontal, 12).frame(height: 24).background(Capsule().fill(palette.button))
        }
        .buttonStyle(.plain)
    }
}

/// The download list: what is downloading now and what is waiting.
struct QueuePanel: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L.t("下载列表", "Downloads")).font(.system(size: 15, weight: .semibold))
                Spacer()
                if let hold = app.queueHold {
                    Text(hold).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.amber)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)

            if app.model.busy { current }

            if app.downloadQueue.isEmpty {
                Text(app.model.busy ? L.t("下载中也可以继续粘贴链接，会按顺序自动下载。", "Keep pasting links while this downloads; they start in order.")
                                    : L.t("没有排队的链接。", "Nothing queued."))
                    .font(.system(size: 12)).foregroundStyle(palette.ink3)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(app.downloadQueue.enumerated()), id: \.element.id) { index, link in
                            QueueRow(app: app, link: link, position: index + 1)
                        }
                    }
                }
                .frame(maxHeight: 300)
                .fixedSize(horizontal: false, vertical: true)
            }

            if !app.downloadQueue.isEmpty {
                Divider().opacity(0.5)
                HStack {
                    Button(L.t("清空列表", "Clear list")) { app.clearQueue() }.buttonStyle(QuietButtonStyle())
                    Spacer()
                    if app.queuePaused && !app.model.busy {
                        Button(L.t("继续下载", "Resume")) { app.resumeQueue() }.buttonStyle(PrimaryButtonStyle())
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
            }
        }
        .frame(width: 340)
        .animation(Motion.spring, value: app.downloadQueue)
    }

    private var current: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill").font(.system(size: 15)).foregroundStyle(palette.ink)
                .symbolEffect(.pulse)
            VStack(alignment: .leading, spacing: 5) {
                Text(app.currentLink?.name ?? L.t("正在下载", "Downloading")).font(.system(size: 13, weight: .medium)).lineLimit(1)
                ProgressBarLine(fraction: app.downloadFraction, tint: palette.ink, track: palette.track).frame(height: 3)
            }
            Button { app.stopDownload() } label: { Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(QuietButtonStyle()).help(L.t("停止", "Stop"))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(palette.field)
    }
}

private struct QueueRow: View {
    @ObservedObject var app: AppState
    let link: QueuedLink
    let position: Int
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Text("\(position)").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(palette.ink3).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(link.name).font(.system(size: 13)).lineLimit(1).foregroundStyle(palette.ink)
                Text(link.kindLabel).font(.system(size: 11)).foregroundStyle(palette.ink3)
            }
            Spacer(minLength: 6)
            if hovering {
                if position > 1 {
                    Button { app.moveQueuedToFront(link) } label: { Image(systemName: "arrow.up.to.line").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(QuietButtonStyle()).help(L.t("下一个下载", "Download next"))
                }
                Button { app.removeQueued(link) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(QuietButtonStyle()).help(L.t("移出列表", "Remove"))
            }
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(hovering ? palette.field : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(link.url)
        .transition(.opacity.combined(with: .move(edge: .top)))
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

// MARK: Floating dock

/// Notices and the iPod selection bar, stacked at the bottom of the library column.
struct FloatingDock: View {
    @ObservedObject var app: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsSelection: Bool { app.source == .ipod && app.openAlbum == nil && !app.ipodSelection.isEmpty }

    var body: some View {
        VStack(spacing: FloatingPill.spacing) {
            if let toast = app.toast {
                ToastPill(app: app, toast: toast).id(toast.id).transition(FloatingPill.transition)
            }
            if showsSelection {
                SelectionBar(app: app).transition(FloatingPill.transition)
            }
        }
        .padding(.horizontal, 40)
        .padding(.bottom, FloatingPill.bottomInset)
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: app.toast)
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: showsSelection)
    }
}

struct ToastPill: View {
    @ObservedObject var app: AppState
    let toast: AppState.Toast
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                if !toast.detail.isEmpty {
                    Text(toast.detail).font(.system(size: 12)).foregroundStyle(palette.ink2).lineLimit(2)
                }
            }
            .padding(.vertical, 9)
            .help(toast.detail)
            Spacer(minLength: 10)
            Button { app.dismissToast() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(QuietButtonStyle())
                .help(L.t("关闭", "Dismiss"))
        }
        .floatingPill()
        // Reading a notice keeps it open.
        .onHover { app.holdToast($0) }
    }

    @ViewBuilder private var icon: some View {
        switch toast.kind {
        case .success:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.ink)
        case .info:
            Image(systemName: "info.circle").font(.system(size: 17)).foregroundStyle(palette.ink2)
        case .warning:
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.amber)
                .shadow(color: palette.amber.opacity(0.6), radius: 4)
        }
    }
}

// MARK: Quit reminder

/// Reminds the user to safely eject any still-connected iPod before closing the app.
struct QuitIPodSheet: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette

    private var devices: [IPodDevice] { app.connectedIPods() }
    private var busy: Bool { app.ejectingForQuit }

    var body: some View {
        let names = devices.map(\.name).joined(separator: L.t("、", ", "))
        ModalCard(onDismiss: { if !busy { app.cancelQuit() } }) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "eject.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(palette.field))
                Text(devices.count > 1
                     ? L.t("还有 \(devices.count) 台 iPod 没有推出", "\(devices.count) iPods are still connected")
                     : L.t("iPod 还没有推出", "The iPod is still connected"))
                    .font(.system(size: 18, weight: .semibold)).tracking(-0.3).foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                if !names.isEmpty {
                    Text(names)
                        .font(.system(size: 12)).foregroundStyle(palette.ink2)
                        .lineLimit(2)
                        .padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 10) {
                    SheetNote("cable.connector", L.t("关闭软件前建议先安全推出 iPod，再拔掉数据线，避免曲库数据受损。",
                                                     "Eject the iPod before closing and unplugging so its library stays intact."))
                    if let error = app.quitEjectError {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12)).foregroundStyle(palette.amber).frame(width: 18)
                            Text(L.t("未能安全推出：\(error)", "Couldn't eject: \(error)"))
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 20)
                HStack(spacing: 10) {
                    Button(L.t("直接退出", "Quit Anyway")) { app.quitWithoutEjecting() }
                        .buttonStyle(QuietButtonStyle())
                        .disabled(busy)
                    Spacer()
                    Button(L.t("取消", "Cancel")) { app.cancelQuit() }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                        .disabled(busy)
                    Button { app.ejectAndQuit() } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(busy ? L.t("正在推出", "Ejecting") : L.t("推出并退出", "Eject & Quit"))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 34))
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
                }
                .padding(.top, 26)
            }
            .padding(30)
            .frame(width: 420)
        }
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
