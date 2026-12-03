import AppKit
import Charts
import SwiftUI

final class LogModel: ObservableObject {
    @Published var files: [URL] = []
    @Published var selected: URL? {
        didSet { load() }
    }
    /// 完整采样，算结论用
    @Published var samples: [StatSample] = []
    /// 合并后的采样，画图用
    @Published var points: [StatSample] = []
    /// 鼠标悬停处的采样，四张图共用一条竖线
    @Published var hover: StatSample?

    func reload() {
        files = StatsLog.sessions()
        if let selected, files.contains(selected) {
            load()
        } else {
            selected = files.first
        }
    }

    private func load() {
        samples = selected.map(StatsLog.load) ?? []
        points = StatsLog.downsample(samples)
        hover = nil
    }
}

/// 图表配色：折线用单一蓝色，状态用固定的好 / 警告 / 较重 / 严重四色，深浅色模式各取一档
private enum ChartColor {
    static let line = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.224, green: 0.529, blue: 0.898, alpha: 1)
            : NSColor(red: 0.165, green: 0.471, blue: 0.839, alpha: 1)
    })
    static let good = Color(red: 0.047, green: 0.639, blue: 0.047)
    static let warning = Color(red: 0.980, green: 0.698, blue: 0.098)
    static let serious = Color(red: 0.925, green: 0.514, blue: 0.353)
    static let critical = Color(red: 0.816, green: 0.231, blue: 0.231)

    /// 内存压力只有三级，最高一级直接用"严重"
    static func pressure(_ level: Int) -> Color {
        [good, warning, critical][min(level, 2)]
    }

    static func thermal(_ level: Int) -> Color {
        [good, warning, serious, critical][min(level, 3)]
    }
}

