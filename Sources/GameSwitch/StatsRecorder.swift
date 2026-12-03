import Darwin
import Foundation

/// 状态记录：游戏模式期间每 5 秒记一行内存、发热、CPU 和游戏占用，游戏卡退后可以回看崩溃前的状态
enum StatsRecorder {
    static let directory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/GameSwitch")
    private static let interval = 5
    private static let keepFiles = 20
    private static let queue = DispatchQueue(label: "gameswitch.stats")
    private static var timer: DispatchSourceTimer?
    private static var handle: FileHandle?
    private static var lastTicks: (busy: UInt64, total: UInt64)?
    private static var gameSeen = false

    static func start() {
        queue.async {
            guard timer == nil else {
                return
            }
            let fm = FileManager.default
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let file = directory.appendingPathComponent("session-\(formatter.string(from: Date())).log")
            fm.createFile(atPath: file.path, contents: nil)
            handle = try? FileHandle(forWritingTo: file)
            prune()

            lastTicks = nil
            gameSeen = false
            write("开始记录，每 \(interval) 秒一行。内存压力：正常 / 警告 / 危急；发热：正常 / 偏热 / 过热 / 严重过热")
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: .seconds(interval))
            source.setEventHandler {
                write(sampleLine())
            }
            source.resume()
            timer = source
        }
    }

    static func stop() {
        queue.async {
            guard timer != nil else {
                return
            }
            timer?.cancel()
            timer = nil
            // 游戏一消失游戏模式就会退出，可能赶在下一次定时采样之前，所以收尾时补采一次，保证"进程消失"那一行不丢
            write(sampleLine())
            write("记录结束")
            try? handle?.close()
            handle = nil
        }
    }

    /// 采一次样，拼成一行
    static func sampleLine() -> String {
        var fields = [
            "内存压力=\(pressure())",
            "可用内存=\(sysctlInt("kern.memorystatus_level"))%",
            "交换区=\(swapUsedMB())M",
            "发热=\(thermal())",
        ]
        if let cpu = cpuPercent() {
            fields.append("CPU=\(cpu)%")
        }
        let pids = GameDetector.pids()
        if !pids.isEmpty {
            let megabytes = pids.reduce(UInt64(0)) { $0 + footprint(of: $1) } / 1_048_576
            fields.append("游戏内存=\(megabytes)M(\(pids.count)个进程)")
        }
        // 游戏进程从有到无是排查卡退的关键时刻，单独标出来
        if gameSeen, pids.isEmpty {
            fields.append("⚠️ 游戏进程已全部消失")
        }
        gameSeen = !pids.isEmpty
        return fields.joined(separator: "  ")
    }

    private static func write(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(formatter.string(from: Date()))  \(text)\n"
        // 每行都落盘，机器卡死或 App 被强杀也不丢
        try? handle?.write(contentsOf: Data(line.utf8))
        try? handle?.synchronize()
    }

    /// 只保留最近的若干个记录文件
    private static func prune() {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: directory.path))?.filter { $0.hasPrefix("session-") }.sorted() ?? []
        for name in names.dropLast(keepFiles) {
            try? fm.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    // MARK: - 各项指标

    private static func sysctlInt(_ name: String) -> Int32 {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname(name, &value, &size, nil, 0)
        return value
    }

    private static func pressure() -> String {
        switch sysctlInt("kern.memorystatus_vm_pressure_level") {
        case 1: return "正常"
        case 2: return "警告"
        case 4: return "危急"
        default: return "未知"
        }
    }

    private static func swapUsedMB() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        return usage.xsu_used / 1_048_576
    }

    private static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "正常"
        case .fair: return "偏热"
        case .serious: return "过热"
        case .critical: return "严重过热"
        @unknown default: return "未知"
        }
    }

    /// 两次采样之间的全机 CPU 占用；第一次采样没有参照，返回 nil
    private static func cpuPercent() -> Int? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return nil
        }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3].map { UInt64($0) }
        let total = ticks.reduce(0, +)
        let busy = total - ticks[Int(CPU_STATE_IDLE)]
        defer {
            lastTicks = (busy, total)
        }
        guard let last = lastTicks, total > last.total else {
            return nil
        }
        return Int((busy - last.busy) * 100 / (total - last.total))
    }

    /// 进程的物理内存占用（和「活动监视器」里的"内存"一列同口径）
    private static func footprint(of pid: pid_t) -> UInt64 {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return result == 0 ? info.ri_phys_footprint : 0
    }
}
