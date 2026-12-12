import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var model: BridgeModel!
    private var app: AppState!
    private var languageWatch: AnyCancellable?
    private var allowQuitWithConnectedIPod = false
    private var pendingTerminateReply = false

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let bundleRoot = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let project: URL
        if FileManager.default.isWritableFile(atPath: bundleRoot.path) {
            project = bundleRoot
        } else {
            // Launched from a read-only place (disk image, /Applications):
            // keep the app's data in a fixed folder in the home directory
            // instead of failing every write.
            project = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("MusicBridge", isDirectory: true)
            try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        }
        model = BridgeModel(root: project)
        app = AppState(model: model)
        app.onQuitDecision = { [weak self] shouldQuit in
            self?.resolveQuitDecision(shouldQuit)
        }
        installMenus()
        languageWatch = L.shared.$language.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.installMenus() }
        }

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Music Bridge"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.acceptsMouseMovedEvents = true
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.backgroundColor = .black
        window.hasShadow = true
        window.contentMinSize = NSSize(width: 1040, height: 680)
        window.contentView = NSHostingView(rootView: AppShell(app: app))
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func installMenus() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Music Bridge")
        appMenu.addItem(withTitle: L.t("关于 Music Bridge", "About Music Bridge"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: L.t("设置…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self; appMenu.addItem(settings)
        let logs = NSMenuItem(title: L.t("运行日志…", "Activity Log…"), action: #selector(openLogs), keyEquivalent: "l")
        logs.target = self; appMenu.addItem(logs)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L.t("隐藏 Music Bridge", "Hide Music Bridge"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: L.t("退出 Music Bridge", "Quit Music Bridge"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu; main.addItem(appItem)

        let edit = NSMenuItem(); edit.submenu = NSMenu(title: L.t("编辑", "Edit"))
        for (zh, en, selector, key) in [("撤销", "Undo", "undo:", "z"), ("剪切", "Cut", "cut:", "x"), ("复制", "Copy", "copy:", "c"),
                                        ("粘贴", "Paste", "paste:", "v"), ("全选", "Select All", "selectAll:", "a")] {
            edit.submenu?.addItem(withTitle: L.t(zh, en), action: Selector(selector), keyEquivalent: key)
        }
        main.addItem(edit)

        let windowItem = NSMenuItem(); windowItem.submenu = NSMenu(title: L.t("窗口", "Window"))
        windowItem.submenu?.addItem(withTitle: L.t("关闭", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu?.addItem(withTitle: L.t("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(windowItem)

        let helpItem = NSMenuItem(); helpItem.submenu = NSMenu(title: L.t("帮助", "Help"))
        let guide = NSMenuItem(title: L.t("Music Bridge 使用说明（GitHub）", "Music Bridge Guide (GitHub)"), action: #selector(openGuide), keyEquivalent: "")
        guide.target = self; helpItem.submenu?.addItem(guide)
        main.addItem(helpItem)
        NSApp.mainMenu = main
    }

    @objc private func openSettings() { app.settingsOpen = true }
    @objc private func openLogs() { app.logsOpen = true }
    @objc private func openGuide() {
        if let url = URL(string: "https://github.com/ZexinLiu725/music-bridge") { NSWorkspace.shared.open(url) }
    }

    private func resolveQuitDecision(_ shouldQuit: Bool) {
        if shouldQuit {
            allowQuitWithConnectedIPod = true
            if pendingTerminateReply {
                pendingTerminateReply = false
                model.shutdown()
                NSApp.reply(toApplicationShouldTerminate: true)
            } else {
                NSApp.terminate(nil)
            }
        } else if pendingTerminateReply {
            pendingTerminateReply = false
            NSApp.reply(toApplicationShouldTerminate: false)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        switch app.evaluateQuit(allowConnectedIPod: allowQuitWithConnectedIPod) {
        case .blockMovingLibrary:
            app.show(.warning, title: L.t("正在移动音乐库", "Moving the music library"), detail: L.t("请等移动结束后再关闭窗口。", "Wait for the move to finish before closing."))
            NSSound.beep()
            return false
        case .blockWritingIPod:
            app.show(.warning, title: L.t("正在写入 iPod", "Writing to the iPod"), detail: L.t("请等同步结束后再关闭窗口。", "Wait for the sync to finish before closing."))
            NSSound.beep()
            return false
        case .warnConnectedIPod:
            app.presentQuitConfirm()
            return false
        case .allow:
            return true
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch app.evaluateQuit(allowConnectedIPod: allowQuitWithConnectedIPod) {
        case .blockMovingLibrary:
            app.show(.warning, title: L.t("正在移动音乐库", "Moving the music library"), detail: L.t("请等移动结束后再退出。", "Wait for the move to finish before quitting."))
            NSSound.beep()
            return .terminateCancel
        case .blockWritingIPod:
            app.show(.warning, title: L.t("正在写入 iPod", "Writing to the iPod"), detail: L.t("请等同步结束后再退出。", "Wait for the sync to finish before quitting."))
            NSSound.beep()
            return .terminateCancel
        case .warnConnectedIPod:
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            pendingTerminateReply = true
            app.presentQuitConfirm()
            return .terminateLater
        case .allow:
            model.shutdown()
            return .terminateNow
        }
    }
}
