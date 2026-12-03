import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppEntry: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
}

final class SettingsModel: ObservableObject {
    @Published var apps: [AppEntry] = []
    @Published var missingShortcuts: [String] = []
    @Published var installing = false
    @Published var installError: String?
    @Published var tab = 0
    @Published var active = false
    @Published var suspendKeyword = ""
    @Published var gameKeyword = ""
    @Published var suspend = Config.suspendApps {
        didSet { Config.suspendApps = suspend }
    }
    @Published var games = Config.gameApps {
        didSet { Config.gameApps = games }
    }
    /// 进程名关键词，多个用逗号隔开
    @Published var keywords = Config.gameProcessKeywords.joined(separator: ", ") {
        didSet {
            Config.gameProcessKeywords = keywords
                .components(separatedBy: CharacterSet(charactersIn: ",，\n"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
    }
    @Published var powerSupported = true
    @Published var gameModeSupported = true
    @Published var powerAuthorized = false
    @Published var powerBusy = false
    @Published var powerError: String?
    let log = LogModel()

    /// 重新扫描本机软件，并检查勿扰快捷指令是否已创建
    func reload() {
        active = GameMode.isActive
        let checked = Set(suspend.keys).union(games.keys)
        DispatchQueue.global().async {
            // 已勾选的排在前面；只在加载时排一次，勾选过程中行不会跳来跳去
            let apps = Self.scan().sorted { a, b in
                if checked.contains(a.id) != checked.contains(b.id) {
                    return checked.contains(a.id)
                }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            let missing = Focus.missingShortcuts()
            let supported = Power.isSupported
            let authorized = Power.isAuthorized
            let gameMode = SystemGameMode.isSupported
            DispatchQueue.main.async {
                self.gameModeSupported = gameMode
                self.apps = apps
                self.missingShortcuts = missing
                self.powerSupported = supported
                self.powerAuthorized = authorized
            }
        }
    }

    /// 授权或撤销切换电源模式的权限，会弹系统的管理员密码框
    func setPowerAuthorized(_ on: Bool) {
        powerBusy = true
        powerError = nil
        DispatchQueue.global().async {
            let error = on ? Power.authorize() : Power.revoke()
            let authorized = Power.isAuthorized
            DispatchQueue.main.async {
                self.powerBusy = false
                self.powerError = error
                self.powerAuthorized = authorized
            }
        }
    }

    /// 一键创建勿扰快捷指令
    func installShortcuts() {
        installing = true
        installError = nil
        DispatchQueue.global().async {
            let error = Focus.installMissing()
            let missing = Focus.missingShortcuts()
            DispatchQueue.main.async {
                self.installing = false
                self.installError = error
                self.missingShortcuts = missing
            }
        }
    }

    /// 从任意位置挑一个 App 加进游戏名单（Steam 等平台的游戏不在常规应用目录里）
    func addGameFromDisk() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else {
            return
        }
        if !Config.extraAppPaths.contains(url.path) {
            Config.extraAppPaths.append(url.path)
        }
        games[id] = FileManager.default.displayName(atPath: url.path)
        reload()
    }

    private static func scan() -> [AppEntry] {
        let fm = FileManager.default
        let roots = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        var paths: [String] = []
        for root in roots {
            let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            guard let walker = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: options) else {
                continue
            }
            for case let url as URL in walker {
                if url.pathExtension == "app" {
                    paths.append(url.path)
                } else if walker.level >= 2 {
                    walker.skipDescendants()
                }
            }
        }
        // 正在运行的和手动添加过的也算上，它们可能不在上面的目录里
        paths += NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleURL?.path }
        paths += Config.extraAppPaths

        var seen: Set<String> = []
        var result: [AppEntry] = []
        for path in paths {
            guard let id = Bundle(path: path)?.bundleIdentifier, id != Bundle.main.bundleIdentifier, seen.insert(id).inserted else {
                continue
            }
            let name = fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            result.append(AppEntry(id: id, name: name, icon: NSWorkspace.shared.icon(forFile: path)))
        }
        return result
    }
}

/// 主题色，取自 App 图标上的绿色按键
private let accent = Color(red: 0.12, green: 0.70, blue: 0.44)

// 说明：只装了 Command Line Tools 时 @State / @Namespace 宏不可用，
// 所以下面用 State(initialValue:) / Namespace() 的普通写法，效果相同。

private struct Section {
    let title: String
    let symbol: String
    let intro: String
}

private let sections = [
    Section(title: "屏蔽项", symbol: "shield.lefthalf.filled", intro: "进入游戏模式时要屏蔽哪些打扰。"),
    Section(title: "让路软件", symbol: "pause.circle.fill", intro: "勾选的软件在进入游戏模式时让路，退出后恢复。"),
    Section(title: "游戏名单", symbol: "gamecontroller.fill", intro: "勾选的软件一启动就自动进入游戏模式，退出后自动恢复；它们不会被让路。"),
    Section(title: "性能", symbol: "bolt.fill", intro: "进入游戏模式时，让系统把资源优先给游戏。"),
    Section(title: "日志", symbol: "chart.xyaxis.line", intro: "游戏期间的运行状态。卡退后来这里看崩溃前发生了什么。"),
]

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    private let namespace = Namespace()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            content
        }
        // 先铺满并伸进标题栏区域，再定窗口尺寸；顺序反了底部会露出一条空白
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .frame(width: 800, height: 560)
        .tint(accent)
    }

    // MARK: 侧栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("GameSwitch")
                        .font(.headline)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(model.active ? accent : Color.secondary.opacity(0.5))
                            .frame(width: 7, height: 7)
                        Text(model.active ? "游戏模式进行中" : "未开启")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)

            ForEach(sections.indices, id: \.self) { index in
                sidebarItem(index)
            }
            Spacer()
            Text("⌃⌥⌘G 快速开关游戏模式")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 12)
        .padding(.top, 52)
        .padding(.bottom, 16)
        .frame(width: 210)
        .background(SidebarBackground())
    }

    private func sidebarItem(_ index: Int) -> some View {
        let selected = model.tab == index
        return HStack(spacing: 10) {
            Image(systemName: sections[index].symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? accent : .secondary)
                .frame(width: 20)
            Text(sections[index].title)
                .fontWeight(selected ? .semibold : .regular)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            if selected {
                // 选中底色在各个条目之间滑动，而不是闪现
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(accent.opacity(0.16))
                    .matchedGeometryEffect(id: "selection", in: namespace.wrappedValue)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                model.tab = index
            }
        }
    }

    // MARK: 内容区

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(sections[model.tab].title)
                    .font(.system(size: 22, weight: .bold))
                Text(sections[model.tab].intro)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Group {
                if model.tab == 0 {
                    BlockingTab(model: model)
                } else if model.tab == 1 {
                    SuspendTab(model: model)
                } else if model.tab == 2 {
                    GamesTab(model: model)
                } else if model.tab == 3 {
                    PerformanceTab(model: model)
                } else {
                    LogTab(log: model.log)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .id(model.tab)
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity))
        .padding(.horizontal, 28)
        .padding(.top, 44)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// 侧栏的半透明毛玻璃底
