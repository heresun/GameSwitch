import AppKit

/// 通知屏蔽：系统没有公开接口开关勿扰，这里调用用户建好的两个快捷指令
enum Focus {
    private static let stateKey = "state.focusOn"
    private static let shortcuts = "/usr/bin/shortcuts"

    static func apply() {
        UserDefaults.standard.set(true, forKey: stateKey)
        Shell.runAsync(shortcuts, ["run", Config.focusOnShortcut])
    }

    static func restore() {
        let d = UserDefaults.standard
        guard d.bool(forKey: stateKey) else {
            return
        }
        d.removeObject(forKey: stateKey)
        Shell.runAsync(shortcuts, ["run", Config.focusOffShortcut])
    }

    /// 还没创建的快捷指令名称（会启动子进程，别在主线程调）
    static func missingShortcuts() -> [String] {
        let existing = Set(Shell.run(shortcuts, ["list"]).output.split(separator: "\n").map(String.init))
        return [Config.focusOnShortcut, Config.focusOffShortcut].filter { !existing.contains($0) }
    }

    /// 一键创建缺少的快捷指令：逐个生成、签名、打开，等用户在系统确认框里点「添加快捷指令」。
    /// 返回 nil 表示全部装好，否则返回失败原因（会阻塞，别在主线程调）
    static func installMissing() -> String? {
        for name in missingShortcuts() {
            guard install(name) else {
                return "生成或签名失败，请确认已联网并登录 iCloud，或按上面的步骤手动创建"
            }
            var waited = 0
            while missingShortcuts().contains(name) {
                if waited >= 90 {
                    return "等待超时：没有检测到「\(name)」被添加"
                }
                Thread.sleep(forTimeInterval: 2)
                waited += 2
            }
        }
        return nil
    }

    /// 快捷指令的名称取自文件名，所以未签名和已签名的文件分放两个目录、用同一个名字
    private static func install(_ name: String) -> Bool {
        let enabled = name == Config.focusOnShortcut
        var parameters: [String: Any] = [
            "Enabled": enabled,
            "FocusModes": [
                "Identifier": "com.apple.donotdisturb.mode.default",
                "DisplayString": "勿扰模式",
            ],
        ]
        if enabled {
            // 一直开着，直到手动关闭
            parameters["AssertionType"] = "Turned Off"
        }
        let workflow: [String: Any] = [
            "WFWorkflowClientVersion": "2607.0.2",
            "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowIcon": ["WFWorkflowIconStartColor": 431_817_727, "WFWorkflowIconGlyphNumber": 59511],
            "WFWorkflowTypes": [String](),
            "WFWorkflowInputContentItemClasses": [String](),
            "WFWorkflowImportQuestions": [String](),
            "WFWorkflowActions": [[
                "WFWorkflowActionIdentifier": "is.workflow.actions.dnd.set",
                "WFWorkflowActionParameters": parameters,
            ]],
        ]

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("GameSwitchShortcuts")
        let unsigned = dir.appendingPathComponent("unsigned/\(name).shortcut")
        let signed = dir.appendingPathComponent("\(name).shortcut")
        do {
            try fm.createDirectory(at: unsigned.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: workflow, format: .binary, options: 0).write(to: unsigned)
        } catch {
            NSLog("GameSwitch: 写快捷指令文件失败: %@", error.localizedDescription)
            return false
        }
        try? fm.removeItem(at: signed)
        let result = Shell.run(shortcuts, ["sign", "--mode", "anyone", "--input", unsigned.path, "--output", signed.path])
        guard result.status == 0, fm.fileExists(atPath: signed.path) else {
            return false
        }
        return NSWorkspace.shared.open(signed)
    }
}
