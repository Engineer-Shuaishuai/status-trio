import CryptoKit
import Foundation
import PowerHelperProtocol
import Security

/// The app's own code-signing identity, read from the running process rather
/// than from `Info.plist`.
///
/// The privileged helper authorizes callers by bundle identifier and team, so
/// the app can only offer its toggle when this process actually carries that
/// identity. `Info.plist` is not evidence: an Ad-hoc build or a worktree build
/// with a rewritten `BUNDLE_ID` has no team at all, yet still reads the same
/// bundle identifier from its plist.
enum AppSigningIdentity {
    struct Identity: Equatable {
        let bundleIdentifier: String
        let teamIdentifier: String
    }

    struct LocalIdentity: Equatable {
        let bundleIdentifier: String
        let certificateLeafSHA1: String
    }

    /// `nil` for an unsigned or Ad-hoc signed build, and whenever the signature
    /// cannot be read. Both mean the daemon's requirement cannot be met.
    static func current() -> Identity? {
        guard let info = currentSigningInfo(),
              let identifier = info[kSecCodeInfoIdentifier as String] as? String,
              let teamIdentifier = info[kSecCodeInfoTeamIdentifier as String] as? String
        else { return nil }
        return Identity(bundleIdentifier: identifier, teamIdentifier: teamIdentifier)
    }

    /// Identity for a locally self-signed code-signing certificate (no Apple Team ID,
    /// but carries a stable leaf certificate SHA-1 fingerprint).
    static func localSignedIdentity() -> LocalIdentity? {
        guard let info = currentSigningInfo(),
              let identifier = info[kSecCodeInfoIdentifier as String] as? String,
              !identifier.isEmpty,
              let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first
        else { return nil }
        let der = SecCertificateCopyData(leaf) as Data
        let digest = Insecure.SHA1.hash(data: der)
        let sha1 = digest.map { String(format: "%02x", $0) }.joined()
        return LocalIdentity(bundleIdentifier: identifier, certificateLeafSHA1: sha1)
    }

    private static func currentSigningInfo() -> [String: Any]? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let info = information as? [String: Any]
        else { return nil }
        return info
    }
}

/// Resolves the Mach service name the running app should connect to.
/// Production Apple-signed builds talk to `com.lingsmbp.StatusTrio.PowerHelper`;
/// locally self-signed builds talk to `<bundleID>.PowerHelper` so they never
/// collide with an installed production copy of Status Trio.
enum PowerHelperEndpoint {
    static var currentMachServiceName: String {
        if let apple = AppSigningIdentity.current(),
           apple.bundleIdentifier == PowerHelperConstants.clientBundleIdentifier,
           apple.teamIdentifier == PowerHelperConstants.clientTeamIdentifier {
            return PowerHelperConstants.machServiceName
        }
        if Bundle.main.bundleURL.pathExtension == "app",
           let local = AppSigningIdentity.localSignedIdentity() {
            return PowerHelperConstants.localMachServiceName(bundleIdentifier: local.bundleIdentifier)
        }
        return PowerHelperConstants.machServiceName
    }
}
