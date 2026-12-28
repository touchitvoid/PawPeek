import Cocoa

extension UpdateChecker {
    enum InstallChoice { case restart, afterExit, later }

    func confirmDownload(version: String, downloaded: Bool) async -> Bool {
        let alert = NSAlert()
        alert.messageText = downloaded ? tr("继续安装 PawPeek v{version}？").replacingOccurrences(of: "{version}", with: version) : tr("下载 PawPeek v{version}？").replacingOccurrences(of: "{version}", with: version)
        alert.informativeText = tr("Sparkle 会验证更新签名。完成后可选择重启安装的时间。")
        alert.addButton(withTitle: downloaded ? tr("继续") : tr("下载"))
        alert.addButton(withTitle: tr("取消"))
        return await present(alert) == .alertFirstButtonReturn
    }

    func confirmInstall(version: String, clients: [DesktopClient], canRestart: Bool) async -> InstallChoice {
        let alert = NSAlert()
        alert.messageText = tr("PawPeek {version} 已下载并校验").replacingOccurrences(of: "{version}", with: version)
        let canWait = !clients.isEmpty || !canRestart
        if clients.isEmpty {
            alert.informativeText = canRestart ? tr("重启 PawPeek 后自动完成更新。") : tr("客户端正在启动。可等所有客户端退出后再更新。")
        } else {
            alert.informativeText = canRestart
                ? tr("立即更新会重启以下客户端，可能中断正在运行的任务。选择「全部退出后更新」则不会自动重新打开客户端。")
                : tr("以下客户端仍与 PawPeek 保持连接。请正常退出这些客户端，PawPeek 会在全部退出后更新。")
            alert.informativeText += "\n\n" + clients.map { "• " + $0.name }.joined(separator: "\n") + "\n"
        }
        alert.informativeText += tr("\n选择「稍后」可再次打开此提示，退出 PawPeek 时也可能完成安装。")
        if canRestart { alert.addButton(withTitle: tr("重启并更新")) }
        if canWait { alert.addButton(withTitle: tr("全部退出后更新")) }
        alert.addButton(withTitle: tr("稍后")).keyEquivalent = "\u{1b}"
        let choice = await present(alert)
        if canRestart && choice == .alertFirstButtonReturn { return .restart }
        if canWait && choice == (canRestart ? .alertSecondButtonReturn : .alertFirstButtonReturn) { return .afterExit }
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
