import Cocoa
import Combine
import CoreServices
import CryptoKit

struct PublishedRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let size: Int
        let digest: String?
        let state: String
    }

    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    func update(from current: String, filename: String) throws -> Asset? {
        guard !draft, !prerelease, tag_name.hasPrefix("v") else { throw UpdateError.invalid }
        let remote = String(tag_name.dropFirst())
        let format = #"^(0|[1-9][0-9]{0,8})(\.(0|[1-9][0-9]{0,8})){2}\z"#
        guard [remote, current].allSatisfy({ $0.range(of: format, options: .regularExpression) != nil })
        else { throw UpdateError.invalid }
        guard current.compare(remote, options: .numeric) == .orderedAscending else { return nil }
        guard let asset = assets.first(where: { $0.name == filename && $0.state == "uploaded" }),
              (1...67_108_864).contains(asset.size),
              asset.digest?.range(of: #"^sha256:[a-f0-9]{64}\z"#, options: .regularExpression) != nil
        else { throw UpdateError.invalid }
        return asset
    }
}

enum UpdateError: LocalizedError {
    case unavailable, invalid, mismatch, quarantine, install, client
    var errorDescription: String? {
        switch self {
        case .unavailable: return "无法访问 GitHub 发布页，请确认网络及仓库是否已有公开正式版。"
        case .invalid: return "发布版本、安装包或校验信息不完整。"
        case .mismatch: return "安装包校验失败，已停止更新。请重新下载。"
        case .quarantine: return "无法确认安装包的 macOS 下载隔离标记，已停止更新。"
        case .install: return "无法准备自动更新。请确认 PawPeek 位于可写的「应用程序」目录后重试。"
        case .client: return "Codex 尚未正常退出，更新已暂停。请在任务结束后退出 Codex，再点击「重启并更新」。"
        }
    }
}

private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let hosts = ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"]
        let allowed = task.originalRequest?.url?.host == "github.com" && request.url?.scheme == "https" &&
            hosts.contains(request.url?.host ?? "") && request.url?.port == nil
        completionHandler(allowed ? request : nil)
    }
}

struct UpdateStatus: Encodable {
    let current: String
    let latest: String
    let busy: Bool
}

@MainActor final class UpdateChecker: ObservableObject {
    @Published private(set) var title = "检查更新"
    @Published private(set) var busy = false
    @Published private(set) var checkingSince: Date?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private let repository = Bundle.main.object(forInfoDictionaryKey: "PulseRepository") as? String ?? ""
    private let filename = "PawPeek-macOS-arm64.dmg"
    private var timer: Timer?
    private var latest: String?
    private weak var controller: Controller?
    private var pending: DownloadedUpdate?
    private var afterExit = false

    init(controller: Controller) {
        self.controller = controller
    }

    var status: UpdateStatus? {
        latest.map { UpdateStatus(current: version, latest: $0, busy: busy) }
    }

    var available: Bool {
        repository.range(of: #"^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil
    }

    func start() {
        guard available else { return }
        check(manual: false)
        timer = Timer.scheduledTimer(withTimeInterval: 86400, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check(manual: false) }
        }
    }

    func checkNow() {
        if pending != nil {
            guard !busy else { return }
            busy = true
            Task {
                defer { busy = false }
                await offerInstall()
            }
        } else {
            check(manual: true)
        }
    }

    func installIfWaiting() -> Bool {
        guard afterExit, !busy, let pending else { return false }
        afterExit = false
        busy = true
        Task {
            defer { busy = false }
            await install(pending, clientPID: nil)
        }
        return true
    }

