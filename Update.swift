import Cocoa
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

private enum UpdateError: LocalizedError {
    case unavailable, invalid, mismatch
    var errorDescription: String? {
        switch self {
        case .unavailable: return "无法访问 GitHub 发布页，请确认网络及仓库是否已有公开正式版。"
        case .invalid: return "发布版本、安装包或校验信息不完整。"
        case .mismatch: return "安装包校验失败，下载已丢弃。"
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

@MainActor final class UpdateMenu: NSObject {
    private let item = NSMenuItem(title: "检查更新…", action: #selector(checkNow), keyEquivalent: "")
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private let repository = Bundle.main.object(forInfoDictionaryKey: "PulseRepository") as? String ?? ""
    private let filename = "PawPeek-macOS-arm64.dmg"
    private var busy = false
    private var timer: Timer?

    func add(to menu: NSMenu) {
        menu.addItem(withTitle: "趴趴喵 · PawPeek \(version)", action: nil, keyEquivalent: "")
        guard repository.range(of: #"^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil else {
            menu.addItem(withTitle: "未配置更新仓库", action: nil, keyEquivalent: "")
            return
        }
        item.target = self
        menu.addItem(item)
        check(manual: false)
        timer = Timer.scheduledTimer(withTimeInterval: 86400, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check(manual: false) }
        }
    }

    @objc private func checkNow() { check(manual: true) }

    private func check(manual: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            let session = URLSession(configuration: .ephemeral, delegate: GitHubRedirects(), delegateQueue: nil)
            defer { busy = false; session.finishTasksAndInvalidate() }
            let previous = item.title
            if manual { item.title = "正在检查更新…" }
            do {
                guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
                else { throw UpdateError.invalid }
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.setValue("PawPeek/\(version)", forHTTPHeaderField: "User-Agent")
                let (metadata, response) = try await session.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.unavailable }
                let release = try JSONDecoder().decode(PublishedRelease.self, from: metadata)
                guard let asset = try release.update(from: version, filename: filename) else {
                    item.title = "检查更新…"
                    if manual { notice("已是最新版本 \(version)") }
                    return
                }
                item.title = "下载新版 \(release.tag_name)…"
                guard manual else { return }
                let alert = NSAlert()
                alert.messageText = "下载 PawPeek \(release.tag_name)？"
                alert.informativeText = "从 GitHub 的 \(repository) 下载并校验。关闭客户端后再打开 DMG，拖动替换原应用。"
                alert.addButton(withTitle: "下载")
                alert.addButton(withTitle: "取消")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                item.title = "正在下载更新…"
                guard let download = URL(string: "https://github.com/\(repository)/releases/download/\(release.tag_name)/\(filename)")
                else { throw UpdateError.invalid }
                let (temp, result) = try await session.download(from: download)
                defer { try? FileManager.default.removeItem(at: temp) }
                guard (result as? HTTPURLResponse)?.statusCode == 200,
                      try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == asset.size else { throw UpdateError.mismatch }
                let data = try Data(contentsOf: temp, options: .mappedIfSafe)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard asset.digest == "sha256:" + digest else { throw UpdateError.mismatch }
                let target = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent("PawPeek-\(release.tag_name)-\(UUID().uuidString.prefix(6)).dmg")
                try FileManager.default.moveItem(at: temp, to: target)
                item.title = "检查更新…"
                NSWorkspace.shared.activateFileViewerSelecting([target])
            } catch {
                item.title = previous
                if manual { notice("检查或下载更新失败", detail: error.localizedDescription) }
            }
        }
    }

    private func notice(_ title: String, detail: String = "") {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
