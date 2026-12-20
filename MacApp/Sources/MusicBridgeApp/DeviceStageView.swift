import SwiftUI

/// Right column: the iPod itself, with the sync state on its screen.
struct DeviceStage: View {
    @ObservedObject var app: AppState
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = CGSize.zero
    @State private var glare = UnitPoint(x: 0.3, y: 0.2)

    private var device: IPodDevice? { app.model.device }
    private var phase: SyncCoordinator.Phase { app.sync.phase }
    private var scanned: Bool { app.model.deviceScanned }
    private var settling: Bool { app.settling }

    var body: some View {
        GeometryReader { geo in
            // The device shrinks on short windows so the actions never clip.
            stack(ipodWidth: max(170, min(224, (geo.size.height - 400) * DeviceArt.aspect)))
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func stack(ipodWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ipod(width: ipodWidth)
            Ellipse().fill(RadialGradient(colors: [.black.opacity(palette.dark ? 0.5 : 0.25), .clear], center: .center, startRadius: 0, endRadius: 90))
                .frame(width: 180, height: 18).blur(radius: 4).padding(.top, -6)
                .opacity(device == nil ? 0.3 : 1)
            head.padding(.top, 18)
            if let notice {
                noticeView(notice).padding(.top, 12).transition(.opacity)
            }
            info.padding(.top, 16).frame(width: 240)
            Spacer(minLength: 12)
            actions.frame(height: 92, alignment: .bottom)
        }
        .padding(.top, 70).padding(.bottom, 30)
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: phase)
        .animation(Motion.pick(Motion.spring, reduced: reduceMotion), value: device?.selectionKey)
        .animation(Motion.pick(Motion.fade, reduced: reduceMotion), value: notice)
    }

    // MARK: Head

    /// Name, one status line and a single "more" menu. Import mode, target
    /// folder and compatibility live in Settings → iPod.
    private var head: some View {
        VStack(spacing: 7) {
            Text(title)
                .font(.system(size: 17, weight: .semibold)).tracking(-0.2).foregroundStyle(palette.ink)
                .lineLimit(1)
            HStack(spacing: 8) {
                if let device {
                    statusBadge(device)
                    if !deviceSubtitle.isEmpty {
                        Text(deviceSubtitle).font(.system(size: 12)).foregroundStyle(palette.ink2)
                    }
                    deviceMenu
                } else {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(palette.ink2)
                }
            }
            .frame(height: 22)
        }
        .contentTransition(.opacity)
        .opacity(device == nil && app.model.availableDevices.isEmpty ? 0.6 : 1)
    }

    private var title: String {
        if device != nil { return deviceName }
        if !app.model.availableDevices.isEmpty { return L.t("选择要同步的 iPod", "Choose an iPod") }
        return scanned ? L.t("未连接 iPod", "No iPod connected") : L.t("正在查找 iPod", "Looking for your iPod")
    }

    private var subtitle: String {
        let count = app.model.availableDevices.count
        if count > 0 { return L.t("发现 \(count) 台设备", count == 1 ? "1 device found" : "\(count) devices found") }
        return scanned ? L.t("插上 iPod classic 就能同步", "Plug in an iPod classic to sync") : " "
    }

    private var deviceName: String {
        guard let profile = device?.identity.profile else { return "iPod" }
        switch profile.id {
        case "classic_1": return L.t("iPod classic · 2007", "iPod classic (2007)")
        case "classic_2": return L.t("iPod classic · 2008", "iPod classic (2008)")
        case "classic_3": return L.t("iPod classic · 2009", "iPod classic (2009)")
        case "video_1": return L.t("iPod Video · 第 5 代", "iPod Video (5th gen)")
        case "video_2": return L.t("iPod Video · 第 5.5 代", "iPod Video (5.5th gen)")
        default: return "iPod"
        }
    }

    private var deviceSubtitle: String {
        var parts: [String] = []
        if let total = device?.totalBytes {
            let gb = Double(total) / 1_000_000_000
            let marketed = [30, 60, 80, 120, 160].min { abs(Double($0) - gb) < abs(Double($1) - gb) } ?? Int(gb)
            parts.append("\(marketed) GB")
        }
        let black: Set<String> = ["B147", "B150", "B565", "C297"], silver: Set<String> = ["B029", "B145", "B562", "C293"]
        if let code = device?.identity.modelCode {
            if black.contains(code) { parts.append(L.t("黑色", "Black")) }
            if silver.contains(code) { parts.append(L.t("银色", "Silver")) }
        }
        return parts.joined(separator: " · ")
    }

