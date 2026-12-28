import AppKit
import SwiftUI

struct AboutSectionView: View {
    @ObservedObject private var updaterManager: UpdaterManager = .shared
    @EnvironmentObject private var localization: Localization

    var body: some View {
        SettingsPage {
            SettingsGroup {
                VStack(spacing: 16) {
                    HStack(alignment: .center, spacing: 18) {
                        Image(nsImage: AppIconImage.bundled() ?? NSApplication.shared.applicationIconImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 2)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(AppMetadata.name)
                                    .font(.system(size: 18, weight: .bold))

                                Text("v\(AppMetadata.versionDisplayString)")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        Capsule()
                                            .fill(Color.primary.opacity(0.06))
                                    )

                                if let developmentCodename = AppMetadata.developmentCodename {
                                    Text(developmentCodename)
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.orange)
                                        .lineLimit(1)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(
                                            Capsule()
                                                .fill(Color.orange.opacity(0.12))
                                        )
                                }
                            }

                            Text(localization.string(.settingsAboutDescription))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(forkAttributionText)
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    SettingsDivider(inset: 0)

                    AboutActionsView(
                        showsUpdateButton: updaterManager.supportsManualUpdates,
                        canCheckForUpdates: updaterManager.canCheckForUpdates,
                        supportsGiteeUpdates: updaterManager.supportsGiteeUpdates,
                        onCheckForUpdates: { updaterManager.checkForUpdates(preference: .githubFirst) },
                        onCheckViaGitee: { updaterManager.checkForUpdates(preference: .giteeFirst) }
                    )
                }
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.vertical, 14)
            }

            SettingsGroup(
                isChinese ? "版本说明" : "What’s New",
                titleHint: "v\(AppMetadata.versionShortString)",
                footnote: isChinese
                    ? "已同步上游 \(AppMetadata.syncedUpstreamVersion)，后续会随原作者新版本持续更新。"
                    : "Synced with upstream \(AppMetadata.syncedUpstreamVersion); future upstream releases will be merged here."
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    AboutFeatureBullet(
                        icon: "macwindow.on.rectangle",
                        tint: .accentColor,
                        title: isChinese ? "修复切换桌面后返回仍残留面板" : "Fix Panel Lingering on Original Space",
                        detail: isChinese
                            ? "改为使用显式展示状态追踪面板开关，离开原桌面时即使系统报告不可见也会彻底关闭回收，切回不再残留。"
                            : "Tracks panel presentation explicitly so switching Spaces fully closes the panel instead of leaving it on the original Space."
                    )
                    AboutFeatureBullet(
                        icon: "arrow.clockwise.circle.fill",
                        tint: .teal,
                        title: isChinese ? "关于页检查更新按钮常驻不跳动" : "Stable Check-for-Updates Button",
                        detail: isChinese
                            ? "点击「检查更新…」期间仅置灰禁用不再移出布局，避免操作栏按钮左右跳动。"
                            : "Keeps the Check for Updates button disabled in place while checking instead of removing it from the row."
                    )
                    AboutFeatureBullet(
                        icon: "ellipsis.circle.fill",
                        tint: .indigo,
                        title: isChinese ? "优化底栏「…」菜单排序与文案" : "Refined Popover Menu Order & Naming",
                        detail: isChinese
                            ? "按 macOS 规范分组排序（关于/检查更新 → 打开系统菜单栏 → 重启/退出），统一名称为 StatusTrio。"
                            : "Grouped the popover menu by macOS conventions (About/Updates → Menu Bar Settings → Restart/Quit) with consistent naming."
                    )
                }
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.vertical, 14)
            }

            SettingsGroup(isChinese ? "核心功能" : "Feature Highlights") {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 12
                ) {
                    AboutHighlightTile(
                        icon: "drop.fill",
                        tint: .blue,
                        title: isChinese ? "液态玻璃" : "Liquid Glass",
                        detail: isChinese ? "通透度/材质预设与随系统同步" : "Translucency presets & system sync"
                    )
                    AboutHighlightTile(
                        icon: "checkmark.shield.fill",
                        tint: .green,
                        title: isChinese ? "权限总览" : "Permissions Hub",
                        detail: isChinese ? "集中展示与顺序引导授权" : "Central status & guided setup"
                    )
                    AboutHighlightTile(
                        icon: "bold",
                        tint: .orange,
                        title: isChinese ? "字体增强" : "Typography",
                        detail: isChinese ? "整体加粗与自定义字重" : "Global bold & custom font weights"
                    )
                    AboutHighlightTile(
                        icon: "scroll",
                        tint: .purple,
                        title: isChinese ? "防误触调节" : "Scroll Control",
                        detail: isChinese ? "三种滚轮触发模式" : "Three scroll-wheel trigger modes"
                    )
                }
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.vertical, 14)
            }
        }
    }

    private var isChinese: Bool {
        localization.resolvedLanguage.isChinese
    }

    private var forkAttributionText: String {
        if localization.resolvedLanguage.isChinese {
            return "基于原作者 lingyired/status-trio（\(AppMetadata.syncedUpstreamVersion)）二次开发"
        }
        return "Fork based on lingyired/status-trio (\(AppMetadata.syncedUpstreamVersion))"
    }
}

struct AboutActionsView: View {
    @EnvironmentObject private var localization: Localization

    var showsUpdateButton: Bool = true
    let canCheckForUpdates: Bool
    var supportsGiteeUpdates: Bool = false
    let onCheckForUpdates: () -> Void
    var onCheckViaGitee: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WrappingHStack(spacing: 8, rowSpacing: 8) {
                if showsUpdateButton {
                    Button(localization.string(.settingsUpdatesCheck)) {
                        onCheckForUpdates()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canCheckForUpdates)

                    if supportsGiteeUpdates {
                        Button(localization.string(.settingsUpdatesCheckViaGitee)) {
                            onCheckViaGitee()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!canCheckForUpdates)
                    }
                }

                Link(destination: AppMetadata.forkRepositoryURL) {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                        Text(localization.string(.settingsAboutStarOnGitHub))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Link(destination: AppMetadata.giteeRepositoryURL) {
                    Label(
                        localization.resolvedLanguage.isChinese ? "Gitee 镜像" : "Gitee Mirror",
                        systemImage: "globe.asia.australia"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Link(destination: AppMetadata.forkReleasesURL) {
                    Label("Releases", systemImage: "shippingbox")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Link(destination: AppMetadata.repositoryURL) {
                    Label(
                        localization.resolvedLanguage.isChinese ? "原项目" : "Upstream",
                        systemImage: "arrow.triangle.branch"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AboutFeatureBullet: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct AboutHighlightTile: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            SettingsIcon(symbol: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }
}
