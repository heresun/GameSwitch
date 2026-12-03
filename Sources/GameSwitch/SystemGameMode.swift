import Foundation

/// 强制开启 macOS 自带的游戏模式：进入时把策略设为"始终开启"，退出时按备份还原。
/// 用的是随完整 Xcode 分发的 gamepolicyctl，没装 Xcode 的机器不支持
enum SystemGameMode {
    private static let backupKey = "state.gamePolicyBackup"

    /// gamepolicyctl 的路径，找不到为 nil（会启动子进程，别在主线程调）
    private static let tool: String? = {
        let result = Shell.run("/usr/bin/xcrun", ["-f", "gamepolicyctl"])
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.status == 0 && FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }()

    static var isSupported: Bool {
        tool != nil
    }

    /// 当前策略：auto（系统自行判断）/ on（始终开启）/ off（始终关闭）
    static func policy() -> String? {
        guard let tool else {
            return nil
        }
        return parse(Shell.run(tool, ["game-mode", "status"]).output)
    }

    static func parse(_ status: String) -> String {
        if status.contains("always on") {
            return "on"
        }
        if status.contains("always off") {
            return "off"
        }
        return "auto"
    }

    static func apply() {
        guard let current = policy() else {
            return
        }
        let d = UserDefaults.standard
        // 已有备份说明上次没还原，不能用"已是始终开启"的值覆盖它
        if d.string(forKey: backupKey) == nil {
            d.set(current, forKey: backupKey)
        }
        set("on")
    }

    static func restore() {
        let d = UserDefaults.standard
        guard let backup = d.string(forKey: backupKey) else {
            return
        }
        d.removeObject(forKey: backupKey)
        set(backup)
    }

    private static func set(_ policy: String) {
        guard let tool else {
            return
        }
        let status = Shell.run(tool, ["game-mode", "set", policy]).status
        if status != 0 {
            NSLog("GameSwitch: 设置系统游戏模式为 %@ 失败（退出码 %d）", policy, status)
        }
    }
}
