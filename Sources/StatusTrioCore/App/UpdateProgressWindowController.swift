import AppKit
import SwiftUI

enum UpdateWindowPhase {
    case checking(preference: UpdatePreference)
    case updateAvailable(
        report: DualChannelUpdateCheckReport,
        selectedChannel: ReleaseUpdateChannel,
        isAutomatic: Bool
    )
    case upToDate(
        report: DualChannelUpdateCheckReport
    )
    case installing(targetVersion: String, stage: InAppUpdateStage)
    case failed(
        title: String,
        message: String,
        releaseURL: URL,
        downloadURL: URL?,
        canRetryViaGitee: Bool
    )
}

@MainActor
final class UpdateProgressState: ObservableObject {
    @Published var phase: UpdateWindowPhase

    init(initialPhase: UpdateWindowPhase) {
        self.phase = initialPhase
    }

    var canCancelInstalling: Bool {
        if case .installing(_, .installing) = phase {
            return false
        }
        return true
    }

    func fractionCompleted(for stage: InAppUpdateStage) -> Double? {
        guard case let .downloading(_, bytesWritten, totalBytes) = stage, totalBytes > 0 else {
            return nil
        }
        return min(max(Double(bytesWritten) / Double(totalBytes), 0), 1)
    }

    func statusText(for stage: InAppUpdateStage, isChinese: Bool) -> String {
        switch stage {
        case let .downloading(sourceLabel, bytesWritten, totalBytes):
            let written = ByteCountFormatter.string(fromByteCount: bytesWritten, countStyle: .file)
            if totalBytes > 0 {
                let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                let percent = Int((Double(bytesWritten) / Double(totalBytes) * 100).rounded())
                return isChinese
                    ? "正在从 \(sourceLabel) 下载安装包… \(written) / \(total) (\(percent)%)"
                    : "Downloading from \(sourceLabel)… \(written) / \(total) (\(percent)%)"
            }
            return isChinese
                ? "正在从 \(sourceLabel) 下载安装包… \(written)"
                : "Downloading from \(sourceLabel)… \(written)"
        case .extracting:
            return isChinese ? "正在解压安装包…" : "Extracting update package…"
        case .verifying:
            return isChinese ? "正在校验安装包与代码签名…" : "Verifying package and code signature…"
        case .installing:
            return isChinese ? "正在安装并准备重启…" : "Installing update and relaunching…"
        }
    }
}

