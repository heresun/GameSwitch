import AppKit
import Darwin

/// 给游戏让路：把名单里的软件挂起（或退出），退出游戏模式时恢复
enum AppSuspender {
    private static let stoppedKey = "state.stoppedPids"
    private static let quitKey = "state.quitApps"

    static func apply() {
        let d = UserDefaults.standard
        let list = Config.suspendApps
        let games = Config.gameApps
        let targets = NSWorkspace.shared.runningApplications.filter { app in
            guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else {
                return false
            }
            return list[id] != nil && games[id] == nil
        }

        // 每个软件按自己的让路方式处理
        let quitting = targets.filter { list[$0.bundleIdentifier ?? ""] == Config.methodQuit }
        let suspending = targets.filter { list[$0.bundleIdentifier ?? ""] != Config.methodQuit }
        d.set(quitting.compactMap { $0.bundleURL?.path }, forKey: quitKey)
        for app in quitting {
            app.terminate()
        }
        suspend(roots: suspending.map { $0.processIdentifier })
    }

    /// 挂起指定进程及其全部子进程（浏览器、Electron 的活儿都在子进程里）
    static func suspend(roots: [pid_t]) {
        let pids = withDescendants(roots)
        // 先落盘再发信号：就算本 App 中途崩了，下次启动也能把它们恢复
        UserDefaults.standard.set(pids.map { Int($0) }, forKey: stoppedKey)
        for pid in pids {
            kill(pid, SIGSTOP)
        }
    }

    static func restore() {
        let d = UserDefaults.standard
        for pid in d.array(forKey: stoppedKey) as? [Int] ?? [] {
            kill(pid_t(pid), SIGCONT)
        }
        d.removeObject(forKey: stoppedKey)

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        for path in d.stringArray(forKey: quitKey) ?? [] {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
        }
        d.removeObject(forKey: quitKey)
    }

    private static func withDescendants(_ roots: [pid_t]) -> [pid_t] {
        var children: [pid_t: [pid_t]] = [:]
        for pid in allPids() {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
                children[pid_t(info.pbi_ppid), default: []].append(pid)
            }
        }
        var result: [pid_t] = []
        var queue = roots
        while !queue.isEmpty {
            let pid = queue.removeFirst()
            result.append(pid)
            queue.append(contentsOf: children[pid] ?? [])
        }
        return result
    }

    private static func allPids() -> [pid_t] {
        let count = Int(proc_listallpids(nil, 0))
        var pids = [pid_t](repeating: 0, count: count + 64)
        let got = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return Array(pids.prefix(max(got, 0)))
    }
}