    /// Connection and write access in two words, with a coloured dot.
    private func statusBadge(_ device: IPodDevice) -> some View {
        let (text, colour): (String, Color) = {
            if app.model.deviceIOFailure { return (L.t("读写出错", "I/O error"), palette.amber) }
            switch device.writeState {
            case .writable: return (L.t("已连接", "Connected"), Color(red: 0.3, green: 0.78, blue: 0.45))
            case .readOnly: return (L.t("只读", "Read-only"), palette.amber)
            case .unknown: return (L.t("待确认", "Checking access"), palette.ink3)
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(colour).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.ink)
        }
        .padding(.horizontal, 8).frame(height: 20)
        .background(Capsule().fill(palette.field))
        .accessibilityElement(children: .combine)
    }

    /// Low-frequency device actions behind one quiet button: switch device,
    /// look again, and the iPod section of Settings.
    private var deviceMenu: some View {
        Menu {
            if app.model.availableDevices.count > 1 {
                devicePicker
                Divider()
            }
            Button { app.model.requestDeviceRefresh() } label: {
                Label(L.t("重新检测设备", "Check for devices again"), systemImage: "arrow.clockwise")
            }
            .disabled(app.model.checkingDevice || app.model.busy || app.model.importing)
            Button { app.settingsOpen = true } label: {
                Label(L.t("iPod 同步设置…", "iPod sync settings…"), systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink2)
                .frame(width: 24, height: 20)
                .background(Capsule().fill(palette.field))
                .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L.t("切换设备、重新检测和同步设置", "Switch device, check again and sync settings"))
        .accessibilityLabel(L.t("设备选项", "Device options"))
    }

    private var devicePicker: some View {
        Picker(L.t("设备", "Device"), selection: Binding(get: { app.model.selectedDeviceKey }, set: { app.model.selectDevice($0) })) {
            ForEach(app.model.availableDevices, id: \.selectionKey) { candidate in
                Text(deviceLabel(candidate)).tag(candidate.selectionKey)
            }
        }
        .pickerStyle(.inline)
        .disabled(app.model.busy || app.model.importing)
    }

    private func deviceLabel(_ candidate: IPodDevice) -> String {
        var parts = [candidate.name]
        if let total = candidate.totalBytes { parts.append(L.gb(total)) }
        if candidate.writeState == .readOnly { parts.append(L.t("只读", "read-only")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Notice

    private var notice: DeviceNotice? {
        // While a sync is under way or just finished, the screen and buttons speak.
        guard phase == .idle else { return nil }
        return DeviceNotice.evaluate(app.model)
    }

    private func noticeView(_ notice: DeviceNotice) -> some View {
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: notice.tone == .warning ? "exclamationmark.circle.fill" : "info.circle")
                Text(notice.message).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(notice.tone == .warning ? palette.amber : palette.ink2)
            if let action = notice.action { noticeAction(action) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: 300)
        .help(notice.detail ?? "")
    }

    @ViewBuilder private func noticeAction(_ action: DeviceNotice.Action) -> some View {
        switch action {
        case .refresh:
            Button(L.t("重新检测", "Check again")) { app.model.requestDeviceRefresh() }
                .buttonStyle(PillButtonStyle())
                .disabled(app.model.checkingDevice || app.model.busy || app.model.importing)
        case .settings:
            Button(L.t("查看", "Details")) { app.settingsOpen = true }
                .buttonStyle(PillButtonStyle())
        case .chooseDevice:
            Menu {
                devicePicker
                Divider()
                Button(L.t("重新检测设备", "Check for devices again")) { app.model.requestDeviceRefresh() }
                    .disabled(app.model.checkingDevice || app.model.busy || app.model.importing)
            } label: {
                Text(L.t("选择", "Choose")).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.buttonInk)
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Capsule().fill(palette.button))
                    .contentShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    // MARK: The device

    private func ipod(width: CGFloat) -> some View {
        let height = width / DeviceArt.aspect
        return ZStack(alignment: .topLeading) {
            if let art = DeviceArt.silverClassic {
                Image(nsImage: art).resizable().interpolation(.high).frame(width: width, height: height)
            } else {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(colors: [Color(white: 0.82), Color(white: 0.62)], startPoint: .top, endPoint: .bottom))
                    .frame(width: width, height: height)
            }
            screen
                .frame(width: width * DeviceArt.screen.width, height: height * DeviceArt.screen.height)
                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                .offset(x: width * DeviceArt.screen.minX, y: height * DeviceArt.screen.minY)
                .opacity(device == nil ? 0 : 1)
            // A faint sheen that drifts with the pointer: a hint of glass, not a spotlight.
            RadialGradient(colors: [.white.opacity(0.14), .white.opacity(0.04), .clear], center: glare, startRadius: 0, endRadius: width * 0.6)
                .blendMode(.softLight)
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .saturation(device == nil ? 0 : 1)
        .opacity(device == nil ? 0.28 : 1)
        .shadow(color: .black.opacity(0.45), radius: 24, y: 26)
        .shadow(color: .black.opacity(0.25), radius: 4, y: 3)
        .rotation3DEffect(.degrees(tilt.width), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .rotation3DEffect(.degrees(tilt.height), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .onContinuousHover { hover in
            guard !reduceMotion else { return }
            switch hover {
            case .active(let point):
                let x = point.x / width - 0.5, y = point.y / height - 0.5
                withAnimation(.interactiveSpring(response: 0.5, dampingFraction: 0.8)) {
                    tilt = CGSize(width: x * 8, height: -y * 6)
                    // The sheen lags the pointer so it slides rather than tracks.
                    glare = UnitPoint(x: x * 0.6 + 0.4, y: y * 0.6 + 0.35)
                }
            case .ended:
                withAnimation(Motion.spring) { tilt = .zero; glare = UnitPoint(x: 0.3, y: 0.2) }
            }
        }
    }

    // MARK: Screen

    private var screen: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.15, green: 0.155, blue: 0.17), Color(red: 0.067, green: 0.07, blue: 0.08), Color(white: 0.045)],
                           center: UnitPoint(x: 0.3, y: 0), startRadius: 0, endRadius: 200)
            Group {
                switch phase {
                case .writing: writingScreen.transition(.opacity)
                case .done: doneScreen.transition(.opacity)
                case .preparing: preparingScreen.transition(.opacity)
                default: idleScreen.transition(.opacity)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
            // Glass reflection on the LCD.
            LinearGradient(stops: [.init(color: .white.opacity(0.13), location: 0), .init(color: .white.opacity(0.04), location: 0.38),
                                   .init(color: .clear, location: 0.385)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .allowsHitTesting(false)
        }
        .foregroundStyle(Color(white: 0.95))
        .environment(\.colorScheme, .dark)
    }

    private func screenTop(_ left: String, _ right: String? = nil) -> some View {
        HStack {
            Text(left).font(.system(size: 8, weight: .semibold)).tracking(0.3)
            Spacer()
            if let right { Text(right).font(.system(size: 8, weight: .semibold)).contentTransition(.numericText()) }
            else {
                RoundedRectangle(cornerRadius: 1.5).strokeBorder(.white.opacity(0.55), lineWidth: 1).frame(width: 14, height: 7)
                    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(Color(red: 0.5, green: 0.88, blue: 0.54)).frame(width: 9, height: 3).padding(.leading, 2) }
            }
        }
        .foregroundStyle(.white.opacity(0.55))
    }

    private var trackCount: Int? { app.library.deviceTrackCount }
    private var usedFraction: Double {
        guard let total = device?.totalBytes, let free = device?.availableBytes, total > 0 else { return 0 }
        return Double(total - free) / Double(total)
    }
    private var pendingFraction: Double {
        guard let total = device?.totalBytes, total > 0 else { return 0 }
        return Double(app.pending.bytes) / Double(total)
    }

    private var idleScreen: some View {
        VStack(alignment: .leading, spacing: 0) {
            screenTop("PASSAGE")
            Spacer(minLength: 0)
            Text(trackCount.map(String.init) ?? "—")
                .font(.system(size: 38, weight: .semibold)).tracking(-1.5)
                .contentTransition(.numericText())
            Text(L.t("首歌", "songs") + (device?.totalBytes != nil ? " · " + L.t("已用 ", "") + usedText + L.t("", " used") : ""))
                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.6))
            CapacityBar(used: usedFraction, pending: pendingFraction, height: 3).padding(.top, 9)
            HStack {
                Text(settling ? L.t("核对中…", "Checking…") : app.pending.songs > 0 ? L.t("+\(app.pending.songs) 待同步", "+\(app.pending.songs) to sync") : L.t("已是最新", "Up to date"))
                Spacer()
                Text(freeText + L.t(" 可用", " free"))
            }
            .font(.system(size: 8)).foregroundStyle(.white.opacity(0.5)).padding(.top, 5)
        }
    }

    private var preparingScreen: some View {
        VStack(alignment: .leading, spacing: 8) {
            screenTop(L.t("正在核对", "CHECKING"))
            Spacer(minLength: 0)
            ProgressView().controlSize(.small).tint(.white)
            Text(L.t("正在对照 iPod 曲库生成同步计划", "Comparing with the iPod library"))
                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.7))
        }
    }

