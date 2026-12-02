import Darwin
import Foundation

/// 自检：验证各模块"改了能还原"。不重启程序坞、不碰通知
enum SelfTest {
    static func run() -> Int32 {
        var failed = 0
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "✅" : "❌") \(name)")
            if !ok {
                failed += 1
            }
        }

        // 触发角：只在偏好设置层面验证
        let corners = HotCorners.read()
        HotCorners.apply(restartDock: false)
        let cleared = HotCorners.read()
        check("触发角已清空", ["tl", "tr", "bl", "br"].allSatisfy { cleared["wvous-\($0)-corner"] == 1 })
        HotCorners.restore(restartDock: false)
        check("触发角已还原为 \(corners)", HotCorners.read() == corners)

        // 输入法：切到英文布局再切回
        let input = InputLock.currentID()
        InputLock.apply()
        Thread.sleep(forTimeInterval: 0.3)
        check("输入法已切到英文布局（\(InputLock.currentID() ?? "?")）", InputLock.currentID()?.contains("keylayout") == true)
        InputLock.restore()
        Thread.sleep(forTimeInterval: 0.3)
        check("输入法已还原为 \(input ?? "?")", InputLock.currentID() == input)

        // 挂起：起一个带子进程的 shell，验证父子都被暂停并能恢复
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "sleep 30 & wait"]
        try? shell.run()
        Thread.sleep(forTimeInterval: 0.3)
        let root = shell.processIdentifier
        func states() -> [String] {
            Shell.run("/bin/ps", ["-axo", "pid=,ppid=,stat="]).output.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: " ")
                guard parts.count == 3, parts[0] == "\(root)" || parts[1] == "\(root)" else {
                    return nil
                }
                return String(parts[2])
            }
        }
        AppSuspender.suspend(roots: [root])
        Thread.sleep(forTimeInterval: 0.2)
        let stopped = states()
        check("父子进程均已挂起 \(stopped)", stopped.count == 2 && stopped.allSatisfy { $0.hasPrefix("T") })
        AppSuspender.restore()
        Thread.sleep(forTimeInterval: 0.2)
        let resumed = states()
        check("父子进程均已恢复 \(resumed)", resumed.count == 2 && resumed.allSatisfy { !$0.hasPrefix("T") })
        kill(root, SIGKILL)
        Shell.run("/usr/bin/pkill", ["-P", "\(root)"])

        print("缺少的勿扰快捷指令：\(Focus.missingShortcuts())")
        return failed == 0 ? 0 : 1
    }
}