    private func check(manual: Bool) {
        guard available, !busy, pending == nil else { return }
        busy = true
        Task {
            let session = URLSession(configuration: .ephemeral, delegate: GitHubRedirects(), delegateQueue: nil)
            defer { busy = false; session.finishTasksAndInvalidate() }
            let previous = title
            if manual {
                checkingSince = Date()
                title = "检查中…"
            }
            do {
                guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
                else { throw UpdateError.invalid }
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.setValue("PawPeek/\(version)", forHTTPHeaderField: "User-Agent")
                let (metadata, response) = try await session.data(for: request)
                checkingSince = nil
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.unavailable }
                let release = try JSONDecoder().decode(PublishedRelease.self, from: metadata)
                guard let asset = try release.update(from: version, filename: filename) else {
                    latest = nil
                    title = "检查更新"
                    if manual { await notice("已是最新版本 \(version)") }
                    return
                }
                latest = release.tag_name
                title = "下载新版 \(release.tag_name)…"
                guard manual else { return }
                let alert = NSAlert()
                alert.messageText = "下载 PawPeek \(release.tag_name)？"
                alert.informativeText = "从 GitHub 的 \(repository) 下载并校验。完成后可选择重启安装的时间。"
                alert.addButton(withTitle: "下载")
                alert.addButton(withTitle: "取消")
                guard await present(alert) == .alertFirstButtonReturn else { return }
                title = "正在下载更新…"
                guard let download = URL(string: "https://github.com/\(repository)/releases/download/\(release.tag_name)/\(filename)")
                else { throw UpdateError.invalid }
                let (temp, result) = try await session.download(from: download)
                defer { try? FileManager.default.removeItem(at: temp) }
                guard (result as? HTTPURLResponse)?.statusCode == 200,
                      try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == asset.size else { throw UpdateError.mismatch }
                let digest = try await Task.detached {
                    let data = try Data(contentsOf: temp, options: .mappedIfSafe)
                    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                }.value
                guard asset.digest == "sha256:" + digest else { throw UpdateError.mismatch }
                // Process-wide quarantine also affects locally generated files in the Codex child process.
                var properties = URLResourceValues()
                properties.quarantineProperties = [
                    kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload,
                    kLSQuarantineDataURLKey as String: download
                ]
                var package = temp
                try package.setResourceValues(properties)
                let target = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent("PawPeek-\(release.tag_name)-\(UUID().uuidString.prefix(6)).dmg")
                try FileManager.default.moveItem(at: package, to: target)
                let saved = try? target.resourceValues(forKeys: [.quarantinePropertiesKey])
                guard saved?.quarantineProperties?.isEmpty == false else {
                    try FileManager.default.removeItem(at: target)
                    throw UpdateError.quarantine
                }
                pending = DownloadedUpdate(image: target, version: String(release.tag_name.dropFirst()), digest: digest)
                await offerInstall()
            } catch {
                checkingSince = nil
                title = previous
                if manual { await notice("检查或下载更新失败", detail: error.localizedDescription) }
            }
        }
    }

    private func offerInstall() async {
        guard let pending, let controller else { return }
        let pid = controller.attachedPID
        let alert = NSAlert()
        alert.messageText = "PawPeek \(pending.version) 已下载并校验"
        let canRestart = pid == nil || controller.installed
        if pid == nil {
            alert.informativeText = "重启 PawPeek 后自动完成更新。"
        } else if canRestart {
            alert.informativeText = "立即更新会请求退出并重新打开已接入的 Codex，正在执行的任务可能中断。选择退出后更新则不会重新打开 Codex。"
        } else {
            alert.informativeText = "已卸载接入，等待你退出 Codex 后即可自动更新 PawPeek。"
        }
        if canRestart { alert.addButton(withTitle: "重启并更新") }
        if pid != nil { alert.addButton(withTitle: "退出 Codex 后更新") }
        alert.addButton(withTitle: "稍后").keyEquivalent = "\u{1b}"
        let choice = await present(alert)
        let wait = pid != nil && choice == (canRestart ? .alertSecondButtonReturn : .alertFirstButtonReturn)
        afterExit = wait && controller.attachedPID == pid
        title = afterExit ? "等待退出" : "重启并更新"
        if (canRestart && choice == .alertFirstButtonReturn) || (wait && controller.attachedPID == nil) {
            await install(pending, clientPID: pid)
        }
    }

    private func install(_ update: DownloadedUpdate, clientPID: pid_t?) async {
        guard let controller else { return }
        title = "正在安装…"
        do {
            try await controller.install(update, clientPID: clientPID)
        } catch {
            if case UpdateError.client = error {
                title = "重启并更新"
                await notice("未能重启", detail: error.localizedDescription)
                return
            }
            pending = nil
            title = "检查更新"
            await notice("未能自动安装，原应用已保留", detail: error.localizedDescription)
        }
    }

    private func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.mainWindow, window.isVisible {
            return await alert.beginSheetModal(for: window)
        }
        return alert.runModal()
    }

    private func notice(_ title: String, detail: String = "") async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        _ = await present(alert)
    }
}
