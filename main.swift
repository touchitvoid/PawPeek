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
        case .antigravity: return [.cache, .sessionTokens, .contextTokens, .context, .input, .output, .turns, .compactions].contains(field)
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

final class DesktopConnection: ObservableObject, Identifiable {
    let id: DesktopClient
    let worker: DispatchQueue
    @Published var url: URL?
    @Published var running = false
    @Published var launching = false
    @Published var enabled = true
    @Published var message = ""
    @Published var connectedWindows = 0
    @Published var bridge: Bridge?
    var clientExit: DispatchSourceProcess?
    var launchCheck: Timer?
    var refreshTimer: Timer?
    var fastUntil: TimeInterval = 0
    var retryDelay: TimeInterval = 0
    var refreshing = false
    var refreshPending = false
    var lastRetry: (time: Date, build: String?)?

    init(_ desktop: DesktopClient) {
        id = desktop
        worker = DispatchQueue(label: "io.github.touchitvoid.pawpeek.client." + desktop.rawValue, qos: .utility)
    }

    var executable: URL? { id.bundle?.executableURL?.standardizedFileURL }
    var childPID: pid_t? { bridge?.ownsProcess == true ? bridge?.clientPID : nil }
    var clients: [NSRunningApplication] {
        guard let executable else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id.identifier)
            .filter { !$0.isTerminated && $0.executableURL?.standardizedFileURL == executable }
            // Launch Services can still list a reaped child when a partial update is rolled back.
            .filter { Darwin.kill($0.processIdentifier, 0) == 0 || errno != ESRCH }
    }

    func detect() {
        url = id.bundle?.bundleURL
        running = !clients.isEmpty
    }

    func hide() {
        enabled = false
        connectedWindows = 0
        refreshTimer?.invalidate()
        launchCheck?.invalidate()
        // Closing the private pipe can terminate the client, even after uninstall.
        if let bridge { worker.async { bridge.clear() } }
    }
}

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    @Published var meter = MeterSettings() {
        didSet {
            meter.save()
            if oldValue.visible != meter.visible || oldValue.visibleStyles != meter.visibleStyles { refresh() }
        }
    }
    var displayMeter: MeterSettings { displayMeter(for: desktop) }
    private func displayMeter(for desktop: DesktopClient) -> MeterSettings {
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
    // Seed has its own animation choice, independent of Doujie's shared expression slot.
    @Published var liveDisabledMask = UserDefaults.standard.integer(forKey: "liveDisabledMask") & 0xfff {
        didSet {
            guard liveDisabledMask != oldValue else { return }
            UserDefaults.standard.set(liveDisabledMask, forKey: "liveDisabledMask")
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
    let connections = DesktopClient.allCases.map(DesktopConnection.init)
    @Published private(set) var installed = UserDefaults.standard.bool(forKey: "autoAttach")
    @Published private(set) var selectedClients: Set<DesktopClient> = {
        let prefs = UserDefaults.standard
        if let saved = prefs.stringArray(forKey: "autoAttachClients") {
            return Set(saved.compactMap(DesktopClient.init(rawValue:)))
        }
        // Upgrade the previous single-client preference without opting in other apps.
        return [DesktopClient(rawValue: prefs.string(forKey: "desktopClient") ?? "") ?? .codex]
    }()
    @Published private(set) var desktop = DesktopClient(rawValue: UserDefaults.standard.string(forKey: "previewClient") ??
        UserDefaults.standard.string(forKey: "desktopClient") ?? "") ?? .codex
    @Published private(set) var busy = false
    @Published private(set) var loginReady = false
    @Published private(set) var notice = ""
    private var window: NSWindow?
    @MainActor private lazy var updates = UpdateChecker(controller: self)
    private let log = Logger(subsystem: "io.github.touchitvoid.pawpeek", category: "attachment")
    private let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex")
    private var relaunch: (version: String, resume: [DesktopClient])?

    var installedClients: Set<DesktopClient> { installed ? selectedClients : [] }
    var attachedPIDs: [DesktopClient: pid_t] {
        var result: [DesktopClient: pid_t] = [:]
        for connection in connections { result[connection.id] = connection.childPID }
        return result
    }
    var clientsIdle: Bool { connections.allSatisfy { $0.childPID == nil && !$0.launching } }
    var canRestartClients: Bool {
        connections.allSatisfy { !$0.launching && ($0.childPID == nil || installedClients.contains($0.id)) }
    }

    func selectDesktop(_ next: DesktopClient) {
        desktop = next
        UserDefaults.standard.set(next.rawValue, forKey: "previewClient")
    }

    func selectClient(_ connection: DesktopConnection, enabled: Bool) {
        guard !busy, !connection.launching, selectedClients.contains(connection.id) != enabled else { return }
        connection.message = ""
        if enabled {
            selectedClients.insert(connection.id)
            connection.enabled = true
            if !attachMonitor(connection) { refresh(connection) }
        } else {
            selectedClients.remove(connection.id)
            connection.hide()
        }
        let clients = connections.filter { selectedClients.contains($0.id) }.map { $0.id.rawValue }
        UserDefaults.standard.set(clients, forKey: "autoAttachClients")
    }

    func actionTitle(for connection: DesktopConnection) -> String {
        if connection.launching { return tr("正在处理…") }
        if connection.bridge != nil { return tr(connection.enabled ? "隐藏" : "显示") }
        if !loginReady { return tr("打开登录项设置") }
        if connection.url == nil { return tr("重新检测") }
        return tr(connection.running ? "重启并接入" : "打开")
    }

    func detail(for connection: DesktopConnection) -> String {
        if !connection.message.isEmpty {
            return connection.id.text(connection.message).replacingOccurrences(of: "{n}", with: String(connection.connectedWindows))
        }
        if connection.url == nil { return tr("未检测到客户端") }
        guard selectedClients.contains(connection.id) else { return tr("未启用") }
        guard installed else { return tr("未安装") }
        if connection.bridge != nil { return tr(connection.enabled ? "正在连接…" : "已隐藏") }
        if !loginReady { return tr("待授权") }
        return tr(connection.running ? "正在运行，尚未接入" : "下次启动时自动接入")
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
        let previous = DesktopClient(rawValue: UserDefaults.standard.string(forKey: "desktopClient") ?? "") ?? .codex
        let resumeOld = legacy ? CommandLine.arguments.contains("--resume-client") : handoff?["resume"] as? Bool == true
        let resume = (handoff?["clients"] as? [String])?.compactMap(DesktopClient.init(rawValue:)) ?? (resumeOld ? [previous] : [])
        if updated && installed {
            do { try updateLoginItem(true) }
            catch { notice = "更新后未能恢复登录项，请在系统设置中检查 PawPeek。" }
        }
        updates.start()
        if login { detect() } else { showWindow() }
        if updated { resumeClients(resume) }
    }

    private func detect() {
        loginReady = SMAppService.mainApp.status == .enabled
        for connection in connections {
            connection.detect()
            if connection.running && loginReady { attachMonitor(connection) }
        }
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
        if !installed && clientsIdle && !busy { NSApp.terminate(nil) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard clientsIdle && (!busy || relaunch != nil) else {
            window?.close()
            return .terminateCancel
        }
        if let external = connections.first(where: { $0.bridge?.ownsProcess == false }) {
            external.hide()
            external.worker.async {
                DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) }
            }
            return .terminateLater
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let relaunch {
            UserDefaults.standard.set(["version": relaunch.version, "clients": relaunch.resume.map(\.rawValue)], forKey: "updateRelaunch")
        }
    }

    func setInstalled(_ install: Bool) {
        guard !busy, install != installed, !connections.contains(where: { $0.launching }) else { return }
        notice = ""
        if install {
            guard !selectedClients.isEmpty else { return }
            guard (try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) != true else {
                notice = "请将 PawPeek 拖到「应用程序」文件夹，再从那里打开。"
                return
            }
        }
        do {
            try updateLoginItem(install)
            let status = SMAppService.mainApp.status
            guard !install || status == .enabled || status == .requiresApproval else {
                notice = "未能添加登录项。请从「应用程序」打开 PawPeek 后重试。"
                return
            }
            loginReady = status == .enabled
            installed = install
            UserDefaults.standard.set(install, forKey: "autoAttach")
            for connection in connections where selectedClients.contains(connection.id) {
                connection.message = ""
                if install {
                    connection.enabled = true
                    if !attachMonitor(connection) { refresh(connection) }
                } else {
                    connection.hide()
                }
            }
        } catch {
            notice = install ? "添加登录项失败。请将 PawPeek 放入「应用程序」再试。" : "移除登录项失败，请在系统设置中关闭 PawPeek 后重试。"
            log.error("Login item: \(error.localizedDescription, privacy: .public)")
        }
    }

    func performAction(_ connection: DesktopConnection) {
        guard installedClients.contains(connection.id), !busy, !connection.launching else { return }
        let requested = actionTitle(for: connection)
        let detected = connection.url
        connection.detect()
        loginReady = SMAppService.mainApp.status == .enabled
        notice = ""
        connection.message = ""
        guard actionTitle(for: connection) == requested else { return }
        let desktop = connection.id
        if connection.bridge != nil {
            if connection.enabled {
                connection.hide()
            } else {
                connection.enabled = true
                refresh(connection)
            }
        } else if !loginReady {
            SMAppService.openSystemSettingsLoginItems()
        } else if connection.url != nil, detected == connection.url {
            if let client = connection.clients.first {
                if attachMonitor(connection) { return }
                // Relaunching a custom AGY profile without its arguments can hide its plugins.
                if desktop == .antigravity, launchCommand(client.processIdentifier) != connection.executable?.path {
                    connection.message = "客户端已由其他方式启动"
                    return
                }
                let alert = NSAlert()
                alert.messageText = tr("重启 {client} 并接入 PawPeek？").replacingOccurrences(of: "{client}", with: desktop.name)
                alert.informativeText = desktop.text("正在运行的任务可能中断。你也可以等任务完成后再打开客户端。")
                alert.addButton(withTitle: tr("重启并接入"))
                alert.addButton(withTitle: tr("取消"))
                if alert.runModal() == .alertFirstButtonReturn { startClient(connection, replacing: client) }
            } else {
                startClient(connection, replacing: nil)
            }
        }
    }

    private func connection(for app: NSRunningApplication) -> DesktopConnection? {
        connections.first { $0.id.identifier == app.bundleIdentifier }
    }

    @objc private func didTerminate(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let connection = connection(for: app) else { return }
        connection.running = !connection.clients.isEmpty
    }

    @objc private func didLaunch(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let connection = connection(for: app), !app.isTerminated, let executable = connection.executable,
              app.executableURL?.standardizedFileURL == executable else { return }
        connection.running = true
        checkForNewClient(connection)
    }

    @objc private func didActivate(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let connection = connection(for: app) else { return }
        if app.processIdentifier == connection.bridge?.clientPID {
            refresh(connection)
        } else if let date = app.launchDate, (0..<5).contains(-date.timeIntervalSinceNow) {
            checkForNewClient(connection)
        }
    }

    // An app may relaunch for its own update before the old child's exit is delivered.
    private func checkForNewClient(_ connection: DesktopConnection) {
        guard installedClients.contains(connection.id), !busy, connection.bridge == nil,
              !connection.launching, connection.launchCheck?.isValid != true else { return }
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        connection.launchCheck = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self, self.installedClients.contains(connection.id), !self.busy, connection.bridge == nil,
                  !connection.launching, ProcessInfo.processInfo.systemUptime < deadline else { timer.invalidate(); return }
            let candidates = connection.clients
            guard candidates.count == 1, let app = candidates.first,
                  Darwin.kill(app.processIdentifier, 0) == 0 else { return }
            timer.invalidate()
            connection.running = true
            guard SMAppService.mainApp.status == .enabled, !self.attachMonitor(connection), let executable = connection.executable,
                  self.isPlainNewLaunch(app.processIdentifier, executable: executable) else { return }
            // Bundle caches Info.plist across an in-place update. Only a known
            // build change may bypass the relaunch loop guard.
            let build = app.bundleURL.flatMap { url -> String? in
                guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                      let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else { return nil }
                return info["CFBundleVersion"] as? String
            }
            if let last = connection.lastRetry, Date().timeIntervalSince(last.time) < 15 {
                guard let build, let prior = last.build, prior != build else { return }
            }
            connection.lastRetry = (Date(), build)
            self.startClient(connection, replacing: app)
        }
    }

    private func launchCommand(_ pid: pid_t) -> String? {
        let ps = Process(), pipe = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-ww", "-p", String(pid), "-o", "command="]
        ps.standardOutput = pipe
        do { try ps.run() } catch { return nil }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return ps.terminationStatus == 0 ? String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .newlines) : nil
    }

    @discardableResult private func attachMonitor(_ connection: DesktopConnection) -> Bool {
        guard connection.id == .antigravity, installedClients.contains(.antigravity), !busy,
              connection.bridge == nil, !connection.launching, SMAppService.mainApp.status == .enabled,
              let executable = connection.executable, let resources = Bundle.main.resourceURL else { return false }
        let candidates = connection.clients
        guard candidates.count == 1, let app = candidates.first, let command = launchCommand(app.processIdentifier) else { return false }
        let monitor = executable.path + " --remote-debugging-port=0"
        guard command == monitor || command == monitor + " --remote-debugging-address=127.0.0.1",
              !app.isTerminated else { return false }
        connection.launchCheck?.invalidate()
        connection.running = true
        connection.message = "正在接入 Codex"
        bind(Client(antigravityMonitorPID: app.processIdentifier), to: connection, resources: resources)
        return true
    }

    private func isPlainNewLaunch(_ pid: pid_t, executable: URL) -> Bool {
        // launchDate can be nil. Check process age and skip URL, update and custom launches.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        let born = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
        return (0..<5).contains(Date().timeIntervalSince1970 - born) && launchCommand(pid) == executable.path &&
            (0..<5).contains(Date().timeIntervalSince1970 - born)
    }

    private func startClient(_ connection: DesktopConnection, replacing existing: NSRunningApplication?) {
        guard installedClients.contains(connection.id), !busy, !connection.launching, connection.bridge == nil else { return }
        guard let executable = connection.executable, FileManager.default.isExecutableFile(atPath: executable.path),
              companionFiles.values.allSatisfy({ Bundle.main.url(forResource: $0, withExtension: nil) != nil }),
              Bridge.scripts.allSatisfy({ Bundle.main.url(forResource: $0, withExtension: nil) != nil }) else {
            connection.message = "未找到 Codex 客户端或内嵌组件"
            return
        }
        connection.launching = true
        connection.launchCheck?.invalidate()
        if let existing {
            let pid = existing.processIdentifier
            let candidates = connection.clients
            guard candidates.count == 1, candidates.first?.processIdentifier == pid, existing.terminate() else {
                launchFailed(connection, message: "请正常退出客户端后再启动")
                return
            }
            connection.message = "正在等待客户端正常退出"
            let deadline = Date().addingTimeInterval(60)
            Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                // Launch Services can still list the original instance after its PID exits.
                if Darwin.kill(pid, 0) == -1 && errno == ESRCH {
                    t.invalidate()
                    if connection.clients.contains(where: { $0.processIdentifier != pid }) {
                        self.launchFailed(connection, message: "客户端已由其他方式启动")
                    } else {
                        self.launch(connection)
                    }
                } else if Date() > deadline {
                    t.invalidate()
                    self.launchFailed(connection, message: "客户端尚未退出")
                }
            }
        } else if connection.clients.isEmpty {
            launch(connection)
        } else {
            launchFailed(connection, message: "客户端已由其他方式启动")
        }
    }

    private func launchFailed(_ connection: DesktopConnection, message: String) {
        connection.message = message
        connection.launching = false
        connection.detect()
        if clientsIdle { MainActor.assumeIsolated { _ = updates.installIfWaiting() } }
    }

    private func launch(_ connection: DesktopConnection) {
        connection.message = "正在接入 Codex"
        do {
            guard let executable = connection.executable, let resources = Bundle.main.resourceURL else { throw ClientError.missingResources }
            bind(try Client(app: executable), to: connection, resources: resources)
        } catch {
            launchFailed(connection, message: "启动失败，请检查 Codex 客户端安装位置")
        }
    }

    private func bind(_ client: Client, to connection: DesktopConnection, resources: URL) {
        let bridge = Bridge(client: client, desktop: connection.id, home: home, resources: resources)
        connection.bridge = bridge
        connection.launching = false
        connection.enabled = true
        let pid = client.pid
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self, weak connection] in
            if bridge.ownsProcess {
                while waitpid(pid, nil, WNOHANG) == -1 && errno == EINTR {}
            }
            guard let self, let connection, connection.bridge === bridge else { return }
            MainActor.assumeIsolated { self.clientClosed(connection) }
        }
        connection.clientExit = exit
        exit.activate()
        refresh(connection)
    }

    @MainActor private func clientClosed(_ connection: DesktopConnection) {
        connection.clientExit?.cancel()
        connection.clientExit = nil
        connection.refreshTimer?.invalidate()
        connection.fastUntil = 0
        connection.retryDelay = 0
        connection.bridge = nil
        connection.refreshing = false
        connection.message = ""
        connection.connectedWindows = 0
        connection.detect()
        guard !busy else { return }
        if clientsIdle && updates.installIfWaiting() { return }
        checkForNewClient(connection)
        if !installed && clientsIdle && window?.isVisible != true { NSApp.terminate(nil) }
    }

    private func resumeClients(_ desktops: [DesktopClient]) {
        for connection in connections where desktops.contains(connection.id) && connection.clients.isEmpty {
            startClient(connection, replacing: nil)
        }
    }

    @MainActor func prepareForUpdate(version: String, clientPIDs: [DesktopClient: pid_t]) async -> Bool {
        guard !busy, canRestartClients, attachedPIDs == clientPIDs else { return false }
        busy = true
        var requested: [DesktopClient] = []
        defer {
            if relaunch == nil {
                busy = false
                resumeClients(requested)
            }
        }
        // Confirm every PID before touching any client. Never close an app that replaced it.
        let targets = connections.compactMap { connection -> (DesktopClient, NSRunningApplication)? in
            guard let pid = clientPIDs[connection.id],
                  let app = connection.clients.first(where: { $0.processIdentifier == pid }) else { return nil }
            return (connection.id, app)
        }
        guard targets.count == clientPIDs.count else { return false }
        for (desktop, app) in targets {
            guard app.terminate() else { break }
            requested.append(desktop)
        }
        let deadline = ContinuousClock.now + .seconds(60)
        while requested.contains(where: { attachedPIDs[$0] != nil }) {
            guard ContinuousClock.now < deadline else { return false }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return false }
        }
        guard clientsIdle, requested.count == targets.count else { return false }
        relaunch = (version, requested)
        return true
    }

    @MainActor func cancelUpdateRelaunch() {
        guard let relaunch else { return }
        self.relaunch = nil
        busy = false
        resumeClients(relaunch.resume)
    }

    func refresh() {
        for connection in connections { refresh(connection) }
    }

    private func refresh(_ connection: DesktopConnection) {
        guard installedClients.contains(connection.id), connection.enabled, let bridge = connection.bridge else { return }
        if connection.refreshing {
            connection.refreshPending = true
            return
        }
        connection.refreshTimer?.invalidate()
        connection.refreshing = true
        connection.refreshPending = false
        let status = MainActor.assumeIsolated { updates.status }
        let appearance = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        let theme: PawPeekTheme = appearance == .darkAqua ? .dark : .light
        let locale = currentLanguage
        let trigger = popupTrigger
        let companions = companionSelection
        let scale = companionScale
        let animate = live2D
        let disabledMask = liveDisabledMask
        let settings = displayMeter(for: connection.id)
        let fields = settings.visible
        let styles = settings.visibleStyles
        connection.worker.async { [self, connection] in
            let result = try? bridge.refresh(status: status, language: locale, theme: theme, trigger: trigger, companions: companions,
                                             fields: fields, styles: styles, companionScale: scale, live2D: animate, liveDisabledMask: disabledMask)
            let message: String
            if let count = result?.count {
                message = count == 0 ? "等待对话" : "已内嵌到 {n} 个对话窗口"
            } else {
                message = "连接中断，正在重试"
            }
            DispatchQueue.main.async { [self, connection] in
                guard connection.bridge === bridge else { return }
                connection.refreshing = false
                guard self.installedClients.contains(connection.id), connection.enabled else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if result?.changed == true { connection.fastUntil = now + 3 }
                connection.retryDelay = result == nil ? min(8, max(1, connection.retryDelay * 2)) : 0
                let active = NSWorkspace.shared.frontmostApplication?.processIdentifier == bridge.clientPID
                let downloading = self.updates.download != nil && !fields.isEmpty
                let interval = max(connection.retryDelay, downloading || (active && now < connection.fastUntil) ? 0.5 : (active ? 2 : 5))
                let delay = connection.refreshPending ? 0 : interval
                let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self, weak connection] _ in
                    if let connection { self?.refresh(connection) }
                }
                timer.tolerance = delay * 0.1
                connection.refreshTimer = timer
                let count = result?.count ?? 0
                if connection.connectedWindows != count { connection.connectedWindows = count }
                if connection.message != message {
                    connection.message = message
                    self.log.notice("\(connection.id.rawValue, privacy: .public) \(message, privacy: .public)")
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
          let query = try? String(contentsOf: dir.appendingPathComponent("Antigravity.sql"), encoding: .utf8),
          query.contains("FROM conversations JOIN steps"),
          let live = try? String(contentsOf: dir.appendingPathComponent("Live2D.js"), encoding: .utf8),
          live.contains("function liveActorMask("), live.contains("function liveCompanions("),
          live.contains("function dragonRig("), live.contains("function dragonCut("),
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
