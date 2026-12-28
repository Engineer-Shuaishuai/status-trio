import Foundation
import Testing
@testable import StatusTrioCore

struct InAppReleaseUpdaterTests {
    @Test func locatesAppBundleAtTopLevelOrOneDirectoryDeep() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatusTrioLocateTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let nestedApp = root
            .appendingPathComponent("wrapper", isDirectory: true)
            .appendingPathComponent("StatusTrio-LiquidGlass.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: nestedApp.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("<plist/>".utf8).write(to: nestedApp.appendingPathComponent("Contents/Info.plist"))

        let found = try InAppReleaseUpdater.locateAppBundle(in: root)
        #expect(found.standardizedFileURL == nestedApp.standardizedFileURL)
    }

    @Test func normalizesCertificateSHA1Fingerprints() {
        let formatted = "be:85:68:51:62:aa:ad:31:7f:2a:16:98:d2:3e:f4:f1:e7:3f:98:ea"
        #expect(
            BundleUpdateVerifier.normalizedSHA1(formatted)
                == AppMetadata.expectedReleaseSigningCertificateSHA1
        )
    }

    @Test func verifiesSignedBundleAndRejectsTamperedOrDowngradedBundle() throws {
        let bundleURL = URL(fileURLWithPath: "/Users/zsk/aiObject/status-trio/dist/StatusTrio-LiquidGlass.app")
        guard FileManager.default.fileExists(atPath: bundleURL.path) else {
            return
        }

        let verified = try BundleUpdateVerifier.verifyStagedBundle(
            at: bundleURL,
            expectedBundleIdentifier: "com.lingsmbp.StatusTrio.dev.liquid-glass",
            currentVersion: "1.0.1",
            expectedCertificateSHA1: AppMetadata.expectedReleaseSigningCertificateSHA1
        )
        #expect(verified.bundleIdentifier == "com.lingsmbp.StatusTrio.dev.liquid-glass")

        #expect(throws: InAppUpdateError.self) {
            _ = try BundleUpdateVerifier.verifyStagedBundle(
                at: bundleURL,
                expectedBundleIdentifier: "com.lingsmbp.StatusTrio.dev.liquid-glass",
                currentVersion: "9.9.9",
                expectedCertificateSHA1: AppMetadata.expectedReleaseSigningCertificateSHA1
            )
        }

        #expect(throws: InAppUpdateError.self) {
            _ = try BundleUpdateVerifier.verifyStagedBundle(
                at: bundleURL,
                expectedBundleIdentifier: "com.lingsmbp.StatusTrio.dev.liquid-glass",
                currentVersion: "1.0.1",
                expectedCertificateSHA1: "0000000000000000000000000000000000000000"
            )
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatusTrioTamperTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tamperedApp = tempDir.appendingPathComponent("StatusTrio-LiquidGlass.app", isDirectory: true)
        try FileManager.default.copyItem(at: bundleURL, to: tamperedApp)
        let iconURL = tamperedApp.appendingPathComponent("Contents/Resources/AppIcon.icns")
        var iconData = try Data(contentsOf: iconURL)
        iconData.append(0xFF)
        try iconData.write(to: iconURL)

        #expect(throws: InAppUpdateError.self) {
            _ = try BundleUpdateVerifier.verifyStagedBundle(
                at: tamperedApp,
                expectedBundleIdentifier: "com.lingsmbp.StatusTrio.dev.liquid-glass",
                currentVersion: "1.0.1",
                expectedCertificateSHA1: AppMetadata.expectedReleaseSigningCertificateSHA1
            )
        }
    }
}