private struct SidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// 圆角卡片容器
struct Card<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }
}

struct FeatureRow: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    let isOn: Binding<Bool>

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color))
                // 关掉的功能图标褪色，一眼能看出哪些在生效
                .saturation(isOn.wrappedValue ? 1 : 0)
                .opacity(isOn.wrappedValue ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .animation(.easeInOut(duration: 0.2), value: isOn.wrappedValue)
    }
}

private struct BlockingTab: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(Config.blockCorners) private var blockCorners = true
    @AppStorage(Config.lockInput) private var lockInput = true
    @AppStorage(Config.blockNotify) private var blockNotify = true
    @AppStorage(Config.freeApps) private var freeApps = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                FeatureRow(symbol: "rectangle.dashed", color: .blue, title: "屏蔽触发角",
                           detail: "鼠标甩到屏幕四角不再触发任何操作", isOn: $blockCorners)
                Divider().padding(.leading, 58)
                FeatureRow(symbol: "keyboard", color: .purple, title: "锁定英文输入法",
                           detail: "切到英文键盘，被切走会立刻切回", isOn: $lockInput)
                Divider().padding(.leading, 58)
                FeatureRow(symbol: "bell.slash.fill", color: .orange, title: "屏蔽通知",
                           detail: "打开勿扰，不再弹出通知横幅", isOn: $blockNotify)
                Divider().padding(.leading, 58)
                FeatureRow(symbol: "pause.fill", color: accent, title: "让其他软件让路",
                           detail: "挂起或退出「让路软件」里勾选的软件", isOn: $freeApps)
            }
            if blockNotify, !model.missingShortcuts.isEmpty {
                shortcutHint
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Text("修改在下次进入游戏模式时生效。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: blockNotify)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.missingShortcuts)
    }

    private var shortcutHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("屏蔽通知还不能生效：缺少快捷指令", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fontWeight(.medium)
            Text("""
            系统不允许 App 直接开关勿扰，要靠两个快捷指令。点「一键创建」自动生成，或手动新建，名称必须一字不差：
            1.「\(Config.focusOnShortcut)」：动作「设定专注模式」，打开勿扰，直到关闭
            2.「\(Config.focusOffShortcut)」：动作「设定专注模式」，关闭勿扰
            """)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(model.installing ? "等待确认…" : "一键创建") {
                    model.installShortcuts()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.installing)
                Button("打开快捷指令") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
                }
                Button("重新检查") {
                    model.reload()
                }
            }
            if model.installing {
                Text("请在弹出的窗口里点「添加快捷指令」，共两次。")
                    .font(.callout)
            }
            if let error = model.installError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.orange.opacity(0.30)))
    }
}

