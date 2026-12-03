import AppKit

// 自检入口：不重启程序坞、不碰通知，只验证各模块"改了能还原"
if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run())
}

// 调试入口：走一遍"一键创建勿扰快捷指令"
if CommandLine.arguments.contains("--install-shortcuts") {
    print(Focus.installMissing() ?? "全部已添加")
    exit(0)
}

let app = NSApplication.shared

// 调试入口：--snapshot <标签页序号> <输出.png> [hover]
if let index = CommandLine.arguments.firstIndex(of: "--snapshot") {
    let arguments = Array(CommandLine.arguments.dropFirst(index + 1))
    MainActor.assumeIsolated {
        SettingsWindow.snapshot(tab: Int(arguments[0]) ?? 0, to: arguments[1], hover: arguments.contains("hover"))
    }
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
