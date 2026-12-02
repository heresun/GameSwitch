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
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