    private var writingScreen: some View {
        let percent = app.model.percent
        let covers = app.library.albums.filter { !$0.fullyOnDevice }.compactMap(\.cover).prefix(3)
        return VStack(alignment: .leading, spacing: 0) {
            screenTop(L.t("正在同步", "SYNCING"), percent > 0 ? "\(Int(percent))%" : nil)
            Spacer(minLength: 0)
            HStack(spacing: 9) {
                ZStack {
                    ForEach(Array(covers.enumerated()), id: \.offset) { index, url in
                        CoverImage(url: url, size: 120).frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                            .offset(x: CGFloat(index) * 5, y: CGFloat(-index) * 3)
                            .zIndex(Double(-index))
                    }
                }
                .frame(width: 58, height: 54, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("写入中", "Writing")).font(.system(size: 11, weight: .semibold))
                    Text(L.t("已自动备份曲库", "Library backed up")).font(.system(size: 9)).foregroundStyle(.white.opacity(0.6))
                }
            }
            ProgressBarLine(fraction: percent / 100).padding(.top, 9)
            HStack { Text(L.t("请勿断开", "Don't disconnect")); Spacer() }
                .font(.system(size: 8)).foregroundStyle(.white.opacity(0.5)).padding(.top, 5)
        }
    }

    private var doneScreen: some View {
        VStack(alignment: .leading, spacing: 0) {
            screenTop("PASSAGE")
            Spacer(minLength: 0)
            Circle().fill(.white).frame(width: 26, height: 26)
                .overlay(Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.black))
                .transition(.scale.combined(with: .opacity))
            Text(L.t("已同步 \(app.sync.addedCount) 首", "Synced \(app.sync.addedCount)"))
                .font(.system(size: 20, weight: .semibold)).padding(.top, 8)
                .contentTransition(.numericText())
            if let before = app.sync.tracksBefore, let after = trackCount {
                Text(L.t("曲目核对 · \(before) → \(after)", "Verified · \(before) → \(after)"))
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            Text(L.t("先推出，再拔线", "Eject before unplugging")).font(.system(size: 8)).foregroundStyle(.white.opacity(0.5))
        }
    }

    private var usedText: String {
        guard let total = device?.totalBytes, let free = device?.availableBytes else { return "" }
        return L.gb(total - free)
    }
    private var freeText: String { device?.availableBytes.map(L.gb) ?? "" }

    // MARK: Info & actions

    @ViewBuilder private var info: some View {
        VStack(spacing: 0) {
            if device == nil {
                if app.pending.songs > 0, scanned, !app.library.probing {
                    (Text(L.songs(app.pending.songs)).fontWeight(.semibold).foregroundColor(palette.ink)
                     + Text(L.t(" 待同步 · ", " waiting · ") + L.gb(app.pending.bytes)))
                }
            } else if phase == .writing {
                ProgressBarLine(fraction: app.model.percent / 100, tint: palette.ink, track: palette.track).frame(height: 4).padding(.bottom, 10)
                Text(L.t("正在写入，请保持连接", "Writing — keep it connected")).fontWeight(.semibold).foregroundStyle(palette.ink)
            } else if phase == .done {
                CapacityBar(used: usedFraction, pending: 0).padding(.bottom, 10)
                Text(L.t("已同步 \(app.sync.addedCount) 首", "Synced \(L.songs(app.sync.addedCount))")).fontWeight(.semibold).foregroundStyle(palette.ink)
                Text(L.t("写入前的曲库备份已保存", "A backup was saved before writing"))
            } else if settling {
                CapacityBar(used: usedFraction, pending: 0).padding(.bottom, 10)
                Text(L.t("正在核对曲库…", "Checking your library…"))
            } else {
                CapacityBar(used: usedFraction, pending: pendingFraction).padding(.bottom, 10)
                if app.pending.songs > 0 {
                    (Text("+" + L.songs(app.pending.songs)).fontWeight(.semibold).foregroundColor(palette.ink)
                     + Text(" · " + L.gb(app.pending.bytes) + L.t(" 待同步", " to sync")))
                } else {
                    Text(L.t("没有可直接同步的歌", "Nothing new to sync"))
                }
                if let free = device?.availableBytes {
                    Text(L.t("同步后剩余 ", "") + L.gb(max(0, free - app.pending.bytes)) + L.t("", " free after sync"))
                }
            }
            if device != nil, !settling, phase != .writing, app.pending.decisionSongs > 0 {
                Text(decisionText).foregroundStyle(palette.amber).padding(.top, 1)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(palette.ink2)
        .multilineTextAlignment(.center)
        .lineSpacing(3)
        .contentTransition(.numericText())
        .frame(minHeight: 84, alignment: .top)
    }

    private var decisionText: String {
        let n = app.pending.decisionSongs, albums = app.pending.decisionAlbums
        let name = albums.count == 1 ? L.t("《\(albums[0])》", "“\(albums[0])”") : L.t("\(albums.count) 张专辑", "\(albums.count) albums")
        return L.t("\(name)\(n) 首需要你决定", "\(name): \(L.songs(n)) need a decision")
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 8) {
            if device != nil {
                switch phase {
                case .writing:
                    Button {} label: { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L.t("正在写入", "Writing")) } }
                        .buttonStyle(PrimaryButtonStyle()).disabled(true).frame(minWidth: 200)
                case .preparing, .idle where settling:
                    Button {} label: { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L.t("正在核对", "Checking")) } }
                        .buttonStyle(PrimaryButtonStyle()).disabled(true).frame(minWidth: 200)
                case .done:
                    Button { app.model.ejectDevice(); app.sync.dismissDone() } label: {
                        Label(L.t("推出 iPod", "Eject iPod"), systemImage: "eject.fill").frame(minWidth: 160)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button(L.t("完成", "Done")) { app.sync.dismissDone() }.buttonStyle(QuietButtonStyle())
                default:
                    let total = app.pending.songs
                    Button { app.sync.start(currentTrackCount: app.library.deviceTrackCount) } label: {
                        Text(total > 0 ? L.t("同步 \(total) 首", "Sync \(L.songs(total))")
                             : app.pending.decisionSongs > 0 ? L.t("同步…", "Sync…") : L.t("已全部同步", "All synced"))
                            .contentTransition(.numericText())
                            .frame(minWidth: 160)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled((total == 0 && app.pending.decisionSongs == 0) || app.model.busy || app.model.importing || device?.canImport != true
                              || DeviceNotice.evaluate(app.model)?.blocksSync == true)
                    Button { app.model.ejectDevice() } label: { Label(L.t("推出", "Eject"), systemImage: "eject.fill") }
                        .buttonStyle(QuietButtonStyle())
                        .disabled(app.model.busy || app.model.importing)
                }
            }
        }
    }
}

