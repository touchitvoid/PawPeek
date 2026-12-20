import Cocoa
import ServiceManagement
import OSLog

private func updateLoginItem(_ enabled: Bool) throws {
    let service = SMAppService.mainApp
    let status = service.status
    if enabled && (status == .notRegistered || status == .notFound) { try service.register() }
    if !enabled && (status == .enabled || status == .requiresApproval) { try service.unregister() }
}

private final class Controller: NSObject, NSApplicationDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let state = NSMenuItem(title: "PawPeek · 正在启动", action: nil, keyEquivalent: "")
    private let start = NSMenuItem(title: "重启 ChatGPT 并接入", action: #selector(connect), keyEquivalent: "")
    private let toggle = NSMenuItem(title: "在输入框上方显示用量", action: #selector(toggleMeter), keyEquivalent: "")
    private let automatic = NSMenuItem(title: "从 Dock 启动时自动接入", action: #selector(toggleAutomatic), keyEquivalent: "")
    private var updates: UpdateMenu?
    private let loginNote = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let quit = NSMenuItem(title: "退出 PawPeek", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    private let worker = DispatchQueue(label: "io.github.touchitvoid.pawpeek.client", qos: .userInitiated)
    private let log = Logger(subsystem: "io.github.touchitvoid.pawpeek", category: "attachment")
    private var executable: URL? {
        let roots = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        for root in roots {
            for name in ["ChatGPT.app", "Codex.app"] {
                if let app = Bundle(url: root.appendingPathComponent(name)), app.bundleIdentifier == "com.openai.codex",
                   let binary = app.executableURL, ["ChatGPT", "Codex"].contains(binary.lastPathComponent) {
                    return binary.standardizedFileURL
                }
            }
        }
        return nil
    }
    private let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex")
    private var bridge: Bridge?
    private var timer: Timer?
    private var refreshing = false
    private var enabled = true
    private var lastRetry = Date.distantPast

    private var clients: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
            .filter { !$0.isTerminated && $0.executableURL?.standardizedFileURL == executable }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        status.button?.image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "趴趴喵 · PawPeek")
        status.button?.toolTip = "PawPeek · 内嵌状态条"
        let menu = NSMenu()
        menu.addItem(state)
        menu.addItem(start)
        toggle.state = .on
        toggle.isHidden = true
        menu.addItem(toggle)
        menu.addItem(automatic)
        menu.addItem(loginNote)
        menu.addItem(.separator())
        updates = UpdateMenu()
        updates?.add(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "TPS 为本轮平均输出速度，含推理及工具等待", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "已用 Token 为当前会话累计输入和输出，缓存计入输入", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "缓存、上下文、↑ 输入按最近一次请求统计", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "上下文剩余超过 30% 为绿，10%–30% 为黄，低于 10% 为红", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "↓ 输出按本轮统计", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(quit)
        status.menu = menu
        automatic.state = UserDefaults.standard.bool(forKey: "autoAttach") ? .on : .off
        loginNote.isHidden = true
        if CommandLine.arguments.contains("--enable-auto") { setAutomatic(true) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didLaunch(_:)),
            name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            standby()
            return
        }
        if clients.isEmpty || CommandLine.arguments.contains("--switch") {
            connect()
        } else {
            state.title = "ChatGPT 已运行，需重启以接入"
            status.button?.performClick(nil)
        }
    }

    @objc private func toggleAutomatic() {
        setAutomatic(automatic.state != .on)
        if bridge == nil && !start.isHidden { standby() }
    }

    private func setAutomatic(_ value: Bool) {
        automatic.state = value ? .on : .off
        UserDefaults.standard.set(value, forKey: "autoAttach")
        do {
            try updateLoginItem(value)
        } catch {
            log.error("Unable to change the login item: \(error.localizedDescription, privacy: .public)")
        }
        let registered = SMAppService.mainApp.status == .enabled
        loginNote.isHidden = registered == value
        loginNote.title = value ? "本次登录已启用，请在系统登录项中允许下次自启" : "请在系统登录项中关闭 PawPeek"
        log.notice("Auto attach: \(value, privacy: .public), login item: \(registered, privacy: .public)")
    }

    private func standby() {
        start.isHidden = false
        let running = !clients.isEmpty
        start.title = running ? "重启 ChatGPT 并接入" : "打开 ChatGPT 并接入"
        state.title = running ? "ChatGPT 已运行，需手动接入" : "等待打开 ChatGPT"
        status.button?.toolTip = "PawPeek · " + state.title
    }

    @objc private func didLaunch(_ note: Notification) {
        guard automatic.state == .on, bridge == nil, !start.isHidden,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.openai.codex", app.executableURL?.standardizedFileURL == executable,
              !app.isTerminated, clients.count == 1 else { return }
        guard Date().timeIntervalSince(lastRetry) >= 15, isPlainNewLaunch(app.processIdentifier) else {
            standby()
            return
        }
        lastRetry = Date()
        startClient(replacing: app)
    }

    private func isPlainNewLaunch(_ pid: pid_t) -> Bool {
        // launchDate can be nil. Check process age and skip URL, update and custom launches.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        let born = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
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

    @objc private func connect() {
        startClient(replacing: clients.first)
    }

    private func startClient(replacing existing: NSRunningApplication?) {
        guard bridge == nil && !start.isHidden else { return }
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path),
              Bundle.main.url(forResource: "Pixel", withExtension: "js") != nil,
              Bundle.main.url(forResource: "InlineLayout", withExtension: "js") != nil else {
            state.title = "未找到 Codex 客户端或内嵌组件"
            return
        }
        start.isHidden = true
        if let existing {
            let pid = existing.processIdentifier
            state.title = "正在等待 ChatGPT 正常退出"
            guard clients.count == 1, clients.first?.processIdentifier == pid, existing.terminate() else {
                state.title = "请正常退出 ChatGPT 后再启动"
                start.isHidden = false
                return
            }
            let deadline = Date().addingTimeInterval(60)
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                // AppKit's old instance can stay cached after the process has exited.
                // Signal 0 only checks whether the original PID still exists.
                if Darwin.kill(pid, 0) == -1 && errno == ESRCH {
                    t.invalidate()
                    if self.clients.contains(where: { $0.processIdentifier != pid }) {
                        self.start.isHidden = false
                        self.state.title = "ChatGPT 已由其他方式启动"
                    } else {
                        self.launch()
                    }
                } else if Date() > deadline {
                    t.invalidate()
                    self.start.isHidden = false
                    self.state.title = "ChatGPT 尚未退出"
                }
            }
        } else {
            launch()
        }
    }

    private func launch() {
        state.title = "正在接入 Codex"
        do {
            guard let executable, let resources = Bundle.main.resourceURL else { throw ClientError.missingResources }
            let client = try Client(app: executable)
            bridge = Bridge(client: client, home: home, resources: resources)
            toggle.isHidden = false
            // Keep the private pipe alive for the lifetime of the client.
            quit.title = "关闭 ChatGPT 后可退出 PawPeek"
            quit.action = nil
            quit.keyEquivalent = ""
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
                var code: Int32 = 0
                if waitpid(client.pid, &code, WNOHANG) == client.pid {
                    t.invalidate()
                    self?.clientClosed()
                    return
                }
                self?.refresh()
            }
            refresh()
        } catch {
            state.title = "启动失败，请检查 Codex 客户端安装位置"
            start.isHidden = false
        }
    }

    private func clientClosed() {
        bridge = nil
        timer = nil
        refreshing = false
        guard automatic.state == .on else { NSApp.terminate(nil); return }
        toggle.isHidden = true
        quit.title = "退出 PawPeek"
        quit.action = #selector(NSApplication.terminate(_:))
        quit.keyEquivalent = "q"
        standby()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let bridge, enabled {
            worker.async { bridge.clear() }
        } else if clients.isEmpty && bridge == nil {
            connect()
        } else {
            status.button?.performClick(nil)
        }
        return false
    }

    @objc private func toggleMeter() {
        enabled.toggle()
        toggle.state = enabled ? .on : .off
        if enabled {
            refresh()
        } else if let bridge {
            state.title = "已暂停显示"
            status.button?.toolTip = "PawPeek · 已暂停显示"
            worker.async { bridge.clear() }
        }
    }

    private func refresh() {
        guard enabled, !refreshing, let bridge else { return }
        refreshing = true
        worker.async {
            let message: String
            if let count = try? bridge.refresh() {
                message = count == 0 ? "等待本地 Codex 对话" : "已内嵌到 \(count) 个对话窗口"
            } else {
                message = "连接中断，正在重试"
            }
            DispatchQueue.main.async {
                guard self.bridge === bridge else { return }
                self.refreshing = false
                if self.enabled && self.state.title != message {
                    self.state.title = message
                    self.status.button?.toolTip = "PawPeek · " + message
                    self.log.notice("\(message, privacy: .public)")
                }
            }
        }
    }
}

// Packaging checks must not launch the client, register login items or contact GitHub.
if CommandLine.arguments.contains("--self-check") {
    let bundle = Bundle.main
    guard bundle.bundleIdentifier == "io.github.touchitvoid.pawpeek",
          let dir = bundle.resourceURL,
          let layout = try? String(contentsOf: dir.appendingPathComponent("InlineLayout.js"), encoding: .utf8),
          layout.contains("globalThis.pawPeek ="),
          let meter = try? String(contentsOf: dir.appendingPathComponent("Pixel.js"), encoding: .utf8),
          meter.contains("data:image/webp;base64,"),
          bundle.url(forResource: "PawPeek", withExtension: "icns") != nil
    else { exit(1) }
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
