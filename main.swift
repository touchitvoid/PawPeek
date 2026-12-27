import Cocoa
import SwiftUI
import ServiceManagement
import OSLog

enum PawPeekTheme: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: return tr("跟随系统")
        case .light: return tr("浅色")
        case .dark: return tr("深色")
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum PopupTrigger: String {
    case hover, click
}

enum MeterField: String, CaseIterable, Encodable {
    case tps, firstReplyMs, cache, sessionTokens, contextTokens, context, input, output, turns, compactions

    var dynamic: Bool { self == .cache || self == .contextTokens || self == .context }
    var limits: (low: Int, high: Int) { self == .cache ? (50, 90) : (70, 90) }

    var label: (title: String, text: String, sample: String) {
        switch self {
        case .tps: return (tr("输出速度"), "TPS", "46")
        case .firstReplyMs: return (tr("首字延迟"), tr("首字"), "0.8s")
        case .cache: return (tr("缓存命中率"), tr("缓存"), "99%")
        case .sessionTokens: return (tr("累计用量"), tr("已用"), "2.4M")
        case .contextTokens: return (tr("上下文用量"), tr("上下文"), "80k")
        case .context: return (tr("上下文占用率"), tr("上下文"), "63%")
        case .input: return (tr("输入量"), tr("输入"), "8k")
        case .output: return (tr("输出量"), tr("输出"), "1k")
        case .turns: return (tr("对话轮数"), tr("轮次"), "13")
        case .compactions: return (tr("上下文压缩次数"), tr("压缩"), "3")
        }
    }
}

extension DesktopClient {
    func supports(_ field: MeterField) -> Bool {
        switch self {
        case .codex: return true
        case .deepseek: return [.cache, .sessionTokens, .contextTokens, .context, .input, .turns].contains(field)
        case .antigravity: return field == .context || field == .turns
        }
    }
}

struct FieldStyle: Codable, Equatable {
    static let iconSizes = 8...20
    var value, label, iconColor, empty, good, warn, bad: String?
    var icon, text: String?
    var iconSize: Int?
    var hideLabel = false
    var regular = false
    var fixed = false
    var low, high: Int?

    mutating func validate(for field: MeterField) {
        for key in [\Self.value, \.label, \.iconColor, \.empty, \.good, \.warn, \.bad] {
            guard let color = self[keyPath: key] else { continue }
            if color.utf8.count != 7 || !color.hasPrefix("#") || !color.dropFirst().allSatisfy(\.isHexDigit) {
                self[keyPath: key] = nil
            }
        }
        if let icon, icon != "none", MeterField(rawValue: icon) == nil { self.icon = nil }
        if let iconSize, !Self.iconSizes.contains(iconSize) { self.iconSize = nil }
        if let text {
            let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.text = label.isEmpty ? nil : String(label.prefix(4))
        }
        let lower = low ?? field.limits.low, upper = high ?? field.limits.high
        if !field.dynamic || lower < 1 || upper > 99 || lower >= upper {
            low = nil
            high = nil
        }
    }
}

struct MeterSettings {
    var showBar: Bool
    var order: [MeterField]
    var hidden: Set<MeterField>
    var styles: [String: FieldStyle] = [:]
    var selected: [MeterField] { order.filter { !hidden.contains($0) } }
    var visible: [MeterField] { showBar ? selected : [] }
    var visibleStyles: [String: FieldStyle] {
        guard showBar, !styles.isEmpty else { return [:] }
        return styles.filter { key, style in
            guard let field = MeterField(rawValue: key) else { return false }
            return !hidden.contains(field) && style != FieldStyle()
        }
    }

    init() {
        let prefs = UserDefaults.standard.dictionary(forKey: "meterSettings")
        showBar = prefs?["showBar"] as? Bool ?? true
        let saved = (prefs?["order"] as? [String] ?? []).compactMap(MeterField.init(rawValue:))
        var seen = Set<MeterField>()
        order = (saved + MeterField.allCases).filter { seen.insert($0).inserted }
        hidden = Set((prefs?["hidden"] as? [String] ?? []).compactMap(MeterField.init(rawValue:)))
        let decoder = JSONDecoder()
        for (key, data) in prefs?["styles"] as? [String: Data] ?? [:] {
            guard let field = MeterField(rawValue: key),
                  var style = try? decoder.decode(FieldStyle.self, from: data) else { continue }
            style.validate(for: field)
            if style != FieldStyle() { styles[key] = style }
        }
    }