private struct SuspendTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        AppListPane(keyword: $model.suspendKeyword, count: model.suspend.count, apps: visible, isChecked: checked) { app in
            if model.suspend[app.id] != nil {
                Picker("", selection: method(app.id)) {
                    Text("挂起").tag(Config.methodSuspend)
                    Text("退出").tag(Config.methodQuit)
                }
                .labelsHidden()
                .frame(width: 84)
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
            }
        } extra: {
            Button(allChecked ? "取消全选" : "全选") {
                withAnimation(.snappy(duration: 0.25)) {
                    toggleAll()
                }
            }
        }
    }

    /// 全选只作用于当前搜索结果
    private var visible: [AppEntry] {
        filter(model.apps, model.suspendKeyword)
    }

    private var allChecked: Bool {
        !visible.isEmpty && visible.allSatisfy { model.suspend[$0.id] != nil }
    }

    private func toggleAll() {
        let clear = allChecked
        var list = model.suspend
        for app in visible {
            // 已勾选的保留原来选的让路方式
            list[app.id] = clear ? nil : (list[app.id] ?? Config.methodSuspend)
        }
        model.suspend = list
    }

    private func checked(_ app: AppEntry) -> Binding<Bool> {
        Binding {
            model.suspend[app.id] != nil
        } set: { on in
            model.suspend[app.id] = on ? Config.methodSuspend : nil
        }
    }

    private func method(_ id: String) -> Binding<String> {
        Binding {
            model.suspend[id] == Config.methodQuit ? Config.methodQuit : Config.methodSuspend
        } set: { value in
            model.suspend[id] = value
        }
    }
}

private struct GamesTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppListPane(keyword: $model.gameKeyword, count: model.games.count,
                        apps: filter(model.apps, model.gameKeyword), isChecked: checked) { _ in
                EmptyView()
            } extra: {
                Button("添加其他位置的游戏…") {
                    model.addGameFromDisk()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("按进程名识别")
                    .fontWeight(.medium)
                TextField("例：b1-Win64-Shipping", text: $model.keywords)
                    .textFieldStyle(.roundedBorder)
                Text("用 Wine、CrossOver 跑的 Windows 游戏不会出现在上面的列表里。填上游戏 exe 的名字（多个用逗号隔开），进程出现时自动进入游戏模式。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func checked(_ app: AppEntry) -> Binding<Bool> {
        Binding {
            model.games[app.id] != nil
        } set: { on in
            model.games[app.id] = on ? app.name : nil
        }
    }
}

private struct PerformanceTab: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(Config.highPower) private var highPower = false
    @AppStorage(Config.forceGameMode) private var forceGameMode = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                FeatureRow(symbol: "gamecontroller.fill", color: .indigo, title: "强制系统游戏模式",
                           detail: "不全屏、Wine 跑的游戏也能拿到最高优先级；退出时还原", isOn: $forceGameMode)
                Divider().padding(.leading, 58)
                FeatureRow(symbol: "bolt.fill", color: .red, title: "高性能电源模式",
                           detail: "风扇更积极，长时间高负载不易降频；退出时还原", isOn: $highPower)
            }
            if forceGameMode, !model.gameModeSupported {
                Label("强制系统游戏模式不可用：这台 Mac 没有安装完整的 Xcode，开关开着也不会有效果。", systemImage: "info.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if highPower {
                powerHint
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Text("修改在下次进入游戏模式时生效。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: highPower)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.powerAuthorized)
    }

    private var powerHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.powerSupported {
                Label("这台 Mac 不支持高性能模式", systemImage: "info.circle.fill")
                    .foregroundStyle(.secondary)
                Text("只有部分机型有这个模式（「系统设置 → 电池」或「能耗」里能看到「高性能」选项的才有）。开关开着也不会有任何效果。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.powerAuthorized {
                Label("已授权，进入游戏模式时会切到高性能", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(accent)
                Button("撤销授权") {
                    model.setPowerAuthorized(false)
                }
                .disabled(model.powerBusy)
            } else {
                Label("高性能模式还不能生效：需要授权一次", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fontWeight(.medium)
                Text("切换电源模式需要管理员权限。授权会在 /etc/sudoers.d/gameswitch 写一条规则，只允许免密切换电源模式这一件事，可随时撤销。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(model.powerBusy ? "等待输入密码…" : "授权") {
                    model.setPowerAuthorized(true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.powerBusy)
            }
            if let error = model.powerError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.10)))
    }
}

/// 两个名单页共用的布局：搜索栏、软件列表
private struct AppListPane<Trailing: View, Extra: View>: View {
    let keyword: Binding<String>
    let count: Int
    let apps: [AppEntry]
    let isChecked: (AppEntry) -> Binding<Bool>
    @ViewBuilder let trailing: (AppEntry) -> Trailing
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索软件", text: keyword)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                extra()
                Text("已选 \(count) 个")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(count > 0 ? accent : .secondary)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.25), value: count)
                    .fixedSize()
            }
            Card {
                if apps.isEmpty {
                    VStack(spacing: 10) {
                        if keyword.wrappedValue.isEmpty {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(keyword.wrappedValue.isEmpty ? "正在扫描本机软件…" : "没有匹配的软件")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(apps) { app in
                                AppRow(app: app, checked: isChecked(app), trailing: trailing(app))
                            }
                        }
                        .padding(6)
                    }
                }
            }
        }
    }
}

