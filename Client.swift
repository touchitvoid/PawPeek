import Foundation
import Network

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

final class Client {
    let pid: pid_t
    private let pipes: (commands: FileHandle, replies: FileHandle)?
    private var monitor: NWConnection?
    var ownsProcess: Bool { pipes != nil }
    private var buffer = Data()
    private var sequence = 0

    init(antigravityMonitorPID: pid_t) {
        pid = antigravityMonitorPID
        pipes = nil
    }

    deinit { monitor?.cancel() }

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
        pipes = (input.fileHandleForWriting, output.fileHandleForReading)
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
    }

    func call(_ method: String, _ params: Message = [:], session: String? = nil) throws -> Message {
        sequence += 1
        var request: Message = ["id": sequence, "method": method, "params": params]
        request["sessionId"] = session
        var encoded = try JSONSerialization.data(withJSONObject: request)
        guard let (commands, replies) = pipes else {
            if monitor == nil {
                guard method == "Target.getTargets" else { throw ClientError.disconnected }
                monitor = try connectMonitor()
            }
            guard let monitor else { throw ClientError.disconnected }
            do { return try exchange(encoded, on: monitor) }
            catch ClientError.rejected { throw ClientError.rejected }
            catch {
                disconnectMonitor()
                throw error
            }
        }
        encoded.append(0)
        try commands.write(contentsOf: encoded)
        let deadline = Date().addingTimeInterval(sequence == 1 ? 20 : 3)
        while true {
            while let end = buffer.firstIndex(of: 0) {
                let body = buffer[..<end]
                buffer.removeSubrange(...end)
                if let result = try reply(body) { return result }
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

    private func reply(_ body: Data) throws -> Message? {
        guard let message = try JSONSerialization.jsonObject(with: body) as? Message,
              message["id"] as? Int == sequence else { return nil }
        guard let result = message["result"] as? Message else { throw ClientError.rejected }
        return result
    }

    func disconnectMonitor() {
        monitor?.cancel()
        monitor = nil
    }

    // Electron ignores a monitor launcher's port when a pipe is also supplied.
    // Only reuse the current Antigravity process's existing loopback listener.
    private func connectMonitor() throws -> NWConnection {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Antigravity/DevToolsActivePort")
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw ClientError.disconnected }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              (1...128).contains(info.st_size), let data = try handle.read(upToCount: 129),
              data.count == info.st_size else { throw ClientError.disconnected }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        let prefix = "/devtools/browser/"
        guard lines.count == 2, let port = UInt16(lines[0]), port > 1023, lines[1].hasPrefix(prefix),
              let id = UUID(uuidString: String(lines[1].dropFirst(prefix.count))),
              lines[1] == prefix + id.uuidString.lowercased(),
              let url = URL(string: "ws://127.0.0.1:\(port)\(lines[1])") else { throw ClientError.disconnected }

        let check = Process(), output = Pipe()
        check.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        check.arguments = ["-nP", "-a", "-p", String(pid), "-iTCP@127.0.0.1:\(port)", "-sTCP:LISTEN", "-Fn"]
        check.standardOutput = output
        check.standardError = FileHandle.nullDevice
        try check.run()
        let listener = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n")
        check.waitUntilExit()
        guard check.terminationStatus == 0, listener.first == "p\(pid)", listener.contains("n127.0.0.1:\(port)") else {
            throw ClientError.disconnected
        }
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = 4 * 1024 * 1024
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.preferNoProxies = true
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        let socket = NWConnection(to: .url(url), using: parameters)
        socket.start(queue: .global(qos: .utility))
        return socket
    }

    private final class Frame: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var body: Data?
    }

    private func exchange(_ request: Data, on socket: NWConnection) throws -> Message {
        let context = NWConnection.ContentContext(identifier: "command", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        socket.send(content: request, contentContext: context, isComplete: true, completion: .contentProcessed { error in
            if error != nil { socket.cancel() }
        })
        let deadline = DispatchTime.now() + 3
        while DispatchTime.now() < deadline {
            let frame = Frame()
            socket.receiveMessage { data, context, complete, error in
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                if complete, error == nil, metadata?.opcode == .text { frame.body = data }
                frame.ready.signal()
            }
            guard frame.ready.wait(timeout: deadline) == .success else { throw ClientError.timeout }
            guard let body = frame.body else { throw ClientError.disconnected }
            if let result = try reply(body) { return result }
        }
        throw ClientError.timeout
    }
}
