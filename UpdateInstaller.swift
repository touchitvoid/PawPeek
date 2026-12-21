import Cocoa

extension UpdateChecker {
    enum InstallChoice { case restart, afterExit, later }

    func confirmDownload(version: String, downloaded: Bool) async -> Bool {
        let alert = NSAlert()
        alert.messageText = downloaded ? "继续安装 PawPeek v\(version)？" : "下载 PawPeek v\(version)？"
        alert.informativeText = "Sparkle 会验证更新签名。完成后可选择重启安装的时间。"
        alert.addButton(withTitle: downloaded ? "继续" : "下载")
        alert.addButton(withTitle: "取消")
        return await present(alert) == .alertFirstButtonReturn
    }

    func confirmInstall(version: String, connected: Bool, installed: Bool) async -> InstallChoice {
        let alert = NSAlert()
        alert.messageText = "PawPeek \(version) 已下载并校验"
        let canRestart = !connected || installed
        if !connected {
            alert.informativeText = "重启 PawPeek 后自动完成更新。"
        } else if canRestart {
            alert.informativeText = "立即更新会请求退出并重新打开已接入的 Codex，正在执行的任务可能中断。选择退出后更新则不会重新打开 Codex。"
        } else {
            alert.informativeText = "已卸载接入，等待你退出 Codex 后即可自动更新 PawPeek。"
        }
        alert.informativeText += "\n选择「稍后」可再次打开此提示，退出 PawPeek 时也可能完成安装。"
        if canRestart { alert.addButton(withTitle: "重启并更新") }
        if connected { alert.addButton(withTitle: "退出 Codex 后更新") }
        alert.addButton(withTitle: "稍后").keyEquivalent = "\u{1b}"
        let choice = await present(alert)
        if canRestart && choice == .alertFirstButtonReturn { return .restart }
        if connected && choice == (canRestart ? .alertSecondButtonReturn : .alertFirstButtonReturn) { return .afterExit }
        return .later
    }

    private func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.mainWindow, window.isVisible {
            return await alert.beginSheetModal(for: window)
        }
        return alert.runModal()
    }

    func notice(_ title: String, detail: String = "") async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        _ = await present(alert)
    }
}
