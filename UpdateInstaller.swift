import Cocoa
import CryptoKit

struct DownloadedUpdate {
    let image: URL
    let version: String
    let digest: String

    func prepare() throws -> StagedUpdate {
        let files = FileManager.default
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", files.isWritableFile(atPath: app.deletingLastPathComponent().path),
              try app.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == false else {
            throw UpdateError.install
        }
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: work) }
        // A deferred download may have been replaced since the original verification.
        let copy = work.appendingPathComponent("update.dmg")
        let values = try image.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .quarantinePropertiesKey])
        guard values.isRegularFile == true, (1...67_108_864).contains(values.fileSize ?? 0) else { throw UpdateError.invalid }
        guard let quarantine = values.quarantineProperties, !quarantine.isEmpty else { throw UpdateError.quarantine }
        try files.copyItem(at: image, to: copy)
        guard try copy.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              try SHA256.hash(data: Data(contentsOf: copy, options: .mappedIfSafe)).map({ String(format: "%02x", $0) }).joined() == digest
        else { throw UpdateError.mismatch }

        let mount = work.appendingPathComponent("volume", isDirectory: true)
        try files.createDirectory(at: mount, withIntermediateDirectories: false)
        try run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, copy.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path]) }
        let source = mount.appendingPathComponent("PawPeek.app", isDirectory: true)
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw UpdateError.invalid }

        let staged = StagedUpdate(id: UUID())
        try files.createDirectory(at: staged.directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            var candidate = staged.app
            try files.copyItem(at: source, to: candidate)
            var properties = URLResourceValues()
            properties.quarantineProperties = quarantine
            try candidate.setResourceValues(properties)
            guard try staged.app.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false
            else { throw UpdateError.quarantine }
            do { try run("/usr/bin/codesign", ["--verify", "--strict", candidate.path]) }
            catch { throw UpdateError.invalid }
            guard let bundle = Bundle(url: candidate), bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
                  bundle.executableURL?.lastPathComponent == "PawPeek",
                  bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
                  bundle.object(forInfoDictionaryKey: "PulseRepository") as? String == Bundle.main.object(forInfoDictionaryKey: "PulseRepository") as? String
            else { throw UpdateError.invalid }
            return staged
        } catch {
            staged.discard()
            throw error
        }
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw UpdateError.install }
    }
}

struct StagedUpdate {
    let id: UUID
    private let installed = Bundle.main.bundleURL
    var directory: URL {
        installed.deletingLastPathComponent().appendingPathComponent(".PawPeek-\(id.uuidString)", isDirectory: true)
    }
    var app: URL { directory.appendingPathComponent("PawPeek.app", isDirectory: true) }

    func discard() { try? FileManager.default.removeItem(at: directory) }

    func handoff(resume: Bool) throws {
        let helper = Process(), ready = Pipe()
        helper.executableURL = Bundle.main.executableURL
        helper.arguments = ["--finish-update", id.uuidString, resume ? "resume" : "idle"]
        helper.standardOutput = ready
        try helper.run()
        var fd = pollfd(fd: ready.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&fd, 1, 5000) == 1, try ready.fileHandleForReading.read(upToCount: 1) == Data([1]) else {
            throw UpdateError.install
        }
    }

    // Only a child of the running app may finish a handoff. No destination
    // path or executable is accepted from the command line.
    static func finish() -> Never {
        let args = CommandLine.arguments, parent = getppid()
        var path = [CChar](repeating: 0, count: 4096)
        guard args.count == 4, let id = UUID(uuidString: args[2]), parent > 1,
              proc_pidpath(parent, &path, UInt32(path.count)) > 0,
              String(cString: path) == Bundle.main.executableURL?.path else { exit(1) }
        let staged = StagedUpdate(id: id)
        func fileID(_ url: URL) -> UInt64? {
            try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? UInt64
        }
        guard let original = fileID(staged.installed), let replacement = fileID(staged.app) else { exit(1) }
        FileHandle.standardOutput.write(Data([1]))
        let deadline = ContinuousClock.now + .seconds(30)
        while getppid() == parent && ContinuousClock.now < deadline { usleep(100_000) }
        guard fileID(staged.app) == replacement else { exit(1) }
        guard getppid() != parent, fileID(staged.installed) == original else {
            staged.discard()
            exit(1)
        }

        Task { @MainActor in
            await staged.replace(resume: args[3] == "resume")
            exit(0)
        }
        RunLoop.main.run()
        exit(1)
    }

    @MainActor private func replace(resume: Bool) async {
        let config = NSWorkspace.OpenConfiguration()
        config.allowsRunningApplicationSubstitution = false
        config.arguments = ["--after-update"] + (resume ? ["--resume-client"] : [])
        func launch() async -> Bool {
            guard let process = try? await NSWorkspace.shared.openApplication(at: installed, configuration: config)
            else { return false }
            return process.processIdentifier != getpid() && !process.isTerminated
        }

        // The previous app stays at the staging path until Launch Services
        // accepts the replacement, including the normal Gatekeeper checks.
        let swapped = renamex_np(installed.path, app.path, UInt32(RENAME_SWAP)) == 0
        if swapped, await launch() {
            discard()
            return
        }
        let restored = !swapped || renamex_np(installed.path, app.path, UInt32(RENAME_SWAP)) == 0
        if restored {
            discard()
            _ = await launch()
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        let alert = NSAlert()
        alert.messageText = "PawPeek 更新未完成"
        alert.informativeText = restored ? "已保留旧版。请检查系统提示，或使用下载目录中的安装包手动安装。" : "旧版保留在 \(app.path)"
        alert.runModal()
    }
}
