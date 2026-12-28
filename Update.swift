import Cocoa
import Combine
import Sparkle

struct UpdateStatus: Encodable {
    let current: String
    let latest: String
    let busy: Bool
    let downloaded: UInt64?
    let total: UInt64?
}

struct UpdateDownload {
    let downloaded: UInt64
    let total: UInt64?

    init(downloaded: UInt64 = 0, total: UInt64? = nil) {
        self.downloaded = downloaded
        self.total = total.flatMap { $0 > 0 && $0 >= downloaded && $0 <= Int64.max ? $0 : nil }
    }

    var percent: Int? {
        guard let total else { return nil }
        return Int(Double(downloaded) * 100 / Double(total))
    }
}

@MainActor final class UpdateChecker: NSObject, ObservableObject, SPUUpdaterDelegate, SPUUserDriver {
    @Published private var titleKey = "检查更新"
    var title: String { tr(titleKey).replacingOccurrences(of: "{version}", with: latest ?? "") }
    @Published private(set) var busy = false
    @Published private(set) var checkingSince: Date?
    @Published private(set) var download: UpdateDownload?
    private var received: UInt64 = 0
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let available = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
    private weak var controller: Controller?
    private lazy var updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
    private var timer: Timer?
    private var startupError: Error?
    private var latest: String?
    private var pending: ((SPUUserUpdateChoice) -> Void)?
    private var afterExit = false

    init(controller: Controller) {
        self.controller = controller
    }

    var status: UpdateStatus? {
        latest.map { UpdateStatus(current: version, latest: "v" + $0, busy: busy,
                                  downloaded: download?.downloaded, total: download?.total) }
    }

    func start() {
        guard available else { return }
        do { try updater.start() }
        catch { startupError = error; return }
        probe()
        timer = Timer.scheduledTimer(withTimeInterval: 86400, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.probe() }
        }
    }

    // A probe only updates the badge. Downloading requires a manual confirmation.
    private func probe() {
        guard !busy, pending == nil, !updater.sessionInProgress else { return }
        busy = true
        updater.checkForUpdateInformation()
    }

    func checkNow() {
        guard available, !busy else { return }
        if let startupError {
            Task { await notice(tr("无法启动更新服务"), detail: startupError.localizedDescription) }
        } else if pending != nil {
            offerInstall()
        } else if updater.canCheckForUpdates {
            busy = true
            updater.checkForUpdates()
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        latest = item.versionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        latest = nil
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: Error?) {
        download = nil
        busy = false
        checkingSince = nil
        titleKey = latest == nil ? "检查更新" : "下载新版 v{version}…"
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(.init(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        checkingSince = Date()
        titleKey = "检查中…"
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        checkingSince = nil
        guard !item.isInformationOnlyUpdate, item.fileURL != nil else { reply(.dismiss); return }
        latest = item.versionString
        if state.stage == .installing {
            showReady(toInstallAndRelaunch: reply)
        } else {
            Task {
                let confirmed = await confirmDownload(version: item.versionString, downloaded: state.stage == .downloaded)
                reply(confirmed ? .install : .dismiss)
            }
        }
    }

    func showUpdateReleaseNotes(with data: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        checkingSince = nil
        latest = nil
        Task {
            await notice(tr("已是最新版本 {version}").replacingOccurrences(of: "{version}", with: version))
            acknowledgement()
        }
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        download = nil
        let failure = error as NSError
        let feedError = failure.domain == SUSparkleErrorDomain &&
            (failure.code == SUError.appcastError.rawValue ||
             (checkingSince != nil && failure.code == SUError.downloadError.rawValue))
        checkingSince = nil
        controller?.cancelUpdateRelaunch()
        Task {
            let detail = feedError
                ? tr("暂时无法获取签名更新清单。请检查网络，或等待 GitHub 发布支持 Sparkle 的版本。当前版本为 {version}。").replacingOccurrences(of: "{version}", with: version)
                : error.localizedDescription
            await notice(tr("未能完成更新"), detail: detail)
            acknowledgement()
        }
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        received = 0
        download = UpdateDownload()
        controller?.refresh()
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        guard download != nil else { return }
        // Sparkle may revise the expected length after data has already arrived.
        download = UpdateDownload(downloaded: received, total: length)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard let current = download, length > 0 else { return }
        received += length
        let next = UpdateDownload(downloaded: received, total: current.total)
        // Avoid redrawing the entire settings window for every network chunk.
        let bytesChanged = next.total == nil && (current.downloaded == 0 || received - current.downloaded >= 16 * 1024)
        if next.percent != current.percent || bytesChanged { download = next }
    }

    func showDownloadDidStartExtractingUpdate() {
        download = nil
        titleKey = "正在验证更新…"
    }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        download = nil
        pending = reply
        offerInstall()
    }

    private func offerInstall() {
        guard let controller, let latest else { return }
        busy = true
        afterExit = false
        titleKey = "重启并更新"
        Task {
            // Keep the exact processes the user saw, even if another client opens while the sheet is up.
            let clientPIDs = controller.attachedPIDs
            let clients = DesktopClient.allCases.filter { clientPIDs[$0] != nil }
            let canRestart = clients.isEmpty ? controller.clientsIdle : controller.canRestartClients
            let choice = await confirmInstall(version: latest, clients: clients, canRestart: canRestart)
            guard pending != nil else { return }
            switch choice {
            case .restart:
                await install(clientPIDs: clientPIDs)
            case .afterExit where controller.clientsIdle:
                await install(clientPIDs: [:])
            case .afterExit:
                afterExit = true
                titleKey = "等待退出"
                busy = false
            case .later:
                busy = false
            }
        }
    }

    func installIfWaiting() -> Bool {
        guard afterExit, !busy, pending != nil, controller?.clientsIdle == true else { return false }
        busy = true
        Task { await install(clientPIDs: [:]) }
        return true
    }

    private func install(clientPIDs: [DesktopClient: pid_t]) async {
        guard let controller, let latest, pending != nil else { return }
        if afterExit && !controller.clientsIdle {
            busy = false
            return
        }
        afterExit = false
        titleKey = clientPIDs.isEmpty ? "正在安装…" : "等待退出"
        guard await controller.prepareForUpdate(version: latest, clientPIDs: clientPIDs) else {
            titleKey = "重启并更新"
            await notice(tr("未能重启"), detail: tr("请正常退出已接入的客户端后再试。不会强制结束正在运行的任务。"))
            busy = false
            return
        }
        guard let reply = pending else { controller.cancelUpdateRelaunch(); return }
        pending = nil
        titleKey = "正在安装…"
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        titleKey = "正在安装…"
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        download = nil
        pending = nil
        afterExit = false
        checkingSince = nil
    }
}
