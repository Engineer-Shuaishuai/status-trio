import Foundation
import Testing
@testable import StatusTrioCore

struct GitHubReleaseUpdateCheckerTests {
    @Test func comparesSemanticVersionsWithAndWithoutLeadingV() {
        #expect(GitHubReleaseUpdateChecker.isRemoteVersionNewer("1.0.2", than: "1.0.1"))
        #expect(GitHubReleaseUpdateChecker.isRemoteVersionNewer("v1.0.2", than: "1.0.1"))
        #expect(GitHubReleaseUpdateChecker.isRemoteVersionNewer("1.10.0", than: "1.2.9"))
        #expect(GitHubReleaseUpdateChecker.isRemoteVersionNewer("2.0", than: "1.9.9"))
        #expect(!GitHubReleaseUpdateChecker.isRemoteVersionNewer("1.0.1", than: "1.0.1"))
        #expect(!GitHubReleaseUpdateChecker.isRemoteVersionNewer("v1.0.0", than: "1.0.1"))
        #expect(!GitHubReleaseUpdateChecker.isRemoteVersionNewer("1.0", than: "1.0.0"))
    }

    @Test func decodesGitHubReleasePayloadAndSelectsZipAsset() throws {
        let json = """
        {
          "tag_name": "1.0.3",
          "name": "1.0.3",
          "html_url": "https://github.com/byteStackForge/status-trio/releases/tag/1.0.3",
          "body": "## 更新说明\\n- 修复闪屏\\n| 表头 | 值 |\\n- 优化体验",
          "assets": [
            {
              "name": "StatusTrio-LiquidGlass-app.zip",
              "browser_download_url": "https://github.com/byteStackForge/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip"
            }
          ]
        }
        """
        let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: Data(json.utf8))
        #expect(release.tagName == "1.0.3")
        #expect(
            GitHubReleaseUpdateChecker.preferredDownloadURL(for: release)?.absoluteString
                == "https://github.com/byteStackForge/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip"
        )
        let evaluated = GitHubReleaseUpdateChecker.evaluate(release: release, currentVersion: "1.0.2")
        #expect(
            evaluated == .updateAvailable(
                release: release,
                currentVersion: "1.0.2",
                latestVersion: "1.0.3"
            )
        )
        let upToDate = GitHubReleaseUpdateChecker.evaluate(release: release, currentVersion: "1.0.3")
        #expect(upToDate == .upToDate(currentVersion: "1.0.3", latestVersion: "1.0.3"))

        let summary = GitHubReleaseUpdateChecker.summarizedNotes(release.body)
        #expect(summary == "## 更新说明\n- 修复闪屏\n- 优化体验")
    }

    @Test func resolvesLatestVersionTagFromWebRedirectWithoutAPIQuota() throws {
        let resolved = try #require(
            URL(string: "https://github.com/byteStackForge/status-trio/releases/tag/1.0.2")
        )
        #expect(GitHubReleaseUpdateChecker.tag(fromResolvedLatestURL: resolved) == "1.0.2")
        let release = try #require(
            GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.2")
        )
        #expect(release.tagName == "1.0.2")
        #expect(
            release.htmlURL.absoluteString
                == "https://github.com/byteStackForge/status-trio/releases/tag/1.0.2"
        )
        #expect(
            GitHubReleaseUpdateChecker.preferredDownloadURL(for: release)?.absoluteString
                == "https://github.com/byteStackForge/status-trio/releases/download/1.0.2/StatusTrio-LiquidGlass-app.zip"
        )

        let notATag = try #require(URL(string: "https://github.com/byteStackForge/status-trio/releases"))
        #expect(GitHubReleaseUpdateChecker.tag(fromResolvedLatestURL: notATag) == nil)
    }

    @Test func decodesGiteeReleasePayloadAndSkipsSourceArchives() throws {
        let json = """
        {
          "tag_name": "1.0.3",
          "name": "1.0.3",
          "body": "新增自动更新",
          "assets": [
            {
              "name": "source.zip",
              "browser_download_url": "https://gitee.com/Engineer-Shuaishuai/status-trio/repository/archive/1.0.3.zip"
            },
            {
              "name": "StatusTrio-LiquidGlass-app.zip",
              "browser_download_url": "https://gitee.com/Engineer-Shuaishuai/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip"
            }
          ]
        }
        """
        let payload = try JSONDecoder().decode(GiteeReleasePayload.self, from: Data(json.utf8))
        let release = try #require(payload.toReleaseInfo())
        #expect(release.htmlURL.absoluteString == "https://gitee.com/Engineer-Shuaishuai/status-trio/releases/tag/1.0.3")
        #expect(release.assets.count == 1)
        #expect(
            GitHubReleaseUpdateChecker.preferredDownloadURL(for: release)?.absoluteString
                == "https://gitee.com/Engineer-Shuaishuai/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip"
        )
    }

    @Test func buildsOrderedDownloadCandidatesWithMirrorFallback() throws {
        let release = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.3"))

        let githubFirst = GitHubReleaseUpdateChecker.downloadCandidates(for: release, channel: .github)
        #expect(githubFirst.count == 4)
        #expect(githubFirst[0].sourceLabel == "GitHub")
        #expect(githubFirst[1].sourceLabel == "Gitee")
        #expect(githubFirst[1].url.absoluteString == "https://gitee.com/Engineer-Shuaishuai/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip")
        #expect(githubFirst[2].url.absoluteString.hasPrefix("https://gh-proxy.com/"))
        #expect(githubFirst[3].url.absoluteString.hasPrefix("https://ghfast.top/"))

        let giteeRelease = try #require(
            GiteeReleasePayload(
                tagName: "1.0.3",
                name: "1.0.3",
                body: nil,
                assets: [
                    .init(
                        name: "StatusTrio-LiquidGlass-app.zip",
                        browserDownloadURL: URL(string: "https://gitee.com/Engineer-Shuaishuai/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip")!
                    )
                ]
            ).toReleaseInfo()
        )
        let giteeFirst = GitHubReleaseUpdateChecker.downloadCandidates(for: giteeRelease, channel: .gitee)
        #expect(giteeFirst.first?.sourceLabel == "Gitee")
        #expect(giteeFirst.dropFirst().first?.sourceLabel == "GitHub")
    }

    @Test func staggeredRaceReturnsGitHubWithoutStartingGiteeWhenFast() async throws {
        let expected = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.3"))
        actor Flag {
            var started = false
            func markStarted() { started = true }
            func isStarted() -> Bool { started }
        }
        let giteeFlag = Flag()

        let result = try await GitHubReleaseUpdateChecker.fetchGitHubFirstWithStaggeredGiteeFallback(
            githubHeadStart: .milliseconds(500),
            fetchGitHub: {
                try await Task.sleep(for: .milliseconds(10))
                return expected
            },
            fetchGitee: {
                await giteeFlag.markStarted()
                return expected
            }
        )

        #expect(result.channel == .github)
        #expect(result.release.tagName == "1.0.3")
        #expect(await giteeFlag.isStarted() == false)
    }

    @Test func staggeredRaceFallsBackToGiteeWhileGitHubIsStillHanging() async throws {
        let giteeRelease = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.4"))
        let result = try await GitHubReleaseUpdateChecker.fetchGitHubFirstWithStaggeredGiteeFallback(
            githubHeadStart: .milliseconds(40),
            fetchGitHub: {
                try await Task.sleep(for: .seconds(10))
                throw URLError(.timedOut)
            },
            fetchGitee: {
                try await Task.sleep(for: .milliseconds(15))
                return giteeRelease
            }
        )

        #expect(result.channel == .gitee)
        #expect(result.release.tagName == "1.0.4")
    }

    @Test func staggeredRaceStartsGiteeImmediatelyWhenGitHubFailsEarly() async throws {
        let giteeRelease = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.5"))
        let result = try await GitHubReleaseUpdateChecker.fetchGitHubFirstWithStaggeredGiteeFallback(
            githubHeadStart: .seconds(10),
            fetchGitHub: {
                throw URLError(.cannotConnectToHost)
            },
            fetchGitee: {
                return giteeRelease
            }
        )

        #expect(result.channel == .gitee)
        #expect(result.release.tagName == "1.0.5")
    }

    @Test func staggeredRaceThrowsWhenBothChannelsFail() async {
        do {
            _ = try await GitHubReleaseUpdateChecker.fetchGitHubFirstWithStaggeredGiteeFallback(
                githubHeadStart: .milliseconds(20),
                fetchGitHub: {
                    throw URLError(.timedOut)
                },
                fetchGitee: {
                    throw GitHubReleaseUpdateError.httpStatus(503)
                }
            )
            Issue.record("Expected failure when both GitHub and Gitee fail")
        } catch {
            #expect(error is GitHubReleaseUpdateError || error is URLError)
        }
    }

    @Test func dualChannelReportPrefersGiteeWhenBothHaveUpdates() async throws {
        let giteeRelease = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.12"))
        let githubRelease = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.12"))
        let report = await GitHubReleaseUpdateChecker.checkBothChannels(
            currentVersion: "1.0.11",
            fetchGitee: { giteeRelease },
            fetchGitHub: { githubRelease }
        )
        #expect(report.channels.map(\.channel) == [.gitee, .github])
        #expect(report.giteeStatus?.hasUpdate == true)
        #expect(report.githubStatus?.hasUpdate == true)
        #expect(report.preferredUpdatableChannel?.channel == .gitee)
    }

    @Test func dualChannelReportFallsBackToGitHubAndDisablesGiteeWhenGiteeHasNoUpdate() async throws {
        let giteeOld = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.11"))
        let githubNew = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.12"))
        let report = await GitHubReleaseUpdateChecker.checkBothChannels(
            currentVersion: "1.0.11",
            fetchGitee: { giteeOld },
            fetchGitHub: { githubNew }
        )
        #expect(report.giteeStatus?.hasUpdate == false)
        #expect(report.githubStatus?.hasUpdate == true)
        #expect(report.preferredUpdatableChannel?.channel == .github)
    }

    @Test func selectedChannelCandidatesStayOnChosenPlatform() throws {
        let release = try #require(GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.12"))
        let giteeOnly = GitHubReleaseUpdateChecker.downloadCandidatesForSelectedChannel(for: release, channel: .gitee)
        #expect(giteeOnly.allSatisfy { $0.sourceLabel == "Gitee" })
        let githubOnly = GitHubReleaseUpdateChecker.downloadCandidatesForSelectedChannel(for: release, channel: .github)
        #expect(githubOnly.first?.sourceLabel == "GitHub")
        #expect(!githubOnly.contains(where: { $0.sourceLabel == "Gitee" }))
    }
}
