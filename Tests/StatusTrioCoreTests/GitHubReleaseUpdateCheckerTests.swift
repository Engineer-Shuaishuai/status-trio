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
          "html_url": "https://github.com/Engineer-Shuaishuai/status-trio/releases/tag/1.0.3",
          "body": "## 更新说明\\n- 修复闪屏\\n| 表头 | 值 |\\n- 优化体验",
          "assets": [
            {
              "name": "StatusTrio-LiquidGlass-app.zip",
              "browser_download_url": "https://github.com/Engineer-Shuaishuai/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip"
            }
          ]
        }
        """
        let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: Data(json.utf8))
        #expect(release.tagName == "1.0.3")
        #expect(
            GitHubReleaseUpdateChecker.preferredDownloadURL(for: release)?.absoluteString
                == "https://github.com/Engineer-Shuaishuai/status-trio/releases/download/1.0.3/StatusTrio-LiquidGlass-app.zip"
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
            URL(string: "https://github.com/Engineer-Shuaishuai/status-trio/releases/tag/1.0.2")
        )
        #expect(GitHubReleaseUpdateChecker.tag(fromResolvedLatestURL: resolved) == "1.0.2")
        let release = try #require(
            GitHubReleaseUpdateChecker.synthesizedRelease(tag: "1.0.2")
        )
        #expect(release.tagName == "1.0.2")
        #expect(
            release.htmlURL.absoluteString
                == "https://github.com/Engineer-Shuaishuai/status-trio/releases/tag/1.0.2"
        )
        #expect(
            GitHubReleaseUpdateChecker.preferredDownloadURL(for: release)?.absoluteString
                == "https://github.com/Engineer-Shuaishuai/status-trio/releases/download/1.0.2/StatusTrio-LiquidGlass-app.zip"
        )

        let notATag = try #require(URL(string: "https://github.com/Engineer-Shuaishuai/status-trio/releases"))
        #expect(GitHubReleaseUpdateChecker.tag(fromResolvedLatestURL: notATag) == nil)
    }
}
