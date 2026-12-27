import Foundation

typealias Message = [String: Any]

enum ClientError: Error { case launch, disconnected, timeout, rejected, missingResources }

enum DesktopClient: String, CaseIterable {
    case codex, deepseek, antigravity

    var name: String {
        switch self {
        case .codex: return "Codex"
        case .deepseek: return "DeepSeek Harness"
        case .antigravity: return "Antigravity"
        }
    }

    var identifier: String {
        switch self {
        case .codex: return "com.openai.codex"
        case .deepseek: return "com.deepseek.harness"
        case .antigravity: return "com.google.antigravity"
        }
    }

    var bundle: Bundle? {
        let roots = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        let names = self == .codex ? ["ChatGPT", "Codex"] : [name]
        for root in roots {
            for product in names {
                if let app = Bundle(url: root.appendingPathComponent(product + ".app")), app.bundleIdentifier == identifier,
                   let binary = app.executableURL, names.contains(binary.lastPathComponent) {
                    return app
                }
            }
        }
        return nil
    }

    func text(_ key: String) -> String {
        tr(key).replacingOccurrences(of: "Codex", with: name)
    }

    // Pin the isolated world to this client's main origin, including the Hub's ephemeral port.
    func pagePrefix(_ url: String) -> String? {
        let prefix: String
        switch self {
        case .codex: prefix = "app://-/"
        case .deepseek: return url == "dsh-app://app/" ? url : nil
        case .antigravity:
            guard url.hasPrefix("http://127.0.0.1:"), let page = URLComponents(string: url),
                  page.path == "/" || page.path.hasPrefix("/c/"), let port = page.port,
                  (1...65535).contains(port) else { return nil }
            prefix = "http://127.0.0.1:\(port)/"
        }
        return url.hasPrefix(prefix) ? prefix : nil
    }
}

// Only the parent and the client it starts have access to the two pipes.
final class Client {
    let pid: pid_t
    private let commands: FileHandle
    private let replies: FileHandle
    private var buffer = Data()
    private var sequence = 0

    init(app: URL, arguments: [String] = []) throws {
        let input = Pipe(), output = Pipe()
        let source = fcntl(input.fileHandleForReading.fileDescriptor, F_DUPFD_CLOEXEC, 5)
        let sink = fcntl(output.fileHandleForWriting.fileDescriptor, F_DUPFD_CLOEXEC, 5)
        defer { close(source); close(sink) }
        var actions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        guard source >= 0, sink >= 0, posix_spawn_file_actions_init(&actions) == 0,
              posix_spawnattr_init(&attrs) == 0 else { throw ClientError.launch }
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attrs) }
        guard posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_adddup2(&actions, source, 3) == 0,
              posix_spawn_file_actions_adddup2(&actions, sink, 4) == 0 else { throw ClientError.launch }
        for fd: Int32 in 0...2 {
            guard posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_RDWR, 0) == 0 else { throw ClientError.launch }
        }
        var args = ([app.path, "--remote-debugging-pipe"] + arguments).map { strdup($0) } + [nil]
        // Don't hand the new app a stale session or the launcher's identity.
        var environment = ProcessInfo.processInfo.environment.filter { key, _ in
            !(key.hasPrefix("CODEX_") && key != "CODEX_HOME") &&
            !key.hasPrefix("BROWSER_USE_ACCESS_") && !key.hasPrefix("GIT_CONFIG_") &&
            !["__CFBundleIdentifier", "XPC_FLAGS", "XPC_SERVICE_NAME"].contains(key)
        }.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { args.forEach { free($0) }; environment.forEach { free($0) } }
        var child: pid_t = 0
        guard posix_spawn(&child, app.path, &actions, &attrs, &args, &environment) == 0 else {
            throw ClientError.launch
        }
        pid = child
        commands = input.fileHandleForWriting
        replies = output.fileHandleForReading
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
    }

    func call(_ method: String, _ params: Message = [:], session: String? = nil) throws -> Message {
        sequence += 1
        var request: Message = ["id": sequence, "method": method, "params": params]
        request["sessionId"] = session
        var encoded = try JSONSerialization.data(withJSONObject: request)
        encoded.append(0)
        try commands.write(contentsOf: encoded)
        let deadline = Date().addingTimeInterval(sequence == 1 ? 20 : 3)
        while true {
            while let end = buffer.firstIndex(of: 0) {
                let body = buffer[..<end]
                buffer.removeSubrange(...end)
                guard let message = try JSONSerialization.jsonObject(with: body) as? Message,
                      message["id"] as? Int == sequence else { continue }
                guard let result = message["result"] as? Message else { throw ClientError.rejected }
                return result
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw ClientError.timeout }
            var fd = pollfd(fd: replies.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let status = poll(&fd, 1, Int32(remaining * 1000))
            if status < 0 && errno == EINTR { continue }
            if status == 0 { throw ClientError.timeout }
            guard status > 0, buffer.count < 4 * 1024 * 1024 else { throw ClientError.disconnected }
            let bytes = replies.availableData
            guard !bytes.isEmpty else { throw ClientError.disconnected }
            buffer.append(bytes)
        }
    }
}
