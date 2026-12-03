import Foundation

/// 状态记录里的一次采样
struct StatSample: Identifiable {
    let time: Date
    /// 内存压力：0 正常 / 1 警告 / 2 危急
    let pressure: Int
    /// 可用内存百分比
    let free: Int
    /// 发热：0 正常 / 1 偏热 / 2 过热 / 3 严重过热
    let thermal: Int
    let cpu: Int?
    /// 游戏进程占用的内存，没有游戏进程时为 nil
    let gameMB: Int?
    /// 这一刻游戏进程从有到无
    let gameGone: Bool

    var id: Date { time }
}

/// 一段连续保持同一等级的状态，画色条用
struct StatSpan: Identifiable {
    let row: String
    let start: Date
    let end: Date
    let level: Int

    var id: String { "\(row)-\(start.timeIntervalSince1970)" }
}

/// 读取并解析状态记录文件，供日志页画图
enum StatsLog {
    static let pressureNames = ["正常", "警告", "危急"]
    static let thermalNames = ["正常", "偏热", "过热", "严重过热"]

    /// 全部记录文件，最新的在前
    static func sessions() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: StatsRecorder.directory.path)) ?? []
        return names.filter { $0.hasPrefix("session-") && $0.hasSuffix(".log") }
            .sorted(by: >)
            .map { StatsRecorder.directory.appendingPathComponent($0) }
    }

    /// 文件名里的开始时间，显示成"12月2日 22:52"
    static func title(of file: URL) -> String {
        let input = DateFormatter()
        input.dateFormat = "'session-'yyyyMMdd-HHmmss"
        guard let date = input.date(from: file.deletingPathExtension().lastPathComponent) else {
            return file.lastPathComponent
        }
        let output = DateFormatter()
        output.dateFormat = "M月d日 HH:mm"
        return output.string(from: date)
    }

    static func load(_ file: URL) -> [StatSample] {
        parse((try? String(contentsOf: file, encoding: .utf8)) ?? "")
    }

    static func parse(_ text: String) -> [StatSample] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return text.split(separator: "\n").compactMap { line in
            // 各字段之间用两个空格隔开，第一个是时间
            let fields = line.components(separatedBy: "  ")
            guard let time = formatter.date(from: fields[0]) else {
                return nil
            }
            var values: [String: String] = [:]
            for field in fields.dropFirst() {
                let pair = field.split(separator: "=", maxSplits: 1)
                if pair.count == 2 {
                    values[String(pair[0])] = String(pair[1])
                }
            }
            // 开头的说明行和结尾的"记录结束"没有这些字段，跳过
            guard let pressure = values["内存压力"], let free = values["可用内存"], let thermal = values["发热"] else {
                return nil
            }
            return StatSample(
                time: time,
                pressure: pressureNames.firstIndex(of: pressure) ?? 0,
                free: number(free) ?? 0,
                thermal: thermalNames.firstIndex(of: thermal) ?? 0,
                cpu: values["CPU"].flatMap(number),
                gameMB: values["游戏内存"].flatMap(number),
                gameGone: line.contains("游戏进程已全部消失")
            )
        }
    }

    /// 取开头的整数："42%" -> 42，"1234M(3个进程)" -> 1234
    private static func number(_ text: String) -> Int? {
        Int(text.prefix { $0.isNumber })
    }

    /// 采样太多时合并成最多 limit 个点，每个点取这段时间里最差的值，尖峰不会被抹平
    static func downsample(_ samples: [StatSample], limit: Int = 240) -> [StatSample] {
        guard samples.count > limit else {
            return samples
        }
        let size = Int((Double(samples.count) / Double(limit)).rounded(.up))
        return stride(from: 0, to: samples.count, by: size).map { start in
            let group = samples[start..<min(start + size, samples.count)]
            return StatSample(
                time: group[group.startIndex].time,
                pressure: group.map(\.pressure).max() ?? 0,
                free: group.map(\.free).min() ?? 0,
                thermal: group.map(\.thermal).max() ?? 0,
                cpu: group.compactMap(\.cpu).max(),
                gameMB: group.compactMap(\.gameMB).max(),
                gameGone: group.contains { $0.gameGone }
            )
        }
    }

    /// 把相邻且等级相同的采样合并成一段
    static func spans(_ samples: [StatSample], row: String, level: (StatSample) -> Int) -> [StatSpan] {
        var result: [StatSpan] = []
        for (index, sample) in samples.enumerated() {
            let end = index + 1 < samples.count ? samples[index + 1].time : sample.time.addingTimeInterval(5)
            if let last = result.last, last.level == level(sample) {
                result[result.count - 1] = StatSpan(row: row, start: last.start, end: end, level: last.level)
            } else {
                result.append(StatSpan(row: row, start: sample.time, end: end, level: level(sample)))
            }
        }
        return result
    }
}
