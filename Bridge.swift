import Foundation

private final class Page {
    let session: String
    let context: Int
    var lastCall: String?
    var mounted = false
    var key = ""
    var source: Session?
    var nextLookup = Date.distantPast
    let log = LogReader()

    init(session: String, context: Int) {
        self.session = session
        self.context = context
    }
}

final class Bridge {
    private let client: Client
    var clientPID: pid_t { client.pid }
    private let home: URL
    private let resources: URL
    private var script: String?
    private var retries: [String: (delay: TimeInterval, deadline: TimeInterval)] = [:]
    private var pages: [String: Page] = [:]

    init(client: Client, home: URL, resources: URL) {
        self.client = client
        self.home = home
        self.resources = resources
    }

    private func evaluate(_ expression: String, in page: Page) throws -> Any? {
        let parameters: Message = ["contextId": page.context, "expression": expression, "returnByValue": true]
        let result = try client.call("Runtime.evaluate", parameters, session: page.session)
        guard result["exceptionDetails"] == nil else { throw ClientError.rejected }
        return (result["result"] as? Message)?["value"]
    }

    private func installationScript() throws -> String {
        if let script { return script }
        let code = try ["InlineLayout.js", "Sparkline.js", "Live2D.js", "Pixel.js"].map {
            try String(contentsOf: resources.appendingPathComponent($0), encoding: .utf8)
        }.joined(separator: "\n")
        let art = try companionFiles.mapValues { file in
            "data:image/webp;base64," + (try Data(contentsOf: resources.appendingPathComponent(file))).base64EncodedString()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let images = String(decoding: try encoder.encode(art), as: UTF8.self)
        let locales = String(decoding: try encoder.encode(translations), as: UTF8.self)
        let script = "(() => {\n" + code + "\nconst meterLocales = \(locales);\nconst companionArt = \(images);\ninstallPulse(); return !!globalThis.pawPeek; })()"
        self.script = script
        return script
    }

    private func attach(to target: String) throws -> Page {
        let script = try installationScript()
        let attach = try client.call("Target.attachToTarget", ["targetId": target, "flatten": true])
        guard let session = attach["sessionId"] as? String else { throw ClientError.rejected }
        do {
            let tree = try client.call("Page.getFrameTree", session: session)
            guard let root = tree["frameTree"] as? Message, let frame = root["frame"] as? Message,
                  let url = frame["url"] as? String, url.hasPrefix("app://-/"), let id = frame["id"] as? String
            else { throw ClientError.rejected }
            // Only the app's main frame gets the meter. No shared page globals or Node bindings.
            let world = try client.call("Page.createIsolatedWorld", ["frameId": id, "worldName": "PawPeek"], session: session)
            guard let context = world["executionContextId"] as? Int else { throw ClientError.rejected }
            let page = Page(session: session, context: context)
            guard try evaluate(script, in: page) as? Bool == true else { throw ClientError.rejected }
            return page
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
        retries.removeAll()
        script = nil
    }

    private func update(_ page: Page, status: UpdateStatus?, language: String, theme: PawPeekTheme, trigger: PopupTrigger, companions: String,
                        fields: [MeterField], styles: [String: FieldStyle], companionScale: Int, live2D: Bool, upgrade: inout String?,
                        changed: inout Bool, retry: Bool = true) throws -> Bool {
        let now = Date()
        if fields.isEmpty {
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
        let data = String(decoding: try encoder.encode(usage), as: UTF8.self)
        let updateJSON = String(decoding: try encoder.encode(status), as: UTF8.self)
        let fieldsJSON = String(decoding: try encoder.encode(fields), as: UTF8.self)
        let stylesJSON = String(decoding: try encoder.encode(styles), as: UTF8.self)
        let call = "globalThis.pawPeek.refresh(\(key),\(data),\(updateJSON),'\(theme.rawValue)','\(trigger.rawValue)','\(companions)',\(fieldsJSON),\(stylesJSON),\(companionScale),'\(language)',\(live2D))"
        guard let state = try evaluate(call, in: page) as? Message, let current = state["key"] as? String else {
            throw ClientError.rejected
        }
        if let status, !status.busy, state["upgrade"] as? String == status.latest {
            upgrade = status.latest
        }
        let mounted = state["mounted"] as? Bool == true
        if page.lastCall != call || page.mounted != mounted || page.key != current { changed = true }
        page.lastCall = call
        page.mounted = mounted
        if page.key != current {
            page.key = current
            page.source = nil
            page.nextLookup = .distantPast
            // Resolve the new thread immediately, bounded even during rapid navigation.
            if retry && !current.isEmpty && !fields.isEmpty {
                return try update(page, status: status, language: language, theme: theme, trigger: trigger, companions: companions,
                                  fields: fields, styles: styles, companionScale: companionScale, live2D: live2D,
                                  upgrade: &upgrade, changed: &changed, retry: false)
            }
            return fields.isEmpty && mounted
        }
        return mounted
    }

    func refresh(status: UpdateStatus?, language: String, theme: PawPeekTheme, trigger: PopupTrigger, companions: String,
                 fields: [MeterField], styles: [String: FieldStyle], companionScale: Int, live2D: Bool) throws -> (count: Int, upgrade: String?, changed: Bool) {
        let options: Message = ["filter": [["type": "page"], ["exclude": true]]]
        let response = try client.call("Target.getTargets", options)
        guard let targets = response["targetInfos"] as? [Message] else { throw ClientError.rejected }
        var live = Set<String>()
        var changed = false
        var count = 0
        var upgrade: String?
        for target in targets {
            guard target["type"] as? String == "page", let url = target["url"] as? String,
                  url.hasPrefix("app://-/"), let id = target["targetId"] as? String else { continue }
            live.insert(id)
            if let retry = retries[id], ProcessInfo.processInfo.systemUptime < retry.deadline { continue }
            do {
                let page = try pages[id] ?? attach(to: id)
                pages[id] = page
                if try update(page, status: status, language: language, theme: theme, trigger: trigger, companions: companions,
                              fields: fields, styles: styles, companionScale: companionScale, live2D: live2D,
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