    func save() {
        let encoder = JSONEncoder()
        let saved = styles.compactMapValues { $0 == FieldStyle() ? nil : try? encoder.encode($0) }
        UserDefaults.standard.set(["showBar": showBar, "order": order.map(\.rawValue),
                                   "hidden": hidden.map(\.rawValue), "styles": saved], forKey: "meterSettings")
    }
}

enum DoubaoStyle: String {
    case doujie, seed

    var title: String { self == .seed ? tr("Seed 娘") : tr("豆姐") }
}

enum CompanionGroup: String, CaseIterable {
    case classic, global, china, all

    var label: (title: String, count: Int) {
        switch self {
        case .classic: return (tr("经典组"), 5)
        case .global: return (tr("海外组"), 4)
        case .china: return (tr("国模组"), 7)
        case .all: return (tr("全员"), 11)
        }
    }

    var includesDoubao: Bool { self == .china || self == .all }

    func variant(_ style: DoubaoStyle) -> String {
        rawValue + (includesDoubao && style == .seed ? "Seed" : "")
    }
}

// The bit order is shared with the inline preview and Windows settings.
var companionNames: [String] { ["Gemini", "GPT", "Claude", "Grok", "GLM", "DeepSeek", "Kimi", "Qwen", tr("豆包"), "MiniMax", "MiMo"] }

let companionScales = 75...125

let companionFiles = [
    "classic": "Companions.webp",
    "global": "CompanionsGlobal.webp",
    "china": "CompanionsChina.webp",
    "chinaSeed": "CompanionsChinaSeed.webp",
    "classicDrool": "CompanionsDrool.webp",
    "globalDrool": "CompanionsGlobalDrool.webp",
    "chinaDrool": "CompanionsChinaDrool.webp",
    "chinaSeedDrool": "CompanionsChinaSeedDrool.webp",
    "dragon": "GptDragon.webp"
]