private struct UpdateWindowContentView: View {
    @ObservedObject var state: UpdateProgressState
    let isChinese: Bool
    let onCancelChecking: () -> Void
    let onCancelInstalling: () -> Void
    let onInstall: (GitHubReleaseInfo, String, [ReleaseDownloadCandidate]) -> Void
    let onSkipVersion: (String) -> Void
    let onOpenURL: (URL) -> Void
    let onRetryViaGitee: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch state.phase {
            case .checking:
                header(
                    title: isChinese ? "正在检查更新…" : "Checking for Updates…",
                    subtitle: isChinese
                        ? "正在同时检查 Gitee 镜像（优先）与 GitHub 最新版本"
                        : "Checking Gitee mirror (preferred) and GitHub releases"
                )
                ProgressView()
                    .progressViewStyle(.linear)
                HStack {
                    Spacer()
                    Button(isChinese ? "取消" : "Cancel", action: onCancelChecking)
                }

            case let .updateAvailable(report, selectedChannel, isAutomatic):
                let activeStatus = report.status(for: selectedChannel) ?? report.preferredUpdatableChannel
                let targetVersion = activeStatus?.latestVersion ?? report.highestKnownVersion ?? report.currentVersion
                let activeRelease = activeStatus?.release
                let sourceName = (activeStatus?.channel ?? selectedChannel).displayName(isChinese: isChinese)
                let candidates = activeStatus?.downloadCandidates ?? []
                header(
                    title: isChinese ? "发现新版本 v\(targetVersion)" : "New Version Available (v\(targetVersion))",
                    subtitle: isChinese
                        ? "当前 v\(report.currentVersion) → 最新 v\(targetVersion) · 当前通道：\(sourceName)"
                        : "Current v\(report.currentVersion) → Latest v\(targetVersion) · Channel: \(sourceName)"
                )
                channelSelector(
                    report: report,
                    selectedChannel: activeStatus?.channel ?? selectedChannel,
                    isAutomatic: isAutomatic
                )
                if let notes = GitHubReleaseUpdateChecker.summarizedNotes(activeRelease?.body, maxLines: 16) {
                    ReleaseNotesCard(notes: notes)
                }
                HStack(spacing: 8) {
                    if isAutomatic {
                        Button(isChinese ? "跳过此版本" : "Skip This Version") {
                            onSkipVersion(targetVersion)
                        }
                    } else if let release = activeRelease {
                        Button(isChinese ? "查看发布页" : "View Release") {
                            onOpenURL(release.htmlURL)
                        }
                    }
                    Spacer()
                    Button(isChinese ? "稍后" : "Later", action: onClose)
                    if let release = activeRelease, !candidates.isEmpty {
                        Button(isChinese ? "立即更新" : "Install Update") {
                            onInstall(release, targetVersion, candidates)
                        }
                        .buttonStyle(.borderedProminent)
                    } else if let release = activeRelease {
                        Button(isChinese ? "打开发布页" : "Open Release Page") {
                            onOpenURL(release.htmlURL)
                            onClose()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

            case let .upToDate(report):
                let latest = report.highestKnownVersion ?? report.currentVersion
                header(
                    title: isChinese ? "当前已是最新版本" : "You’re Up to Date",
                    subtitle: isChinese
                        ? "当前版本 v\(report.currentVersion) 已是最新（最高线上版本：v\(latest)）。"
                        : "Version v\(report.currentVersion) is up to date (latest online: v\(latest))."
                )
                channelStatusSummary(report: report)
                HStack {
                    Spacer()
                    Button(isChinese ? "确定" : "OK", action: onClose)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }

            case let .installing(targetVersion, stage):
                header(
                    title: isChinese
                        ? "正在更新 \(AppMetadata.name) 到 v\(targetVersion)"
                        : "Updating \(AppMetadata.name) to v\(targetVersion)",
                    subtitle: state.statusText(for: stage, isChinese: isChinese)
                )
                if let fraction = state.fractionCompleted(for: stage) {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
                HStack {
                    Spacer()
                    Button(isChinese ? "取消" : "Cancel", action: onCancelInstalling)
                        .disabled(!state.canCancelInstalling)
                }

            case let .failed(title, message, releaseURL, downloadURL, canRetryViaGitee):
                header(title: title, subtitle: message, showsWarningBadge: true)
                HStack(spacing: 8) {
                    if canRetryViaGitee {
                        Button(isChinese ? "重新检查" : "Retry", action: onRetryViaGitee)
                    } else if let downloadURL {
                        Button(isChinese ? "浏览器下载" : "Download in Browser") {
                            onOpenURL(downloadURL)
                            onClose()
                        }
                    }
                    Button(isChinese ? "打开发布页" : "Open Releases") {
                        onOpenURL(releaseURL)
                        onClose()
                    }
                    Spacer()
                    Button(isChinese ? "关闭" : "Close", action: onClose)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(18)
        .frame(width: 460)
    }

    private func channelSelector(
        report: DualChannelUpdateCheckReport,
        selectedChannel: ReleaseUpdateChannel,
        isAutomatic: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isChinese ? "选择更新通道（默认优先 Gitee）" : "Select Update Channel (Gitee Preferred)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: 6) {
                ForEach(report.channels) { status in
                    let isSelected = status.hasUpdate && status.channel == selectedChannel
                    Button {
                        guard status.hasUpdate else { return }
                        state.phase = .updateAvailable(
                            report: report,
                            selectedChannel: status.channel,
                            isAutomatic: isAutomatic
                        )
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(
                                    status.hasUpdate
                                        ? (isSelected ? Color.accentColor : Color.secondary)
                                        : Color.secondary.opacity(0.45)
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(channelTitle(for: status.channel))
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(status.hasUpdate ? .primary : .secondary)
                                    if status.channel == .gitee {
                                        Text(isChinese ? "优先" : "Preferred")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                    }
                                }
                                Text(channelStatusText(for: status))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(status.hasUpdate ? Color.accentColor : .secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            Spacer()
                            Text(status.hasUpdate ? (isChinese ? "可更新" : "Available") : (isChinese ? "不可选" : "Unavailable"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(status.hasUpdate ? Color.accentColor : Color.secondary.opacity(0.7))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.035))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08),
                                    lineWidth: isSelected ? 1 : 0.5
                                )
                        )
                        .opacity(status.hasUpdate ? 1.0 : 0.62)
                    }
                    .buttonStyle(.plain)
                    .disabled(!status.hasUpdate)
                }
            }
        }
    }

    private func channelStatusSummary(report: DualChannelUpdateCheckReport) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(report.channels) { status in
                HStack(spacing: 8) {
                    Text(channelTitle(for: status.channel))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(channelStatusText(for: status))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func channelTitle(for channel: ReleaseUpdateChannel) -> String {
        switch channel {
        case .gitee: return isChinese ? "Gitee 国内镜像" : "Gitee Mirror"
        case .github: return "GitHub"
        }
    }

    private func channelStatusText(for status: ReleaseChannelCheckStatus) -> String {
        if status.hasUpdate, let version = status.latestVersion {
            return isChinese ? "发现新版本 v\(version)" : "New version v\(version)"
        }
        if let version = status.latestVersion, status.errorMessage == nil {
            return isChinese ? "已是最新（v\(version)）" : "Up to date (v\(version))"
        }
        if let error = status.errorMessage, !error.isEmpty {
            return isChinese ? "暂无可更新版本（\(error)）" : "No update (\(error))"
        }
        return isChinese ? "暂无可更新版本" : "No update available"
    }

    private func header(title: String, subtitle: String, showsWarningBadge: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: AppIconImage.bundled() ?? NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if showsWarningBadge {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.orange)
                        .padding(2)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                        .offset(x: 4, y: 4)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))

                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ReleaseNotesCard: View {
    private enum LineKind {
        case heading(String)
        case bullet(String)
        case body(String)
    }

    let notes: String

    private var parsedLines: [LineKind] {
        notes
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                if line.hasPrefix("#") {
                    let stripped = line.drop(while: { $0 == "#" || $0 == " " })
                    return .heading(String(stripped))
                }
                if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    return .bullet(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                }
                return .body(line)
            }
    }

    private var cardHeight: CGFloat {
        let estimated = CGFloat(parsedLines.count) * 24 + 28
        return min(max(estimated, 110), 196)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(parsedLines.enumerated()), id: \.offset) { index, line in
                    switch line {
                    case let .heading(text):
                        markdownText(text)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.top, index == 0 ? 0 : 4)
                    case let .bullet(text):
                        HStack(alignment: .top, spacing: 6) {
                            Text("•")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            markdownText(text)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    case let .body(text):
                        markdownText(text)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .textSelection(.enabled)
        }
        .frame(height: cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func markdownText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

@MainActor
final class UpdateProgressWindowController: NSObject, NSWindowDelegate {
    private let state: UpdateProgressState
    private var window: NSWindow?
    private let onWindowClosed: () -> Void

    init(
        initialPhase: UpdateWindowPhase,
        onCancelChecking: @escaping () -> Void,
        onCancelInstalling: @escaping () -> Void,
        onInstall: @escaping (GitHubReleaseInfo, String, [ReleaseDownloadCandidate]) -> Void,
        onSkipVersion: @escaping (String) -> Void,
        onOpenURL: @escaping (URL) -> Void,
        onRetryViaGitee: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        let state = UpdateProgressState(initialPhase: initialPhase)
        self.state = state
        self.onWindowClosed = onClose
        super.init()
        let isChinese = Localization().resolvedLanguage.isChinese
        let hosting = NSHostingController(
            rootView: UpdateWindowContentView(
                state: state,
                isChinese: isChinese,
                onCancelChecking: onCancelChecking,
                onCancelInstalling: onCancelInstalling,
                onInstall: onInstall,
                onSkipVersion: onSkipVersion,
                onOpenURL: onOpenURL,
                onRetryViaGitee: onRetryViaGitee,
                onClose: onClose
            )
        )
        hosting.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = isChinese ? "软件更新" : "Software Update"
        window.styleMask = [.titled, .closable]
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.applyStatusTrioAppearance(.persisted())
        window.delegate = self
        window.center()
        self.window = window
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func update(phase: UpdateWindowPhase) {
        state.phase = phase
        guard let window, let contentView = window.contentViewController?.view else { return }
        contentView.layoutSubtreeIfNeeded()
        let fittingSize = contentView.fittingSize
        if fittingSize.width > 0, fittingSize.height > 0 {
            let oldFrame = window.frame
            let newContentRect = NSRect(origin: .zero, size: fittingSize)
            let newSize = window.frameRect(forContentRect: newContentRect).size
            let newOrigin = NSPoint(
                x: oldFrame.midX - newSize.width / 2,
                y: oldFrame.maxY - newSize.height
            )
            window.setFrame(NSRect(origin: newOrigin, size: newSize), display: true, animate: false)
        }
    }

    func close() {
        window?.delegate = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
    }

    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window = nil
        onWindowClosed()
    }
}
