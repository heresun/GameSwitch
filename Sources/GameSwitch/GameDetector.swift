import AppKit
import Darwin

/// 判断游戏是否在运行：既看游戏名单里的 App，也按进程名关键词找（Wine 跑的游戏没有独立 App 身份）
enum GameDetector {
    static func isRunning() -> Bool {
        !bundleGames().isEmpty || !keywordPids().isEmpty
    }

    /// 所有游戏进程：名单里的 App 连同子进程，加上按关键词找到的进程
    static func pids() -> [pid_t] {
        let fromApps = AppSuspender.withDescendants(bundleGames().map { $0.processIdentifier })
        return Array(Set(fromApps + keywordPids()))
    }

    private static func bundleGames() -> [NSRunningApplication] {
        let games = Config.gameApps
        return NSWorkspace.shared.runningApplications.filter { app in
            !app.isTerminated && app.bundleIdentifier.map { games[$0] != nil } == true
        }
    }

    /// 可执行文件路径或启动参数里含有任一关键词的进程（不区分大小写）
    static func keywordPids(_ keywords: [String] = Config.gameProcessKeywords) -> [pid_t] {
        let wanted = keywords.map { $0.lowercased() }.filter { !$0.isEmpty }
        guard !wanted.isEmpty else {
            return []
        }
        var buffer = [UInt8](repeating: 0, count: argumentLimit)
        let own = getpid()
        return AppSuspender.allPids().filter { pid in
            guard pid != own, let line = commandLine(of: pid, buffer: &buffer)?.lowercased() else {
                return false
            }
            return wanted.contains { line.contains($0) }
        }
    }

    private static let argumentLimit: Int = {
        var limit: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.argmax", &limit, &size, nil, 0)
        return limit > 0 ? Int(limit) : 1 << 20
    }()

    /// 进程的可执行文件路径和启动参数。系统返回的数据后面还跟着环境变量，那部分不要，否则会误判
    private static func commandLine(of pid: pid_t, buffer: inout [UInt8]) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else {
            return nil
        }
        // 开头 4 字节是参数个数，其后是可执行文件路径和各个参数，以 \0 分隔
        let count = buffer.withUnsafeBytes { Int($0.load(as: Int32.self)) }
        let parts = buffer[4..<size].split(separator: 0, omittingEmptySubsequences: true).prefix(1 + max(count, 0))
        return parts.map { String(decoding: $0, as: UTF8.self) }.joined(separator: " ")
    }
}
