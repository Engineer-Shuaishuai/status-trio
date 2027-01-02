import AppKit
import Combine
import Sparkle
import SwiftUI

@MainActor
final class UpdaterManager: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = UpdaterManager()

    static let automaticChecksDefaultsKey = "StatusTrioAutomaticReleaseChecksEnabled"
    static let lastAutomaticCheckDefaultsKey = "StatusTrioLastAutomaticUpdateCheckDate"
    static let skippedReleaseVersionDefaultsKey = "StatusTrioSkippedReleaseVersion"
    static let automaticCheckInterval: TimeInterval = 24 * 60 * 60

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false

    let supportsGiteeUpdates = false
    let supportsAutomaticUpdates = true
    var supportsManualUpdates: Bool {
        usesGitHubReleaseUpdater || AppMetadata.developmentCodename == nil
    }
    private let usesGitHubReleaseUpdater = true
    private var gitHubCheckTask: Task<Void, Never>?
    private var automaticCheckTimer: Timer?
    private var startupAutomaticCheckTask: Task<Void, Never>?
    private var activeInstaller: InAppReleaseUpdater?
    private var activeInstallTask: Task<Void, Never>?
    private var progressWindowController: UpdateProgressWindowController?

    private lazy var userDriver: UpdateFallbackUserDriver = {
        let driver = UpdateFallbackUserDriver(hostBundle: .main, delegate: nil)
        driver.shouldSuppressUpdaterError = { [weak self] error in
            self?.updateCycle.canSuppressErrorForRetry(error) == true
        }
        return driver
    }()
    private lazy var updater = SPUUpdater(
        hostBundle: .main,
        applicationBundle: .main,
        userDriver: userDriver,
        delegate: self
    )
    private var updateCycle = UpdateCycleState()
    private var manualUpdatePresentation: ManualUpdatePresentation?

    /// Injectable full-screen probe. Tests replace it to exercise the gate
    /// without a real full-screen Space.
    var isFullScreenActive: @MainActor () -> Bool = { FullScreenActivity.isActive() }
    private var fullScreenMonitor: FullScreenActivityMonitor?
    /// Set when a scheduled check is postponed because another app owns the
    /// screen; cleared when the postponed check is finally run.
    private var didPostponeScheduledCheckForFullScreen = false

    var automaticallyChecksForUpdatesBinding: Binding<Bool> {
        Binding(
            get: { self.automaticallyChecksForUpdates },
            set: { newValue in
                if self.usesGitHubReleaseUpdater {
                    self.setAutomaticReleaseChecksEnabled(newValue)
                } else {
                    self.updater.automaticallyChecksForUpdates = newValue
                }
            }
        )
    }

    private override init() {
        super.init()

        if usesGitHubReleaseUpdater {
            canCheckForUpdates = true
            automaticallyChecksForUpdates = Self.loadAutomaticChecksEnabled()
        } else {
            updater.publisher(for: \.canCheckForUpdates)
                .assign(to: &$canCheckForUpdates)
            updater.publisher(for: \.automaticallyChecksForUpdates)
                .assign(to: &$automaticallyChecksForUpdates)
        }
    }

    func start(activationPolicy: AppActivationPolicy) {
        manualUpdatePresentation = ManualUpdatePresentation(
            activationPolicy: activationPolicy
        )
        if usesGitHubReleaseUpdater {
            canCheckForUpdates = true
            #if !DEBUG
            startFullScreenMonitor()
            configureAutomaticReleaseCheckSchedule()
            #endif
            return
        }
        guard AppMetadata.developmentCodename == nil else { return }
        #if DEBUG
        return
        #else
        do {
            try updater.start()
        } catch {
            NSAlert(error: error).applyingStatusTrioAppearance(.persisted())
                .runModal()
        }
        startFullScreenMonitor()
        #endif
    }

    func checkForUpdates(preference: UpdatePreference = .giteeFirst) {
        if usesGitHubReleaseUpdater {
            checkForReleaseUpdate(preference: preference, isAutomatic: false)
            return
        }
        guard AppMetadata.developmentCodename == nil else { return }
        #if DEBUG
        return
        #else
        guard canCheckForUpdates, updateCycle.beginManual(preference: preference) else { return }

        manualUpdatePresentation?.begin()
        updater.checkForUpdates()
        #endif
    }

    /// Defers only background (scheduled) checks while another app owns the
    /// screen; a check the user asked for must still run.
    ///
    /// Throwing aborts the check before Sparkle fetches the appcast or shows
    /// any alert. Sparkle suppresses updater errors that happen before an
    /// update was presented, so the deferral is silent. The postponed check is
    /// re-run when the full-screen session ends.
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard shouldDeferUpdateCheck(updateCheck) else {
            if updateCheck == .updatesInBackground {
                didPostponeScheduledCheckForFullScreen = false
            }
            return
        }
        didPostponeScheduledCheckForFullScreen = true
        throw Self.fullScreenPostponementError()
    }

    /// Pure decision shared by the delegate and tests.
    func shouldDeferUpdateCheck(_ updateCheck: SPUUpdateCheck) -> Bool {
        updateCheck == .updatesInBackground && isFullScreenActive()
    }

    private func startFullScreenMonitor() {
        let monitor = FullScreenActivityMonitor(
            probe: { [weak self] in self?.isFullScreenActive() ?? false }
        )
        monitor.onExitFullScreen = { [weak self] in
            self?.resumePostponedScheduledCheck()
        }
        monitor.start()
        fullScreenMonitor = monitor
    }

    private func resumePostponedScheduledCheck() {
        guard didPostponeScheduledCheckForFullScreen else { return }
        guard !isFullScreenActive() else { return }
        didPostponeScheduledCheckForFullScreen = false
        guard automaticallyChecksForUpdates, canCheckForUpdates else { return }
        if usesGitHubReleaseUpdater {
            checkForReleaseUpdate(preference: .giteeFirst, isAutomatic: true)
        } else {
            updater.checkForUpdatesInBackground()
        }
    }

    private static func fullScreenPostponementError() -> NSError {
        NSError(
            domain: "com.lingsmbp.StatusTrio.Updater",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "Update check postponed while another app is in full screen.",
            ]
        )
    }

    /// Raw appcast URL from Info.plist, before mirroring. Injectable for tests.
    var directFeedURLString: () -> String? = {
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        if !updateCycle.isActive {
            _ = updateCycle.beginAutomaticIfIdle()
        }
        return currentProxiedFeedURLString()
    }

    func currentProxiedFeedURLString() -> String? {
        guard let directURLString = directFeedURLString() else { return nil }
        return updateCycle.appcastURLString(from: directURLString)
    }

    @discardableResult
    func advanceUpdateSource(after error: Error?) -> Bool {
        let advanced = updateCycle.advanceForTest(error)
        if !advanced { updateCycle.resetForTest() }
        return advanced
    }

    func restoreInitialUpdateSource() {
        updateCycle.resetForTest()
    }

    func updater(
        _ updater: SPUUpdater,
        willDownloadUpdate item: SUAppcastItem,
        with request: NSMutableURLRequest
    ) {
        guard let fileURL = item.fileURL else { return }
        updateCycle.markDownloading()
        request.url = updateCycle.downloadURL(for: fileURL)
    }

    func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: Error?
    ) {
        updateCycle.prepareForRetryAfterFinishedCycle()
        if updateCycle.advanceAfterError(error) {
            retryUpdateCheck(updateCheck)
            return
        }

        let giteeMayLag = updateCycle.isGiteeFirstCycle && Self.isNoUpdateError(error)
        updateCycle.finish()
        manualUpdatePresentation?.end()
        if giteeMayLag {
            presentGiteeMirrorMayLagAlert()
        }
    }

    private static func isNoUpdateError(_ error: Error?) -> Bool {
        guard let nsError = error as NSError? else { return false }
        if nsError.domain == SUSparkleErrorDomain,
           nsError.code == Int(SUError.noUpdateError.rawValue) {
            return true
        }
        guard let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error else { return false }
        return isNoUpdateError(underlying)
    }

    private func presentGiteeMirrorMayLagAlert() {
        let localization = Localization()
        let alert = NSAlert()
        alert.messageText = localization.string(.settingsUpdatesGiteeLaggingTitle)
        alert.informativeText = localization.string(.settingsUpdatesGiteeLaggingMessage)
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.applyingStatusTrioAppearance(.persisted()).runModal()
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        updateCycle.markInstalling()
    }

    private func retryUpdateCheck(_ updateCheck: SPUUpdateCheck) {
        switch updateCheck {
        case .updates:
            updater.checkForUpdates()
        case .updatesInBackground:
            updater.checkForUpdatesInBackground()
        default:
            break
        }
    }

    private static func loadAutomaticChecksEnabled(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: automaticChecksDefaultsKey) == nil {
            return true
        }
        return defaults.bool(forKey: automaticChecksDefaultsKey)
    }

    private func setAutomaticReleaseChecksEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.automaticChecksDefaultsKey)
        automaticallyChecksForUpdates = enabled
        #if !DEBUG
        configureAutomaticReleaseCheckSchedule()
        #endif
    }

    private func configureAutomaticReleaseCheckSchedule() {
        automaticCheckTimer?.invalidate()
        automaticCheckTimer = nil
        startupAutomaticCheckTask?.cancel()
        startupAutomaticCheckTask = nil
        guard automaticallyChecksForUpdates else { return }

        startupAutomaticCheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self else { return }
            self.performAutomaticCheckIfDue()
        }

        let timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performAutomaticCheckIfDue()
            }
        }
        timer.tolerance = 300
        automaticCheckTimer = timer
    }

    private func performAutomaticCheckIfDue(now: Date = Date()) {
        guard automaticallyChecksForUpdates, canCheckForUpdates else { return }
        if let lastCheck = UserDefaults.standard.object(forKey: Self.lastAutomaticCheckDefaultsKey) as? Date,
           now.timeIntervalSince(lastCheck) < Self.automaticCheckInterval {
            return
        }
        if isFullScreenActive() {
            didPostponeScheduledCheckForFullScreen = true
            return
        }
        checkForReleaseUpdate(preference: .giteeFirst, isAutomatic: true)
    }

    private func checkForReleaseUpdate(preference: UpdatePreference, isAutomatic: Bool) {
        guard canCheckForUpdates, activeInstallTask == nil else { return }
        canCheckForUpdates = false
        gitHubCheckTask?.cancel()
        if !isAutomatic {
            showUpdateWindow(phase: .checking(preference: preference))
        }
        gitHubCheckTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeInstallTask == nil {
                    self.canCheckForUpdates = true
                }
                self.gitHubCheckTask = nil
            }
            let report = await GitHubReleaseUpdateChecker.checkBothChannels(
                currentVersion: AppMetadata.versionShortString,
                githubRepository: AppMetadata.forkRepositorySlug,
                giteeRepository: AppMetadata.giteeRepositorySlug
            )
            guard !Task.isCancelled else { return }
            if isAutomatic {
                if report.anySucceeded {
                    UserDefaults.standard.set(Date(), forKey: Self.lastAutomaticCheckDefaultsKey)
                }
                if let preferred = report.preferredUpdatableChannel,
                   let latestVersion = preferred.latestVersion {
                    let skipped = UserDefaults.standard.string(forKey: Self.skippedReleaseVersionDefaultsKey)
                    if skipped == latestVersion {
                        return
                    }
                    if self.isFullScreenActive() {
                        self.didPostponeScheduledCheckForFullScreen = true
                        return
                    }
                    self.presentDualChannelUpdateReport(report, isAutomatic: true)
                }
                return
            }
            self.presentDualChannelUpdateReport(report, isAutomatic: false)
        }
    }

    private func showUpdateWindow(phase: UpdateWindowPhase) {
        manualUpdatePresentation?.begin()
        if let existing = progressWindowController {
            existing.update(phase: phase)
            existing.show()
            return
        }
        let controller = UpdateProgressWindowController(
            initialPhase: phase,
            onCancelChecking: { [weak self] in
                self?.cancelCheckingAndClose()
            },
            onCancelInstalling: { [weak self] in
                self?.activeInstaller?.cancel()
                self?.activeInstallTask?.cancel()
            },
            onInstall: { [weak self] release, latestVersion, candidates in
                self?.startInAppUpdate(
                    release: release,
                    latestVersion: latestVersion,
                    candidates: candidates
                )
            },
            onSkipVersion: { [weak self] latestVersion in
                UserDefaults.standard.set(latestVersion, forKey: Self.skippedReleaseVersionDefaultsKey)
                self?.closeUpdateWindow()
            },
            onOpenURL: { url in
                NSWorkspace.shared.open(url)
            },
            onRetryViaGitee: { [weak self] in
                guard let self else { return }
                self.canCheckForUpdates = true
                self.checkForReleaseUpdate(preference: .giteeFirst, isAutomatic: false)
            },
            onClose: { [weak self] in
                self?.handleUpdateWindowClosed()
            }
        )
        progressWindowController = controller
        controller.show()
    }

    private func cancelCheckingAndClose() {
        gitHubCheckTask?.cancel()
        gitHubCheckTask = nil
        canCheckForUpdates = true
        closeUpdateWindow()
    }

    private func closeUpdateWindow() {
        progressWindowController?.close()
        progressWindowController = nil
        manualUpdatePresentation?.end()
    }

    private func handleUpdateWindowClosed() {
        gitHubCheckTask?.cancel()
        gitHubCheckTask = nil
        activeInstaller?.cancel()
        activeInstallTask?.cancel()
        activeInstaller = nil
        activeInstallTask = nil
        progressWindowController?.close()
        progressWindowController = nil
        canCheckForUpdates = true
        manualUpdatePresentation?.end()
    }

    private func presentDualChannelUpdateReport(
        _ report: DualChannelUpdateCheckReport,
        isAutomatic: Bool
    ) {
        if let preferred = report.preferredUpdatableChannel {
            showUpdateWindow(
                phase: .updateAvailable(
                    report: report,
                    selectedChannel: preferred.channel,
                    isAutomatic: isAutomatic
                )
            )
            return
        }
        if report.anySucceeded {
            showUpdateWindow(phase: .upToDate(report: report))
            return
        }
        let isChinese = Localization().resolvedLanguage.isChinese
        let details = report.channels
            .compactMap { status -> String? in
                guard let err = status.errorMessage else { return nil }
                return "\(status.channel.displayName(isChinese: isChinese))：\(err)"
            }
            .joined(separator: "\n")
        let fallbackURL = URL(string: "https://gitee.com/\(AppMetadata.giteeRepositorySlug)/releases")
            ?? URL(string: "https://github.com/\(AppMetadata.forkRepositorySlug)/releases")!
        showUpdateWindow(
            phase: .failed(
                title: isChinese ? "检查更新失败" : "Update Check Failed",
                message: details.isEmpty
                    ? (isChinese ? "Gitee 与 GitHub 均暂时无法连接，请检查网络后重试。" : "Unable to reach Gitee or GitHub.")
                    : details,
                releaseURL: fallbackURL,
                downloadURL: nil,
                canRetryViaGitee: true
            )
        )
    }

    private func startInAppUpdate(
        release: GitHubReleaseInfo,
        latestVersion: String,
        candidates: [ReleaseDownloadCandidate]
    ) {
        guard activeInstallTask == nil else { return }
        canCheckForUpdates = false
        let installer = InAppReleaseUpdater()
        activeInstaller = installer
        let initialLabel = candidates.first?.sourceLabel ?? "GitHub"
        showUpdateWindow(
            phase: .installing(
                targetVersion: latestVersion,
                stage: .downloading(sourceLabel: initialLabel, bytesWritten: 0, totalBytes: -1)
            )
        )

        activeInstallTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let staged = try await installer.prepareUpdate(
                    candidates: candidates,
                    onStageChange: { [weak self] stage in
                        Task { @MainActor [weak self] in
                            self?.progressWindowController?.update(
                                phase: .installing(targetVersion: latestVersion, stage: stage)
                            )
                        }
                    }
                )
                self.closeUpdateWindow()
                self.activeInstaller = nil
                self.activeInstallTask = nil
                AppRelauncher.replaceAndRestart(
                    stagedBundleURL: staged.stagedBundleURL,
                    stagingRootURL: staged.stagingRootURL
                )
            } catch InAppUpdateError.cancelled {
                self.cleanupInAppUpdateSession(closeWindow: true)
            } catch {
                self.cleanupInAppUpdateSession(closeWindow: false)
                self.presentInAppUpdateFailure(
                    error: error,
                    release: release,
                    fallbackDownloadURL: candidates.first?.url
                )
            }
        }
    }

    private func cleanupInAppUpdateSession(closeWindow: Bool) {
        if closeWindow {
            closeUpdateWindow()
        }
        activeInstaller = nil
        activeInstallTask = nil
        canCheckForUpdates = true
    }

    private func presentInAppUpdateFailure(
        error: Error,
        release: GitHubReleaseInfo,
        fallbackDownloadURL: URL?
    ) {
        let isChinese = Localization().resolvedLanguage.isChinese
        let detail = (error as? InAppUpdateError)?.localizedMessage(isChinese: isChinese)
            ?? error.localizedDescription
        showUpdateWindow(
            phase: .failed(
                title: isChinese ? "自动更新未完成" : "Update Could Not Be Installed",
                message: isChinese
                    ? "\(detail)\n原有应用未受影响，你可以改用浏览器下载安装包手动覆盖。"
                    : "\(detail)\nYour existing app was not modified. You can download the archive in your browser instead.",
                releaseURL: release.htmlURL,
                downloadURL: fallbackDownloadURL,
                canRetryViaGitee: false
            )
        )
    }

    private func presentGitHubReleaseError(_ error: Error, preference: UpdatePreference) {
        let isChinese = Localization().resolvedLanguage.isChinese
        let primaryReleaseURL = preference == .giteeFirst
            ? AppMetadata.giteeReleasesURL
            : AppMetadata.forkReleasesURL
        let message: String
        if case let GitHubReleaseUpdateError.rateLimited(resetDate) = error {
            var retryHint = ""
            if let resetDate {
                let formatted = resetDate.formatted(date: .omitted, time: .shortened)
                retryHint = isChinese ? "（预计 \(formatted) 后恢复）" : " (resets around \(formatted))"
            }
            message = isChinese
                ? "当前网络出口的 GitHub API 免费调用次数已用完\(retryHint)，且 Gitee 镜像暂不可用。"
                : "The GitHub API rate limit is exhausted\(retryHint) and the Gitee mirror is currently unavailable."
        } else {
            message = isChinese
                ? "无法从 GitHub / Gitee 获取最新版本信息：\(error.localizedDescription)"
                : "Could not fetch the latest release from GitHub or Gitee: \(error.localizedDescription)"
        }
        showUpdateWindow(
            phase: .failed(
                title: isChinese ? "检查更新失败" : "Update Check Failed",
                message: message,
                releaseURL: primaryReleaseURL,
                downloadURL: nil,
                canRetryViaGitee: preference != .giteeFirst
            )
        )
    }
}
