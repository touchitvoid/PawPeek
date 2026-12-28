import Foundation
import SQLite3

private final class Page {
    let session: String
    let context: Int
    let prefix: String
    var installed = false
    var lastCall: String?
    var mounted = false
    var key = ""
    var source: Session?
    var nextLookup = Date.distantPast
    let log = LogReader()
    lazy var harness = DeepSeekHarnessUsage()

    init(session: String, context: Int, prefix: String) {
        self.session = session
        self.context = context
        self.prefix = prefix
    }
}

final class Bridge {
    static let scripts = ["InlineLayout.js", "DeepSeekHarness.js", "Antigravity.js", "Sparkline.js", "Live2D.js", "Pixel.js"]
    private let client: Client
    private let desktop: DesktopClient
    var clientPID: pid_t { client.pid }
    var ownsProcess: Bool { client.ownsProcess }
    private let home: URL
    private let resources: URL
    private var script: String?
    private var hubCheck: String?
    private lazy var hubQuery = try? source(["Antigravity.sql"])
    private var retries: [String: (delay: TimeInterval, deadline: TimeInterval)] = [:]
    private var pages: [String: Page] = [:]

    init(client: Client, desktop: DesktopClient, home: URL, resources: URL) {
        self.client = client
        self.desktop = desktop
        self.home = home
        self.resources = resources
    }

    private func evaluate(_ expression: String, in page: Page) throws -> Any? {
        let scoped = "window === window.top && location.href.startsWith('\(page.prefix)') && (\(expression))"
        let parameters: Message = ["contextId": page.context, "expression": scoped, "returnByValue": true]
        let result = try client.call("Runtime.evaluate", parameters, session: page.session)
        guard result["exceptionDetails"] == nil else { throw ClientError.rejected }
        return (result["result"] as? Message)?["value"]
    }

    private func source(_ files: [String]) throws -> String {
        try files.map {
            try String(contentsOf: resources.appendingPathComponent($0), encoding: .utf8)
        }.joined(separator: "\n")
    }

    private func antigravityUsage(_ key: String) -> [String: Double]? {
        guard UUID(uuidString: key) != nil, let hubQuery else { return nil }
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/sidecar_data/usage-monitor/panel/data/trajectory_store.sqlite")
        var db, query: OpaquePointer?
        defer {
            sqlite3_finalize(query)
            sqlite3_close(db)
        }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, hubQuery, -1, &query, nil) == SQLITE_OK,
              sqlite3_bind_text(query, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
              sqlite3_step(query) == SQLITE_ROW, let text = sqlite3_column_text(query, 0) else { return nil }
        let data = Data(bytes: text, count: Int(sqlite3_column_bytes(query, 0)))
        return try? JSONDecoder().decode([String: Double?].self, from: data).compactMapValues { $0 }
    }

