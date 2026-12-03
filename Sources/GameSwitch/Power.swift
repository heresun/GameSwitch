import Foundation

/// 高性能电源模式：进入时切到高性能，退出时按备份还原。
/// pmset 改电源模式需要 root，所以要先装一条只放行这几条命令的免密规则（见 authorize）
enum Power {
    private static let backupKey = "state.powerBackup"
    private static let pmset = "/usr/bin/pmset"
    private static let sudo = "/usr/bin/sudo"
    private static let sudoersPath = "/etc/sudoers.d/gameswitch"

    /// 解析 `pmset -g custom`：电源来源的参数（-b 电池 / -c 电源适配器）-> 各项设置
    static func parse(_ output: String) -> [String: [String: Int]] {
        var result: [String: [String: Int]] = [:]
        var flag: String?
        for line in output.split(separator: "\n") {
            if line.hasPrefix("Battery Power") {
                flag = "-b"
            } else if line.hasPrefix("AC Power") {
                flag = "-c"
            } else if !line.hasPrefix(" ") {
                flag = nil
            } else if let flag {
                let parts = line.split(separator: " ")
                if parts.count == 2, let value = Int(parts[1]) {
                    result[flag, default: [:]][String(parts[0])] = value
                }
            }
        }
        return result
    }

    /// 本机表示"高性能"的设置项和取值；不支持高性能模式的机型返回 nil
    static func highPowerSetting(in sources: [String: [String: Int]]) -> (key: String, value: Int)? {
        let keys = Set(sources.values.flatMap { $0.keys })
        if keys.contains("powermode") {
            return ("powermode", 2)
        }
        if keys.contains("highpowermode") {
            return ("highpowermode", 1)
        }
        return nil
    }

    private static func current() -> [String: [String: Int]] {
        parse(Shell.run(pmset, ["-g", "custom"]).output)
    }

    static var isSupported: Bool {
        highPowerSetting(in: current()) != nil
    }

    /// 免密规则是否已生效（会启动子进程，别在主线程调）
    static var isAuthorized: Bool {
        guard let setting = highPowerSetting(in: current()) else {
            return false
        }
        return Shell.run(sudo, ["-n", "-l", pmset, "-a", setting.key, "\(setting.value)"]).status == 0
    }

    static func apply() {
        let sources = current()
        guard let setting = highPowerSetting(in: sources) else {
            return
        }
        let d = UserDefaults.standard
        // 已有备份说明上次没还原，不能用"已是高性能"的值覆盖它
        if d.dictionary(forKey: backupKey) == nil {
            d.set(sources.compactMapValues { $0[setting.key] }, forKey: backupKey)
        }
        set("-a", setting.key, setting.value)
    }

    static func restore() {
        let d = UserDefaults.standard
        guard let backup = d.dictionary(forKey: backupKey) as? [String: Int] else {
            return
        }
        d.removeObject(forKey: backupKey)
        guard let setting = highPowerSetting(in: current()) else {
            return
        }
        // 电池和电源适配器原来的值可能不同，分别还原
        for (flag, value) in backup {
            set(flag, setting.key, value)
        }
    }

    private static func set(_ flag: String, _ key: String, _ value: Int) {
        let status = Shell.run(sudo, ["-n", pmset, flag, key, "\(value)"]).status
        if status != 0 {
            NSLog("GameSwitch: pmset %@ %@ %d 失败（退出码 %d），可能尚未授权", flag, key, value, status)
        }
    }

    /// 安装免密规则，会弹出系统的管理员密码框。返回 nil 表示成功（会阻塞，别在主线程调）
    static func authorize() -> String? {
        let user = NSUserName()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard !user.isEmpty, user.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return "用户名「\(user)」含有特殊字符，无法生成授权规则"
        }
        // 只放行切换电源模式这几条命令，别的 pmset 用法和别的命令都不在其中
        let rule = "\(user) ALL=(root) NOPASSWD: \(pmset) -[abc] powermode [0-2], \(pmset) -[abc] highpowermode [01]\n"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("gameswitch-sudoers")
        do {
            try rule.write(to: temp, atomically: true, encoding: .utf8)
        } catch {
            return "写临时文件失败：\(error.localizedDescription)"
        }
        // 先用 visudo 校验语法再安装，避免写坏 sudo 配置
        let command = "/usr/sbin/visudo -cf '\(temp.path)' && /usr/bin/install -m 0440 -o root -g wheel '\(temp.path)' \(sudoersPath)"
        return runAsAdmin(command, prompt: "GameSwitch 需要授权才能切换高性能电源模式。")
    }

    /// 删除免密规则
    static func revoke() -> String? {
        runAsAdmin("/bin/rm -f \(sudoersPath)", prompt: "GameSwitch 将撤销切换电源模式的授权。")
    }

    private static func runAsAdmin(_ command: String, prompt: String) -> String? {
        let script = "do shell script \"\(command)\" with prompt \"\(prompt)\" with administrator privileges"
        return Shell.run("/usr/bin/osascript", ["-e", script]).status == 0 ? nil : "未完成：已取消或密码不正确"
    }
}