/// The one short line under the device name that says why sync can't run
/// yet (or what the first sync will do), with at most one next step. The
/// engineering detail goes into `detail` (shown as a tooltip) and Settings.
struct DeviceNotice: Equatable {
    enum Tone: Equatable { case info, warning }
    enum Action: Equatable { case refresh, chooseDevice, settings }

    let message: String
    var tone: Tone = .warning
    var action: Action? = nil
    /// False only for notes that describe what sync will do, not what stops it.
    var blocksSync = true
    var detail: String? = nil

    /// Mirrors what the one-button sync (`previewLibrarySync`) checks: it
    /// always writes the native iPod library, after an initialization review
    /// when there is none yet.
    @MainActor static func evaluate(_ model: BridgeModel) -> DeviceNotice? {
        if model.checkingDevice { return DeviceNotice(message: L.t("正在检测设备…", "Checking for devices…"), tone: .info) }
        if model.loadingLocalState { return DeviceNotice(message: L.t("正在读取本地记录…", "Reading your library…"), tone: .info) }
        guard let device = model.device else {
            guard model.deviceScanned else { return nil }
            if model.availableDevices.isEmpty {
                return DeviceNotice(message: L.t("没看到你的 iPod？", "Don't see your iPod?"), tone: .info, action: .refresh,
                                    detail: L.t("连接后会自动出现；普通 U 盘和移动硬盘不会被当作 iPod。", "It appears automatically once connected; ordinary USB drives aren't treated as iPods."))
            }
            return DeviceNotice(message: L.t("先选择要同步的 iPod", "Choose which iPod to sync"), tone: .info, action: .chooseDevice)
        }
        if model.deviceIOFailure {
            return DeviceNotice(message: L.t("读写 iPod 时出错，请重新连接", "Couldn't read the iPod — reconnect it"), action: .refresh,
                                detail: L.t("设备目录读写检查失败；为避免损坏曲库，已暂停写入。", "A device I/O check failed; writing is paused to protect the library."))
        }
        switch device.writeState {
        case .readOnly:
            return DeviceNotice(message: L.t("iPod 当前只读，无法写入", "The iPod is read-only"), action: .refresh,
                                detail: L.t("请检查 iPod 是否被锁定，或系统是否以只读方式挂载。", "Check the hold switch and how macOS mounted the disk."))
        case .unknown:
            return DeviceNotice(message: L.t("还没确认能否写入 iPod", "Write access isn't confirmed yet"), action: .refresh)
        case .writable: break
        }
        if model.needsNativeInitialization {
            if device.identity.nativeFamilyUnsupported {
                return DeviceNotice(message: L.t("这台 iPod 暂不支持同步", "This iPod isn't supported yet"), action: .settings, detail: hint(model))
            }
            return DeviceNotice(message: L.t("首次同步会先备份并建立音乐库", "First sync backs up and sets up the library"), tone: .info, blocksSync: false)
        }
        guard device.resolvedMode(.native) == .native else {
            return DeviceNotice(message: L.t("这台 iPod 还不能直接同步", "This iPod can't be synced yet"), action: .settings, detail: hint(model))
        }
        if !device.identity.permitsNativeImport {
            return DeviceNotice(message: L.t("需要先确认 iPod 型号", "Confirm the iPod model first"), action: .settings,
                                detail: L.t("在设置 › iPod › 兼容详情中核对型号。", "Check the model in Settings › iPod › Compatibility."))
        }
        if NativeIPodImporter(root: model.root).engineURL() == nil {
            return DeviceNotice(message: L.t("缺少同步组件", "A sync component is missing"), action: .settings,
                                detail: L.t("需要 podkit 0.6.0，可在设置中查看组件状态。", "podkit 0.6.0 is required; see Components in Settings."))
        }
        return nil
    }

    /// The engine's import hint is written in Chinese only.
    @MainActor private static func hint(_ model: BridgeModel) -> String? { L.isEnglish ? nil : model.importHint }
}

/// Plain determinate bar; indeterminate shimmer while the engine reports no number.
struct ProgressBarLine: View {
    let fraction: Double
    var tint: Color = .white
    var track: Color = .white.opacity(0.14)
    @State private var sweep = false
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                if fraction > 0.001 {
                    Capsule().fill(tint).frame(width: max(3, geo.size.width * min(1, fraction)))
                        .animation(Motion.spring, value: fraction)
                } else {
                    Capsule().fill(tint.opacity(0.7)).frame(width: geo.size.width * 0.3)
                        .offset(x: sweep ? geo.size.width * 0.7 : 0)
                        .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { sweep = true } }
                }
            }
        }
        .frame(height: 3)
    }
}
