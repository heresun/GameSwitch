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

        // 按进程名识别：起一个启动参数里带标记的进程，看能不能按关键词找到
        let marker = "gameswitch-selftest-marker"
        let fake = Process()
        fake.executableURL = URL(fileURLWithPath: "/bin/sh")
        fake.arguments = ["-c", "sleep 30; : \(marker)"]
        try? fake.run()
        Thread.sleep(forTimeInterval: 0.3)
        check("按关键词找到了进程", GameDetector.keywordPids([marker.uppercased()]) == [fake.processIdentifier])
        check("不存在的关键词找不到进程", GameDetector.keywordPids(["gameswitch-no-such-process"]).isEmpty)
        Shell.run("/usr/bin/pkill", ["-P", "\(fake.processIdentifier)"])
        kill(fake.processIdentifier, SIGKILL)

        // 状态记录：采两次样，第二次才有 CPU 占用
        _ = StatsRecorder.sampleLine()
        Thread.sleep(forTimeInterval: 0.5)
        let line = StatsRecorder.sampleLine()
        check("状态采样：\(line)", line.contains("内存压力=") && line.contains("CPU="))

        // 状态记录落盘：真的开一段记录，看文件里有没有采样行
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: StatsRecorder.directory.path)) ?? [])
        StatsRecorder.start()
        Thread.sleep(forTimeInterval: 6)
        StatsRecorder.stop()
        Thread.sleep(forTimeInterval: 0.5)
        let created = Set((try? FileManager.default.contentsOfDirectory(atPath: StatsRecorder.directory.path)) ?? []).subtracting(before)
        let text = created.first.flatMap { try? String(contentsOf: StatsRecorder.directory.appendingPathComponent($0), encoding: .utf8) } ?? ""
        check("记录文件已写入 \(created)", text.contains("开始记录") && text.contains("CPU=") && text.contains("记录结束"))

        // 日志解析：采样行能读出各项数值，说明行和结束行被跳过
        let logText = """
        2026-12-02 22:52:44  开始记录，每 5 秒一行。
        2026-12-02 22:52:44  内存压力=正常  可用内存=42%  交换区=0M  发热=正常
        2026-12-02 22:52:49  内存压力=警告  可用内存=30%  交换区=10M  发热=过热  CPU=41%  游戏内存=2048M(3个进程)
        2026-12-02 22:52:54  内存压力=危急  可用内存=8%  交换区=10M  发热=过热  CPU=90%  ⚠️ 游戏进程已全部消失
        2026-12-02 22:52:55  记录结束
        """
        let parsed3 = StatsLog.parse(logText)
        check("日志解析", parsed3.count == 3 && parsed3[0].cpu == nil && parsed3[1].pressure == 1 && parsed3[1].thermal == 2
            && parsed3[1].cpu == 41 && parsed3[1].gameMB == 2048 && parsed3[2].free == 8 && parsed3[2].gameGone && !parsed3[1].gameGone)
        check("状态分段", StatsLog.spans(parsed3, row: "发热") { $0.thermal }.map(\.level) == [0, 2])
        let many = (0..<1000).map { i in
            StatSample(time: Date(timeIntervalSince1970: Double(i * 5)), pressure: i == 500 ? 2 : 0, free: i == 500 ? 3 : 50,
                       thermal: 0, cpu: 10, gameMB: nil, gameGone: false)
        }
        let merged = StatsLog.downsample(many)
        check("合并采样保留尖峰", merged.count <= 240 && merged.map(\.free).min() == 3 && merged.map(\.pressure).max() == 2)

        // 电源模式：两种机型的 pmset 输出都要能解析，电池和电源适配器的值分开
        let sample = "Battery Power:\n powermode            1\n sleep                1\nAC Power:\n powermode            0\n"
        let parsed = Power.parse(sample)
        check("电源设置解析", parsed["-b"]?["powermode"] == 1 && parsed["-c"]?["powermode"] == 0)
        check("识别高性能设置项", Power.highPowerSetting(in: parsed)?.key == "powermode"
            && Power.highPowerSetting(in: Power.parse("AC Power:\n highpowermode 0\n"))?.key == "highpowermode"
            && Power.highPowerSetting(in: Power.parse("AC Power:\n lowpowermode 0\n")) == nil)
        // 系统游戏模式：强制开启后还原成原来的策略
        check("游戏模式状态解析", SystemGameMode.parse("Game mode is forced always on.") == "on"
            && SystemGameMode.parse("Game mode is forced always off.") == "off"
            && SystemGameMode.parse("policy is currently automatic.") == "auto")
        if let policy = SystemGameMode.policy() {
            SystemGameMode.apply()
            check("系统游戏模式已强制开启", SystemGameMode.policy() == "on")
            SystemGameMode.restore()
            check("系统游戏模式已还原为 \(policy)", SystemGameMode.policy() == policy)
        } else {
            print("本机没有 gamepolicyctl，跳过系统游戏模式实测")
        }

        print("本机支持高性能模式：\(Power.isSupported)，已授权：\(Power.isAuthorized)")

        print("缺少的勿扰快捷指令：\(Focus.missingShortcuts())")
        return failed == 0 ? 0 : 1
    }
}
