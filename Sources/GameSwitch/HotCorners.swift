import Foundation

/// 触发角：进入时备份并清空，退出时按备份还原
enum HotCorners {
    private static let dock = "com.apple.dock" as CFString
    private static let backupKey = "state.cornerBackup"
    private static let corners = ["tl", "tr", "bl", "br"]
    private static var keys: [String] {
        corners.flatMap { ["wvous-\($0)-corner", "wvous-\($0)-modifier"] }
    }

    static func read() -> [String: Int] {
        CFPreferencesAppSynchronize(dock)
        var result: [String: Int] = [:]
        for key in keys {
            if let value = CFPreferencesCopyAppValue(key as CFString, dock) as? Int {
                result[key] = value
            }
        }
        return result
    }

    static func apply(restartDock: Bool = true) {
        let d = UserDefaults.standard
        // 已有备份说明上次没还原，不能用"已清空"的值覆盖它
        if d.dictionary(forKey: backupKey) == nil {
            d.set(read(), forKey: backupKey)
        }
        for corner in corners {
            // 1 = 该角不执行任何操作
            CFPreferencesSetAppValue("wvous-\(corner)-corner" as CFString, 1 as CFNumber, dock)
            CFPreferencesSetAppValue("wvous-\(corner)-modifier" as CFString, 0 as CFNumber, dock)
        }
        commit(restartDock)
    }

    static func restore(restartDock: Bool = true) {
        let d = UserDefaults.standard
        guard let backup = d.dictionary(forKey: backupKey) as? [String: Int] else {
            return
        }
        for key in keys {
            // 备份里没有的键原本就没设置，传 nil 即删除
            CFPreferencesSetAppValue(key as CFString, backup[key].map { $0 as CFNumber }, dock)
        }
        d.removeObject(forKey: backupKey)
        commit(restartDock)
    }

    private static func commit(_ restartDock: Bool) {
        CFPreferencesAppSynchronize(dock)
        if restartDock {
            Shell.run("/usr/bin/killall", ["Dock"])
        }
    }
}