private func updateLoginItem(_ enabled: Bool) throws {
    let service = SMAppService.mainApp
    let status = service.status
    if enabled && (status == .notRegistered || status == .notFound) { try service.register() }
    if !enabled && (status == .enabled || status == .requiresApproval) { try service.unregister() }
}

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    @Published var meter = MeterSettings() {
        didSet {
            meter.save()
            if oldValue.visible != meter.visible || oldValue.visibleStyles != meter.visibleStyles { refresh() }
        }
    }
    // Selecting a client must not overwrite the user's saved choices for the others.
    var displayMeter: MeterSettings {
        var result = meter
        for field in meter.order where !desktop.supports(field) { result.hidden.insert(field) }
        return result
    }
    @Published var companionGroup = CompanionGroup(rawValue: UserDefaults.standard.string(forKey: "companionGroup") ?? "") ?? .classic {
        didSet {
            UserDefaults.standard.set(companionGroup.rawValue, forKey: "companionGroup")
            refresh()
        }
    }
    @Published var companionScale: Int = {
        let saved = UserDefaults.standard.integer(forKey: "companionScale")
        return companionScales.contains(saved) && saved.isMultiple(of: 5) ? saved : 100
    }() {
        didSet {
            guard companionScale != oldValue else { return }
            UserDefaults.standard.set(companionScale, forKey: "companionScale")
            refresh()
        }
    }
    @Published var live2D = UserDefaults.standard.object(forKey: "live2D") as? Bool ?? true {
        didSet {
            guard live2D != oldValue else { return }
            UserDefaults.standard.set(live2D, forKey: "live2D")
            refresh()
        }
    }
    @Published var doubaoStyle = DoubaoStyle(rawValue: UserDefaults.standard.string(forKey: "doubaoStyle") ?? "") ?? .doujie {
        didSet {
            UserDefaults.standard.set(doubaoStyle.rawValue, forKey: "doubaoStyle")
            refresh()
        }
    }
    @Published var droolMask = UserDefaults.standard.integer(forKey: "droolMask") & ((1 << companionNames.count) - 1) {
        didSet {
            UserDefaults.standard.set(droolMask, forKey: "droolMask")
            refresh()
        }
    }
    private var companionSelection: String {
        let variant = companionGroup.variant(doubaoStyle)
        return droolMask == 0 ? variant : "\(variant):\(droolMask)"
    }
    @Published var popupTrigger = PopupTrigger(rawValue: UserDefaults.standard.string(forKey: "popupTrigger") ?? "") ?? .hover {
        didSet {
            UserDefaults.standard.set(popupTrigger.rawValue, forKey: "popupTrigger")
            refresh()
        }
    }
    @Published var language = savedLanguage {
        didSet {
            UserDefaults.standard.set(language, forKey: "language")
            currentLanguage = language == "system" ? systemLanguage : language
            window?.title = tr("趴趴喵 · PawPeek")
            refresh()
        }
    }
    @Published var theme = PawPeekTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "theme")
            NSApp.appearance = theme.appearance
            refresh()
        }
    }
    @Published private(set) var installed = UserDefaults.standard.bool(forKey: "autoAttach")
    @Published private(set) var desktop = DesktopClient(rawValue: UserDefaults.standard.string(forKey: "desktopClient") ?? "") ?? .codex
    @Published private(set) var busy = false
    @Published private(set) var clientURL: URL?
    @Published private var running = false
    @Published private(set) var loginReady = false
    @Published private var message = ""
    @Published private var connectedWindows = 0
    private var window: NSWindow?
    @MainActor private lazy var updates = UpdateChecker(controller: self)
    private let worker = DispatchQueue(label: "io.github.touchitvoid.pawpeek.client", qos: .utility)
    private let log = Logger(subsystem: "io.github.touchitvoid.pawpeek", category: "attachment")
    private var executable: URL? { desktop.bundle?.executableURL?.standardizedFileURL }
    private let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex")
    @Published private var bridge: Bridge?
    var attachedPID: pid_t? { bridge?.clientPID }
    private var clientExit: DispatchSourceProcess?
    private var launchCheck: Timer?
    private var refreshTimer: Timer?
    private var fastUntil: TimeInterval = 0
    private var retryDelay: TimeInterval = 0
    private var refreshing = false
    @Published private var enabled = true
    private var lastRetry: (time: Date, build: String?)?
    private var relaunch: (version: String, resume: Bool)?

    private var clients: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: desktop.identifier)
            .filter { !$0.isTerminated && $0.executableURL?.standardizedFileURL == executable }
    }

    func selectDesktop(_ next: DesktopClient) {
        // The private pipes must stay open until the attached child exits.
        guard !busy, bridge == nil, next != desktop else { return }
        launchCheck?.invalidate()
        lastRetry = nil
        message = ""
        desktop = next
        UserDefaults.standard.set(next.rawValue, forKey: "desktopClient")
        detect()
    }

    var actionTitle: String {
        if busy { return tr("正在处理…") }
        if installed && !loginReady { return tr("打开登录项设置") }
        guard clientURL != nil else { return desktop.text("重新检测 Codex") }
        if !installed { return desktop.text("安装到 Codex") }
        if bridge != nil { return enabled ? tr("隐藏全部") : tr("显示全部") }
        return desktop.text(running ? "重启并接入 Codex" : "打开 Codex")
    }

    var detail: String {
        if !message.isEmpty { return desktop.text(message).replacingOccurrences(of: "{n}", with: String(connectedWindows)) }
        if installed && !loginReady { return tr("请在系统设置的登录项中允许 PawPeek，以便下次登录时自动接入。") }
        guard clientURL != nil else {
            return desktop == .codex ? tr("请先将 Codex 或 ChatGPT 放入「应用程序」，再重新检测。") :
                tr("请先将 {client} 放入「应用程序」，再重新检测。").replacingOccurrences(of: "{client}", with: desktop.name)
        }
        if !installed {
            return desktop.text("安装会添加 PawPeek 登录项，不会中断当前对话。\n以后从 Dock 启动 Codex 时，客户端会自动重开一次。")
        }
        if running { return desktop.text("当前客户端尚未接入。可以等任务结束后重启，或下次打开时自动接入。") }
        return desktop.text("下次打开 Codex 时自动接入。关掉这个窗口后，重新打开 PawPeek 即可管理或卸载。")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        NSApp.appearance = theme.appearance
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if login && !installed { NSApp.terminate(nil); return }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(didLaunch(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(didActivate(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(didTerminate(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // Sparkle relaunches the bundle without forwarding PawPeek's old updater arguments.
        let handoff = UserDefaults.standard.dictionary(forKey: "updateRelaunch")
        UserDefaults.standard.removeObject(forKey: "updateRelaunch")
        let legacy = CommandLine.arguments.contains("--after-update")
        let updated = legacy || handoff?["version"] as? String == updates.version
        let resume = legacy ? CommandLine.arguments.contains("--resume-client") : handoff?["resume"] as? Bool == true
        if updated && installed {
            do { try updateLoginItem(true) }
            catch { message = "更新后未能恢复登录项，请在系统设置中检查 PawPeek。" }
        }
        updates.start()
        if !login { showWindow() }
        if updated && installed && resume && clients.isEmpty {
            startClient(replacing: nil)
        }
    }

    private func detect() {
        clientURL = desktop.bundle?.bundleURL
        running = !clients.isEmpty
        loginReady = SMAppService.mainApp.status == .enabled
    }

    @MainActor private func showWindow() {
        detect()
        if window == nil {
            let art = companionFiles.compactMapValues { file in
                Bundle.main.url(forResource: file, withExtension: nil).flatMap { NSImage(contentsOf: $0) }
            }
            guard art.count == companionFiles.count,
                  let icon = Bundle.main.url(forResource: "PawPeek", withExtension: "icns").flatMap({ NSImage(contentsOf: $0) }) else {
                let alert = NSAlert()
                alert.messageText = tr("缺少 PawPeek 图标或插画，请重新安装。")
                alert.runModal()
                return
            }
            let panel = NSWindow(contentViewController: NSHostingController(rootView:
                InstallerView(controller: self, updates: updates, icon: icon, companions: art)))
            panel.title = tr("趴趴喵 · PawPeek")
            panel.styleMask = [.titled, .closable, .miniaturizable]
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.center()
            window = panel
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationDidBecomeActive(_ notification: Notification) { detect() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if !installed && bridge == nil && !busy { NSApp.terminate(nil) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard bridge == nil && (!busy || relaunch != nil) else {
            window?.close()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let relaunch {
            UserDefaults.standard.set(["version": relaunch.version, "resume": relaunch.resume], forKey: "updateRelaunch")
        }
    }

    func performAction() {
        guard !busy else { return }
        let requested = actionTitle
        let detected = clientURL
        detect()
        message = ""
        guard actionTitle == requested else { return }
        if installed && !loginReady {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        guard let clientURL, detected == clientURL else { return }
        if !installed {
            guard (try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) != true else {
                message = "请将 PawPeek 拖到「应用程序」文件夹，再从那里打开。"
                return
            }
            do {
                try updateLoginItem(true)
                let status = SMAppService.mainApp.status
                guard status == .enabled || status == .requiresApproval else {
                    message = "未能添加登录项。请从「应用程序」打开 PawPeek 后重试。"
                    return
                }
                UserDefaults.standard.set(true, forKey: "autoAttach")
                installed = true
                enabled = true
                detect()
                refresh()
            } catch {
                message = "添加登录项失败。请将 PawPeek 放入「应用程序」再试。"
                log.error("Login item: \(error.localizedDescription, privacy: .public)")
            }
        } else if let bridge {
            enabled.toggle()
            if enabled {
                refresh()
            } else {
                message = "AI 娘和数据栏已隐藏。关闭窗口不影响 Codex。"
                refreshTimer?.invalidate()
                worker.async { bridge.clear() }
            }
        } else if let client = clients.first {
            let alert = NSAlert()
            alert.messageText = desktop.text("重启客户端并接入 PawPeek？")
            alert.informativeText = desktop.text("正在运行的任务可能中断。你也可以等任务完成后再打开客户端。")
            alert.addButton(withTitle: tr("重启并接入"))
            alert.addButton(withTitle: tr("取消"))
            if alert.runModal() == .alertFirstButtonReturn { startClient(replacing: client) }
        } else {
            startClient(replacing: nil)
        }
    }

    func uninstall() {
        guard installed, !busy else { return }
        do {
            try updateLoginItem(false)
        } catch {
            message = "移除登录项失败，请在系统设置中关闭 PawPeek 后重试。"
            log.error("Login item: \(error.localizedDescription, privacy: .public)")
            return
        }
        UserDefaults.standard.set(false, forKey: "autoAttach")
        installed = false
        enabled = false
        launchCheck?.invalidate()
        refreshTimer?.invalidate()
        message = "已卸载。Codex 和本地会话数据均已保留。"
        if let bridge { worker.async { bridge.clear() } }
    }

    @objc private func didTerminate(_ note: Notification) {
        if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == desktop.identifier {
            running = !clients.isEmpty
        }
    }

    @objc private func didLaunch(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == desktop.identifier, !app.isTerminated, app.executableURL?.standardizedFileURL == executable else { return }
        running = true
        checkForNewClient()
    }

    @objc private func didActivate(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == desktop.identifier else { return }
        if app.processIdentifier == attachedPID {
            refresh()
        } else if let date = app.launchDate, (0..<5).contains(-date.timeIntervalSinceNow) {
            checkForNewClient()
        }
    }

    // During a client update the new launch can precede the old child's exit
    // notification. Give Launch Services a bounded window to retire the old PID.
    private func checkForNewClient() {
        guard installed, bridge == nil, !busy, launchCheck?.isValid != true else { return }
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        launchCheck = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self, self.installed, self.bridge == nil, !self.busy,
                  ProcessInfo.processInfo.systemUptime < deadline else { timer.invalidate(); return }
            let candidates = self.clients
            guard candidates.count == 1, let app = candidates.first,
                  Darwin.kill(app.processIdentifier, 0) == 0 else { return }
            timer.invalidate()
            self.running = true
            guard SMAppService.mainApp.status == .enabled, self.isPlainNewLaunch(app.processIdentifier) else { return }
            // Bundle caches Info.plist across an in-place update. Only a known
            // build change may bypass the relaunch loop guard.
            let build = app.bundleURL.flatMap { url -> String? in
                guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                      let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else { return nil }
                return info["CFBundleVersion"] as? String
            }
            if let last = self.lastRetry, Date().timeIntervalSince(last.time) < 15 {
                guard let build, let prior = last.build, prior != build else { return }
            }
            self.lastRetry = (Date(), build)
            self.startClient(replacing: app)
        }
    }

    private func isPlainNewLaunch(_ pid: pid_t) -> Bool {
        // launchDate can be nil. Check process age and skip URL, update and custom launches.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        let born = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
        guard (0..<5).contains(Date().timeIntervalSince1970 - born) else { return false }
        let ps = Process(), pipe = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-ww", "-p", String(pid), "-o", "command="]
        ps.standardOutput = pipe
        do { try ps.run() } catch { return false }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        let command = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .newlines)
        return ps.terminationStatus == 0 && command == executable?.path &&
            (0..<5).contains(Date().timeIntervalSince1970 - born)
    }

    private func startClient(replacing existing: NSRunningApplication?) {
        guard installed, bridge == nil, !busy else { return }
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path),
              companionFiles.values.allSatisfy({ Bundle.main.url(forResource: $0, withExtension: nil) != nil }),
              Bridge.scripts.allSatisfy({ Bundle.main.url(forResource: $0, withExtension: nil) != nil }) else {
            message = "未找到 Codex 客户端或内嵌组件"
            return
        }
        busy = true
        launchCheck?.invalidate()
        if let existing {
            let pid = existing.processIdentifier
            message = "正在等待客户端正常退出"
            guard clients.count == 1, clients.first?.processIdentifier == pid, existing.terminate() else {
                message = "请正常退出客户端后再启动"
                busy = false
                return
            }
            let deadline = Date().addingTimeInterval(60)
            Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                // AppKit's old instance can stay cached after the process has exited.
                // Signal 0 only checks whether the original PID still exists.
                if Darwin.kill(pid, 0) == -1 && errno == ESRCH {
                    t.invalidate()
                    if self.clients.contains(where: { $0.processIdentifier != pid }) {
                        self.busy = false
                        self.message = "客户端已由其他方式启动"
                    } else {
                        self.launch()
                    }
                } else if Date() > deadline {
                    t.invalidate()
                    self.busy = false
                    self.message = "客户端尚未退出"
                }
            }
        } else {
            launch()
        }
    }

    private func launch() {
        message = "正在接入 Codex"
        do {
            guard let executable, let resources = Bundle.main.resourceURL else { throw ClientError.missingResources }
            let client = try Client(app: executable)
            bridge = Bridge(client: client, desktop: desktop, home: home, resources: resources)
            busy = false
            enabled = true
            let pid = client.pid
            let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            exit.setEventHandler { [weak self] in
                while waitpid(pid, nil, WNOHANG) == -1 && errno == EINTR {}
                guard self?.attachedPID == pid else { return }
                MainActor.assumeIsolated { self?.clientClosed() }
            }
            clientExit = exit
            exit.activate()
            refresh()
        } catch {
            message = "启动失败，请检查 Codex 客户端安装位置"
            busy = false
        }
    }

    @MainActor private func clientClosed() {
        clientExit?.cancel()
        clientExit = nil
        refreshTimer?.invalidate()
        fastUntil = 0
        retryDelay = 0
        bridge = nil
        refreshing = false
        message = ""
        detect()
        guard !busy, !updates.installIfWaiting() else { return }
        checkForNewClient()
        if !installed && window?.isVisible != true { NSApp.terminate(nil) }
    }

    @MainActor func prepareForUpdate(version: String, clientPID: pid_t?) async -> Bool {
        guard !busy, attachedPID == nil || attachedPID == clientPID else { return false }
        busy = true
        defer { if relaunch == nil { busy = false } }
        var resume = false
        if let pid = attachedPID {
            // Only the child that owned the pipes at confirmation may be asked to quit.
            guard installed, let app = clients.first(where: { $0.processIdentifier == pid }),
                  app.terminate() else { return false }
            let deadline = ContinuousClock.now + .seconds(60)
            while attachedPID != nil {
                guard ContinuousClock.now < deadline else { return false }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return false }
            }
            resume = !clients.contains { $0.processIdentifier != pid }
        }
        relaunch = (version, resume)
        return true
    }

    @MainActor func cancelUpdateRelaunch() {
        guard let relaunch else { return }
        self.relaunch = nil
        busy = false
        if relaunch.resume && installed && clients.isEmpty { startClient(replacing: nil) }
    }

    func refresh() {
        guard installed, enabled, !refreshing, let bridge else { return }
        refreshTimer?.invalidate()
        refreshing = true
        let status = MainActor.assumeIsolated { updates.status }
        // Codex can override its own appearance independently of the system.
        let appearance = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        let theme: PawPeekTheme = appearance == .darkAqua ? .dark : .light
        let locale = currentLanguage
        let trigger = popupTrigger
        let companions = companionSelection
        let scale = companionScale
        let animate = live2D
        let settings = displayMeter
        let fields = settings.visible
        let styles = settings.visibleStyles
        worker.async {
            let result = try? bridge.refresh(status: status, language: locale, theme: theme, trigger: trigger, companions: companions,
                                             fields: fields, styles: styles, companionScale: scale, live2D: animate)
            let message: String
            if let count = result?.count {
                message = count == 0 ? "等待本地 Codex 对话" : "已内嵌到 {n} 个对话窗口"
            } else {
                message = "连接中断，正在重试"
            }
            DispatchQueue.main.async {
                guard self.bridge === bridge else { return }
                self.refreshing = false
                guard self.installed, self.enabled else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if result?.changed == true { self.fastUntil = now + 3 }
                self.retryDelay = result == nil ? min(8, max(1, self.retryDelay * 2)) : 0
                let active = NSWorkspace.shared.frontmostApplication?.processIdentifier == bridge.clientPID
                let downloading = self.updates.download != nil && !fields.isEmpty
                let interval = max(self.retryDelay, downloading || (active && now < self.fastUntil) ? 0.5 : (active ? 2 : 5))
                let current = locale == currentLanguage && trigger == self.popupTrigger && companions == self.companionSelection
                    && scale == self.companionScale && animate == self.live2D
                    && fields == self.displayMeter.visible && styles == self.displayMeter.visibleStyles
                let delay = current ? interval : 0
                let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak owner = self] _ in
                    owner?.refresh()
                }
                timer.tolerance = delay * 0.1
                self.refreshTimer = timer
                if let count = result?.count, self.connectedWindows != count { self.connectedWindows = count }
                if self.message != message {
                    self.message = message
                    self.log.notice("\(message, privacy: .public)")
                }
                if let tag = result?.upgrade, let current = self.updates.status, tag == current.latest, !current.busy {
                    self.showWindow()
                    self.updates.checkNow()
                }
            }
        }
    }
}

// Packaging checks must not launch the client, register login items or contact GitHub.
if CommandLine.arguments.contains("--self-check") {
    let bundle = Bundle.main
    let rigs = companionNames.filter { $0 != "GPT" && $0 != tr("豆包") } + ["Doubao", "Seed"]
    guard bundle.bundleIdentifier == "io.github.touchitvoid.pawpeek",
          languageOptions.dropFirst(2).allSatisfy({ translations[$0.code]?["语言"] != nil }),
          let dir = bundle.resourceURL,
          Bridge.scripts.allSatisfy({ bundle.url(forResource: $0, withExtension: nil) != nil }),
          let layout = try? String(contentsOf: dir.appendingPathComponent("InlineLayout.js"), encoding: .utf8),
          layout.contains("globalThis.pawPeek ="),
          let harness = try? String(contentsOf: dir.appendingPathComponent("DeepSeekHarness.js"), encoding: .utf8),
          harness.contains("function deepSeekHarness("),
          let hub = try? String(contentsOf: dir.appendingPathComponent("Antigravity.js"), encoding: .utf8),
          hub.contains("function antigravity("),
          let live = try? String(contentsOf: dir.appendingPathComponent("Live2D.js"), encoding: .utf8),
          live.contains("function liveCompanions("), live.contains("function dragonRig("), live.contains("function dragonCut("),
          rigs.allSatisfy({ live.contains("function rig\($0)(") }),
          let meter = try? String(contentsOf: dir.appendingPathComponent("Pixel.js"), encoding: .utf8),
          meter.contains("companionArt"),
          companionFiles.values.allSatisfy({ NSImage(contentsOf: dir.appendingPathComponent($0)) != nil }),
          NSImage(contentsOf: dir.appendingPathComponent("DeepSeek.png")) != nil,
          bundle.url(forResource: "PawPeek", withExtension: "icns") != nil
    else { exit(1) }
    if let repo = bundle.object(forInfoDictionaryKey: "PulseRepository") as? String, !repo.isEmpty {
        guard bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String == "https://github.com/\(repo)/releases/latest/download/appcast.xml",
              let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32,
              ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"].allSatisfy({
                  bundle.object(forInfoDictionaryKey: $0) as? Bool == true
              }) else { exit(1) }
    }
    print("PawPeek resources OK")
    exit(0)
}

// Repair a first-time login registration without taking over an active client.
if CommandLine.arguments.contains("--register-login") {
    guard UserDefaults.standard.bool(forKey: "autoAttach") else { exit(1) }
    do { try updateLoginItem(true) } catch { print(error) }
    let status = SMAppService.mainApp.status
    print("login item status", status.rawValue)
    exit(status == .enabled ? 0 : 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
private let controller = Controller()
app.delegate = controller
app.run()