/// 列表里的一行：整行可点，悬停和勾选都有过渡
private struct AppRow<Trailing: View>: View {
    let app: AppEntry
    let checked: Binding<Bool>
    let trailing: Trailing
    private let hovered = State(initialValue: false)

    var body: some View {
        HStack(spacing: 12) {
            CheckBox(isOn: checked.wrappedValue)
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: 30, height: 30)
            Text(app.name)
            Spacer()
            trailing
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill))
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.snappy(duration: 0.22)) {
                checked.wrappedValue.toggle()
            }
        }
        .onHover { inside in
            hovered.wrappedValue = inside
        }
        .animation(.easeOut(duration: 0.15), value: hovered.wrappedValue)
    }

    private var fill: Color {
        if checked.wrappedValue {
            return accent.opacity(hovered.wrappedValue ? 0.16 : 0.10)
        }
        return hovered.wrappedValue ? Color.primary.opacity(0.05) : .clear
    }
}

/// 勾选框：勾上时对勾带一点回弹
private struct CheckBox: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isOn ? accent : Color.clear)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isOn ? accent : Color.secondary.opacity(0.45), lineWidth: 1.5)
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .scaleEffect(isOn ? 1 : 0.3)
                .opacity(isOn ? 1 : 0)
        }
        .frame(width: 20, height: 20)
        .animation(.spring(response: 0.28, dampingFraction: 0.6), value: isOn)
    }
}

private func filter(_ apps: [AppEntry], _ keyword: String) -> [AppEntry] {
    keyword.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
}

/// 设置窗口，全程复用同一个
final class SettingsWindow {
    private let model = SettingsModel()
    private lazy var window: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        window.title = "GameSwitch 设置"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()

    /// 设置页开着的时候游戏模式也可能被快捷键、菜单或游戏启停切换，状态要跟着变
    func refreshStatus() {
        withAnimation(.easeInOut(duration: 0.2)) {
            model.active = GameMode.isActive
        }
    }

    /// 调试用：把某个标签页渲染成图片，不用开窗口就能检查排版
    @MainActor
    static func snapshot(tab: Int, to path: String, hover: Bool) {
        let model = SettingsModel()
        model.tab = tab
        model.log.reload()
        // 放进一个不显示的窗口里再截图，系统控件和滚动区域才能正常画出来
        // tab 传 -1 时单独渲染拉长的日志页，用来检查滚动区域下方的图表
        let view = tab == -1
            ? AnyView(LogTab(log: model.log).padding(28).frame(width: 590, height: 1000).background(Color(nsColor: .windowBackgroundColor)))
            : AnyView(SettingsView(model: model))
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        if hover {
            model.log.hover = model.log.points.dropFirst(model.log.points.count / 3).first
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        }
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            return
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func show(tab: Int? = nil) {
        if let tab {
            model.tab = tab
        }
        model.reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