    private func installationScript() throws -> String {
        if let script { return script }
        let code = try source(Self.scripts)
        let art = try companionFiles.mapValues { file in
            "data:image/webp;base64," + (try Data(contentsOf: resources.appendingPathComponent(file))).base64EncodedString()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let images = String(decoding: try encoder.encode(art), as: UTF8.self)
        let locales = String(decoding: try encoder.encode(translations), as: UTF8.self)
        let script = "(() => {\n" + code + "\nconst meterLocales = \(locales);\nconst companionArt = \(images);\nreturn installPulse('\(desktop.rawValue)'); })()"
        self.script = script
        return script
    }

    private func attach(to target: String, prefix: String) throws -> Page {
        let attach = try client.call("Target.attachToTarget", ["targetId": target, "flatten": true])
        guard let session = attach["sessionId"] as? String else { throw ClientError.rejected }
        do {
            let tree = try client.call("Page.getFrameTree", session: session)
            guard let root = tree["frameTree"] as? Message, let frame = root["frame"] as? Message,
                  frame["parentId"] == nil, let url = frame["url"] as? String, url.hasPrefix(prefix), let id = frame["id"] as? String
            else { throw ClientError.rejected }
            // Only the app's main frame gets the meter. No shared page globals or Node bindings.
            let world = try client.call("Page.createIsolatedWorld", ["frameId": id, "worldName": "PawPeek"], session: session)
            guard let context = world["executionContextId"] as? Int else { throw ClientError.rejected }
            return Page(session: session, context: context, prefix: prefix)
        } catch {
            _ = try? client.call("Target.detachFromTarget", ["sessionId": session])
            throw error
        }
    }

    private func detach(_ id: String) {
        guard let page = pages.removeValue(forKey: id) else { return }
        _ = try? evaluate("globalThis.pawPeek?.dispose()", in: page)
        _ = try? client.call("Target.detachFromTarget", ["sessionId": page.session])
    }

    func clear() {
        for id in Array(pages.keys) { detach(id) }
        client.disconnectMonitor()
        retries.removeAll()
        script = nil
        hubCheck = nil
    }

    private func update(_ page: Page, status: UpdateStatus?, language: String, theme: PawPeekTheme, trigger: PopupTrigger, companions: String,
                        fields: [MeterField], styles: [String: FieldStyle], companionScale: Int, live2D: Bool, liveDisabledMask: Int, upgrade: inout String?,
                        changed: inout Bool, retry: Bool = true) throws -> Bool {
        if !page.installed {
            // A Hub window can initially be a settings page or an unrelated local preview.
            if desktop == .antigravity {
                if hubCheck == nil {
                    hubCheck = "(() => {\n" + (try source(["InlineLayout.js", "Antigravity.js"])) + "\nreturn antigravity().accepts(); })()"
                }
                guard let hubCheck, try evaluate(hubCheck, in: page) as? Bool == true else { return false }
            }
            guard try evaluate(installationScript(), in: page) as? Bool == true else { throw ClientError.rejected }
            page.installed = true
        }
        let now = Date()
        if desktop != .codex || fields.isEmpty {
            page.source = nil
            page.nextLookup = .distantPast
        } else if !page.key.isEmpty && now >= page.nextLookup {
            page.source = Session.find(key: page.key, home: home)
            page.nextLookup = now.addingTimeInterval(page.source == nil ? 1 : 5)
        }
        let usage = page.source.flatMap { try? page.log.read($0) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let key = String(decoding: try encoder.encode(page.key), as: UTF8.self)
        let data: String
        if desktop == .deepseek, !fields.isEmpty, !page.key.isEmpty {
            data = String(decoding: try encoder.encode(page.harness.read(page.key)), as: UTF8.self)
        } else if desktop == .antigravity, !fields.isEmpty {
            data = String(decoding: try encoder.encode(antigravityUsage(page.key)), as: UTF8.self)
        } else {
            data = String(decoding: try encoder.encode(usage), as: UTF8.self)
        }
        let updateJSON = String(decoding: try encoder.encode(status), as: UTF8.self)
        let fieldsJSON = String(decoding: try encoder.encode(fields), as: UTF8.self)
        let stylesJSON = String(decoding: try encoder.encode(styles), as: UTF8.self)
        let call = "globalThis.pawPeek.refresh(\(key),\(data),\(updateJSON),'\(theme.rawValue)','\(trigger.rawValue)','\(companions)',\(fieldsJSON),\(stylesJSON),\(companionScale),'\(language)',\(live2D),\(liveDisabledMask))"
        guard let state = try evaluate(call, in: page) as? Message, let current = state["key"] as? String else {
            throw ClientError.rejected
        }
        if let status, !status.busy, state["upgrade"] as? String == status.latest {
            upgrade = status.latest
        }
        let mounted = state["mounted"] as? Bool == true
        if page.lastCall != call || page.mounted != mounted || page.key != current { changed = true }
        // Keep foreground polling fast while the first reply and usage records arrive separately.
        if let usage, let start = usage.start, now.timeIntervalSince(start) < 15,
           (usage.tps == nil && fields.contains(.tps)) || (usage.firstReplyMs == nil && fields.contains(.firstReplyMs)) {
            changed = true
        }
        page.lastCall = call
        page.mounted = mounted
        if page.key != current {
            page.key = current
            page.source = nil
            page.nextLookup = .distantPast
            // Resolve the new thread immediately, bounded even during rapid navigation.
            if retry && !current.isEmpty && !fields.isEmpty {
                return try update(page, status: status, language: language, theme: theme, trigger: trigger, companions: companions,
                                  fields: fields, styles: styles, companionScale: companionScale, live2D: live2D, liveDisabledMask: liveDisabledMask,
                                  upgrade: &upgrade, changed: &changed, retry: false)
            }
            return fields.isEmpty && mounted
        }
        return mounted
    }

    func refresh(status: UpdateStatus?, language: String, theme: PawPeekTheme, trigger: PopupTrigger, companions: String,
                 fields: [MeterField], styles: [String: FieldStyle], companionScale: Int, live2D: Bool, liveDisabledMask: Int = 0) throws -> (count: Int, upgrade: String?, changed: Bool) {
        let options: Message = ["filter": [["type": "page"], ["exclude": true]]]
        let response = try client.call("Target.getTargets", options)
        guard let targets = response["targetInfos"] as? [Message] else { throw ClientError.rejected }
        var live = Set<String>()
        var changed = false
        var count = 0
        var upgrade: String?
        for target in targets {
            guard target["type"] as? String == "page", (target["subtype"] as? String ?? "").isEmpty,
                  let url = target["url"] as? String, let prefix = desktop.pagePrefix(url),
                  let id = target["targetId"] as? String else { continue }
            live.insert(id)
            if let page = pages[id], page.prefix != prefix { detach(id) }
            if let retry = retries[id], ProcessInfo.processInfo.systemUptime < retry.deadline { continue }
            do {
                let page = try pages[id] ?? attach(to: id, prefix: prefix)
                pages[id] = page
                if try update(page, status: status, language: language, theme: theme, trigger: trigger, companions: companions,
                              fields: fields, styles: styles, companionScale: companionScale, live2D: live2D, liveDisabledMask: liveDisabledMask,
                              upgrade: &upgrade, changed: &changed) { count += 1 }
                retries[id] = nil
            } catch {
                // Navigations invalidate the isolated world. Rebind only the affected window.
                detach(id)
                // Retry a navigation on the next tick, then back off persistent failures per target.
                let delay = retries[id].map { min(8, max(1, $0.delay * 2)) } ?? 0
                if delay == 0 { changed = true }
                retries[id] = (delay, ProcessInfo.processInfo.systemUptime + delay)
            }
        }
        for id in Set(pages.keys).subtracting(live) {
            detach(id)
            changed = true
        }
        for id in Set(retries.keys).subtracting(live) { retries[id] = nil }
        return (count, upgrade, changed)
    }
}
