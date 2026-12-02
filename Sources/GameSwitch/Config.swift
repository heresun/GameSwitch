import Foundation

/// 用户配置，全部存在 UserDefaults 里
enum Config {
    private static let d = UserDefaults.standard

    static let blockCorners = "blockCorners"
    static let lockInput = "lockInput"
    static let blockNotify = "blockNotify"
    static let freeApps = "freeApps"

    /// 让路方式
    static let methodSuspend = "suspend"
    static let methodQuit = "quit"

    static func registerDefaults() {
        d.register(defaults: [
            blockCorners: true,
            lockInput: true,
            blockNotify: true,
            freeApps: true,
        ])
    }

    static func isOn(_ key: String) -> Bool {
        d.bool(forKey: key)
    }

    /// 进入游戏模式时要让路的软件：bundleID -> 让路方式
    static var suspendApps: [String: String] {
        get { d.dictionary(forKey: "suspendApps") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "suspendApps") }
    }

    /// 游戏名单，启动时自动进入游戏模式：bundleID -> 显示名
    static var gameApps: [String: String] {
        get { d.dictionary(forKey: "gameApps") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "gameApps") }
    }

    /// 用户手动添加的、不在常规应用目录里的 App 路径
    static var extraAppPaths: [String] {
        get { d.stringArray(forKey: "extraAppPaths") ?? [] }
        set { d.set(newValue, forKey: "extraAppPaths") }
    }

    /// 开 / 关勿扰的快捷指令名称
    static let focusOnShortcut = "游戏勿扰开"
    static let focusOffShortcut = "游戏勿扰关"
}