struct LogTab: View {
    @ObservedObject var log: LogModel
    @AppStorage(Config.recordStats) private var recordStats = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 开关和选择记录放在同一行，把地方留给图表
            HStack(spacing: 10) {
                Picker("", selection: $log.selected) {
                    if log.files.isEmpty {
                        Text("暂无记录").tag(URL?.none)
                    }
                    ForEach(log.files, id: \.self) { file in
                        Text(StatsLog.title(of: file)).tag(URL?.some(file))
                    }
                }
                .labelsHidden()
                .frame(width: 150)
                .disabled(log.files.isEmpty)
                Button("刷新") {
                    log.reload()
                }
                Spacer()
                Toggle("游戏模式期间记录状态", isOn: $recordStats)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Button("打开日志文件夹") {
                    try? FileManager.default.createDirectory(at: StatsRecorder.directory, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(StatsRecorder.directory)
                }
            }
            if log.samples.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 30))
                        .foregroundStyle(.tertiary)
                    Text(log.files.isEmpty ? "还没有记录。进入一次游戏模式后，这里会出现图表。" : "这次记录里没有采样数据。")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        verdict
                        tiles
                        readout
                        charts
                    }
                    .padding(.trailing, 4)
                }
            }
        }
        .onAppear {
            log.reload()
        }
    }

    // MARK: 结论

    /// 一句话说清这次有没有卡退、卡退前什么状况
    private var verdict: some View {
        let gone = log.samples.first { $0.gameGone }
        let hadGame = log.samples.contains { $0.gameMB != nil }
        let symbol: String
        let color: Color
        let text: String
        if let gone {
            // 看消失前半分钟
            let before = log.samples.filter { $0.time <= gone.time && $0.time >= gone.time.addingTimeInterval(-30) }
            let pressure = before.map(\.pressure).max() ?? 0
            let thermal = before.map(\.thermal).max() ?? 0
            let free = before.map(\.free).min() ?? 0
            symbol = "exclamationmark.triangle.fill"
            color = ChartColor.critical
            text = "\(clock(gone.time)) 游戏进程消失。此前 30 秒：内存压力\(StatsLog.pressureNames[pressure])，发热\(StatsLog.thermalNames[thermal])，可用内存最低 \(free)%。"
                + (pressure == 0 && thermal == 0 ? "系统资源看起来正常，问题更可能出在游戏或转译层本身。" : "")
        } else if hadGame {
            symbol = "checkmark.circle.fill"
            color = ChartColor.good
            text = "这次记录期间游戏进程一直在运行，没有中途消失。"
        } else {
            symbol = "info.circle.fill"
            color = .secondary
            text = "这次没有识别到游戏进程，只有系统整体的状态。把游戏加进游戏名单后才会记录游戏占用。"
        }
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.10)))
    }

    // MARK: 关键数字

    private var tiles: some View {
        let samples = log.samples
        let seconds = Int(samples.last!.time.timeIntervalSince(samples.first!.time))
        let duration = seconds >= 3600 ? "\(seconds / 3600) 小时 \(seconds % 3600 / 60) 分" : "\(seconds / 60) 分 \(seconds % 60) 秒"
        let game = samples.compactMap(\.gameMB).max()
        return HStack(spacing: 10) {
            Tile(title: "记录时长", value: duration)
            Tile(title: "可用内存最低", value: "\(samples.map(\.free).min() ?? 0)%")
            Tile(title: "CPU 最高", value: samples.compactMap(\.cpu).max().map { "\($0)%" } ?? "—")
            Tile(title: "游戏内存峰值", value: game.map(gigabytes) ?? "—")
        }
    }

    // MARK: 悬停读数

    /// 鼠标在任意一张图上移动时，这里显示那一刻的全部数值
    private var readout: some View {
        Group {
            if let sample = log.hover {
                Text("\(clock(sample.time))　可用内存 \(sample.free)%　CPU \(sample.cpu.map { "\($0)%" } ?? "—")　游戏 \(sample.gameMB.map(gigabytes) ?? "—")　内存压力\(StatsLog.pressureNames[sample.pressure])　发热\(StatsLog.thermalNames[sample.thermal])")
                    .foregroundStyle(.primary)
            } else {
                Text("把鼠标移到图上，查看某一时刻的数值")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: 图表

    private var charts: some View {
        let points = log.points
        let domain = points.first!.time...max(points.last!.time, points.first!.time.addingTimeInterval(1))
        let gone = log.samples.first { $0.gameGone }?.time
        let hasGame = points.contains { $0.gameMB != nil }
        // 游戏内存的纵轴上限取整到 4 GB 的倍数，刻度好读
        let gameTop = max(4, Int((Double(points.compactMap(\.gameMB).max() ?? 0) / 1024 / 4).rounded(.up)) * 4)
        let spans = StatsLog.spans(points, row: "内存压力") { $0.pressure }
            + StatsLog.spans(points, row: "发热") { $0.thermal }
        return VStack(alignment: .leading, spacing: 14) {
            panel("可用内存（%）") {
                Chart {
                    ForEach(points) { point in
                        AreaMark(x: .value("时间", point.time), y: .value("可用内存", point.free))
                            .foregroundStyle(ChartColor.line.opacity(0.12))
                        LineMark(x: .value("时间", point.time), y: .value("可用内存", point.free))
                            .foregroundStyle(ChartColor.line)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                    }
                    markers(gone)
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    numberAxis([0, 50, 100])
                }
            }
            panel("CPU 占用（%）") {
                Chart {
                    ForEach(points.filter { $0.cpu != nil }) { point in
                        LineMark(x: .value("时间", point.time), y: .value("CPU", point.cpu ?? 0))
                            .foregroundStyle(ChartColor.line)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                    }
                    markers(gone)
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    numberAxis([0, 50, 100])
                }
            }
            if hasGame {
                panel("游戏占用内存（GB）") {
                    Chart {
                        ForEach(points.filter { $0.gameMB != nil }) { point in
                            LineMark(x: .value("时间", point.time), y: .value("游戏内存", Double(point.gameMB ?? 0) / 1024))
                                .foregroundStyle(ChartColor.line)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                        }
                        markers(gone)
                    }
                    .chartYScale(domain: 0...gameTop)
                    .chartYAxis {
                        numberAxis([0, gameTop / 2, gameTop])
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Text("内存压力与发热")
                        .font(.callout)
                        .fontWeight(.medium)
                    Spacer()
                    legend("正常", ChartColor.good)
                    legend("警告 / 偏热", ChartColor.warning)
                    legend("过热", ChartColor.serious)
                    legend("危急 / 严重过热", ChartColor.critical)
                }
                // 行名自己排在左边一列，宽度和上面几张图的纵轴一致（标签 52 + 间距 4），时间才能上下对齐
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .trailing, spacing: 0) {
                        ForEach(["内存压力", "发热"], id: \.self) { row in
                            Text(row)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: axisWidth, height: 23, alignment: .trailing)
                        }
                    }
                    .padding(.trailing, 4)
                    Chart {
                        ForEach(spans) { span in
                            RectangleMark(xStart: .value("开始", span.start), xEnd: .value("结束", span.end), y: .value("项目", span.row), height: 14)
                                .foregroundStyle(span.row == "发热" ? ChartColor.thermal(span.level) : ChartColor.pressure(span.level))
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                        markers(gone)
                    }
                    .chartYAxis(.hidden)
                    .modifier(TimeAxis(domain: domain, log: log, height: 64))
                }
            }
        }
    }

    /// 纵轴标签统一宽度，几张图的绘图区左边缘才能对齐，悬停的竖线才指向同一时刻
    private let axisWidth: CGFloat = 52

    private func numberAxis(_ values: [Int]) -> some AxisContent {
        AxisMarks(position: .leading, values: values) { value in
            AxisGridLine()
            AxisValueLabel {
                Text("\(value.as(Int.self) ?? 0)")
                    .frame(width: axisWidth, alignment: .trailing)
            }
        }
    }

    /// 带标题的折线图面板
    private func panel<Content: View>(_ title: String, @ViewBuilder chart: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.callout)
                .fontWeight(.medium)
            chart()
                .modifier(TimeAxis(domain: log.points.first!.time...max(log.points.last!.time, log.points.first!.time.addingTimeInterval(1)),
                                   log: log, height: 88))
        }
    }

    /// 两条竖线：游戏进程消失的时刻（红色），以及鼠标悬停处
    @ChartContentBuilder
    private func markers(_ gone: Date?) -> some ChartContent {
        if let gone {
            RuleMark(x: .value("游戏消失", gone))
                .foregroundStyle(ChartColor.critical)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
        if let hover = log.hover {
            RuleMark(x: .value("悬停", hover.time))
                .foregroundStyle(Color.primary.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private func gigabytes(_ megabytes: Int) -> String {
        megabytes >= 1024 ? String(format: "%.1f GB", Double(megabytes) / 1024) : "\(megabytes) MB"
    }
}

/// 关键数字的小卡片
private struct Tile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }
}

/// 几张图共用的设置：同一条时间轴，以及鼠标悬停时找到最近的采样
private struct TimeAxis: ViewModifier {
    let domain: ClosedRange<Date>
    let log: LogModel
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: domain)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let location) = phase, let frame = proxy.plotFrame,
                                  let time: Date = proxy.value(atX: location.x - geometry[frame].origin.x) else {
                                log.hover = nil
                                return
                            }
                            log.hover = log.points.min {
                                abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time))
                            }
                        }
                }
            }
            .frame(height: height)
    }
}
