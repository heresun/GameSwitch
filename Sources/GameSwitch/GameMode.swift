import Foundation

/// 游戏模式总开关。各模块自己持久化备份，所以 exit 可以无条件调用全部 restore
enum GameMode {
    private static let activeKey = "state.active"

    static var isActive: Bool {
        UserDefaults.standard.bool(forKey: activeKey)
    }

    static func enter() {
        guard !isActive else {
            return
        }
        UserDefaults.standard.set(true, forKey: activeKey)
        if Config.isOn(Config.freeApps) {
            AppSuspender.apply()
        }
        if Config.isOn(Config.lockInput) {
            InputLock.apply()
        }
        if Config.isOn(Config.blockNotify) {
            Focus.apply()
        }
        // 放最后：会重启程序坞
        if Config.isOn(Config.blockCorners) {
            HotCorners.apply()
        }
    }

    static func exit() {
        guard isActive else {
            return
        }
        AppSuspender.restore()
        InputLock.restore()
        Focus.restore()
        HotCorners.restore()
        UserDefaults.standard.set(false, forKey: activeKey)
    }
}
