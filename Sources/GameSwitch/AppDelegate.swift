import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let settings = SettingsWindow()
    private var keywordGameRunning = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Config.registerDefaults()

        // 上次没正常退出（崩溃、强杀）：先把触发角、输入法、被挂起的进程全部还原
        GameMode.exit()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshIcon()

        HotKey.register { [weak self] in
            self?.toggleMode()
        }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)

        if GameDetector.isRunning() {
            GameMode.enter()
            refreshIcon()
        }
        // 按进程名识别的游戏没有启动、退出通知，只能定时看一眼
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.checkKeywordGames()
        }
        // 方便调试：带 --settings [标签页序号] 启动时直接打开设置页
        if let index = CommandLine.arguments.firstIndex(of: "--settings") {
            settings.show(tab: CommandLine.arguments.dropFirst(index + 1).first.flatMap { Int($0) })
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        GameMode.exit()
    }

    // MARK: - 自动进入 / 退出

    @objc private func appLaunched(_ notification: Notification) {
        if isGame(notification) {
            GameMode.enter()
            refreshIcon()
        }
    }

    @objc private func appTerminated(_ notification: Notification) {
        if isGame(notification), !GameDetector.isRunning() {
            GameMode.exit()
            refreshIcon()
        }
    }

    private func isGame(_ notification: Notification) -> Bool {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard let id = app?.bundleIdentifier else {
            return false
        }
        return Config.gameApps[id] != nil
    }

    /// 关键词匹配到的游戏进程出现时进入游戏模式，全部消失时退出
    private func checkKeywordGames() {
        guard !Config.gameProcessKeywords.isEmpty || keywordGameRunning else {
            return
        }
        DispatchQueue.global().async {
            let running = !GameDetector.keywordPids().isEmpty
            DispatchQueue.main.async {
                let wasRunning = self.keywordGameRunning
                self.keywordGameRunning = running
                if running, !wasRunning {
                    GameMode.enter()
                    self.refreshIcon()
                } else if !running, wasRunning, !GameDetector.isRunning() {
                    GameMode.exit()
                    self.refreshIcon()
                }
            }
        }
    }

    // MARK: - 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggle = ActionItem(GameMode.isActive ? "退出游戏模式" : "进入游戏模式") { [weak self] in
            self?.toggleMode()
        }
        toggle.keyEquivalent = "g"
        toggle.keyEquivalentModifierMask = [.control, .option, .command]
        menu.addItem(toggle)

        let settingsItem = ActionItem("设置…") { [weak self] in
            self?.settings.show()
        }
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(.separator())

        menu.addItem(ActionItem("退出") {
            NSApp.terminate(nil)
        })
    }

    private func toggleMode() {
        if GameMode.isActive {
            GameMode.exit()
        } else {
            GameMode.enter()
        }
        refreshIcon()
    }

    /// 每次进入或退出游戏模式后调用：菜单栏图标和设置页的状态一起刷新
    private func refreshIcon() {
        settings.refreshStatus()
        // 平时线框手柄，游戏模式中实心手柄
        let name = GameMode.isActive ? "gamecontroller.fill" : "gamecontroller"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "游戏模式")
    }
}

/// 带闭包的菜单项
final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("不支持从 nib 创建")
    }

    @objc private func fire() {
        handler()
    }
}
