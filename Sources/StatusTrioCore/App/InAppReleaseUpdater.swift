import AppKit
import CryptoKit
import Foundation
import Security

enum InAppUpdateStage: Equatable, Sendable {
    case downloading(sourceLabel: String, bytesWritten: Int64, totalBytes: Int64)
    case extracting
    case verifying
    case installing
}

enum InAppUpdateError: LocalizedError, Sendable {
    case invalidCurrentBundle
    case destinationNotWritable(path: String)
    case noDownloadCandidates
    case downloadFailed(String)
    case cancelled
    case extractionFailed(String)
    case appBundleNotFound
    case bundleIdentifierMismatch(expected: String, actual: String?)
    case versionNotNewer(current: String, candidate: String?)
    case missingHelper(String)
    case signatureVerificationFailed(String)

    var errorDescription: String? {
        localizedMessage(isChinese: Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true)
    }

    func localizedMessage(isChinese: Bool) -> String {
        switch self {
        case .invalidCurrentBundle:
            return isChinese ? "当前运行路径不是有效的 .app 安装包，无法原地更新。" : "The current executable is not running inside a valid .app bundle."
        case .destinationNotWritable(let path):
            return isChinese
                ? "没有目录写入权限（\(path)），无法自动替换当前应用。请手动下载安装包覆盖。"
                : "No write permission for \(path). Please download and replace the app manually."
        case .noDownloadCandidates:
            return isChinese ? "该版本未附带可下载的安装包。" : "This release does not include a downloadable app archive."
        case .downloadFailed(let detail):
            return isChinese ? "下载安装包失败：\(detail)" : "Failed to download the update package: \(detail)"
        case .cancelled:
            return isChinese ? "已取消更新。" : "Update cancelled."
        case .extractionFailed(let detail):
            return isChinese ? "解压安装包失败：\(detail)" : "Failed to extract the update package: \(detail)"
        case .appBundleNotFound:
            return isChinese ? "安装包中未找到有效的 .app 应用。" : "No valid .app bundle was found inside the archive."
        case .bundleIdentifierMismatch(let expected, let actual):
            return isChinese
                ? "安装包标识不匹配（期望 \(expected)，实际 \(actual ?? "空")）。"
                : "Bundle identifier mismatch (expected \(expected), got \(actual ?? "nil"))."
        case .versionNotNewer(let current, let candidate):
            return isChinese
                ? "安装包版本号（\(candidate ?? "未知")）不高于当前版本（\(current)）。"
                : "Archive version (\(candidate ?? "unknown")) is not newer than current version (\(current))."
        case .missingHelper(let path):
            return isChinese ? "安装包缺少必要组件：\(path)" : "Update package is missing required component: \(path)"
        case .signatureVerificationFailed(let detail):
            return isChinese ? "代码签名或完整性校验未通过：\(detail)" : "Code signature or integrity verification failed: \(detail)"
        }
    }
}

struct VerifiedStagedUpdate: Equatable, Sendable {
    let stagedBundleURL: URL
    let stagingRootURL: URL
    let bundleIdentifier: String
    let version: String
}

enum BundleUpdateVerifier {
    static let requiredNestedCodeRelativePaths = [
        "Contents/Helpers/StatusTrioPowerHelper",
        "Contents/Frameworks/libStatusTrioCore.dylib",
    ]

    static func normalizedSHA1(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    static func verifyStagedBundle(
        at bundleURL: URL,
        expectedBundleIdentifier: String,
        currentVersion: String,
        expectedCertificateSHA1: String = AppMetadata.expectedReleaseSigningCertificateSHA1,
        requireNewerVersion: Bool = true
    ) throws -> (bundleIdentifier: String, version: String) {
        let infoPlistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let infoDictionary = NSDictionary(contentsOf: infoPlistURL) as? [String: Any] else {
            throw InAppUpdateError.appBundleNotFound
        }
        let actualBundleID = infoDictionary["CFBundleIdentifier"] as? String
        guard actualBundleID == expectedBundleIdentifier else {
            throw InAppUpdateError.bundleIdentifierMismatch(
                expected: expectedBundleIdentifier,
                actual: actualBundleID
            )
        }
        let candidateVersion = infoDictionary["CFBundleShortVersionString"] as? String
        if requireNewerVersion {
            guard let candidateVersion,
                  GitHubReleaseUpdateChecker.isRemoteVersionNewer(candidateVersion, than: currentVersion)
            else {
                throw InAppUpdateError.versionNotNewer(current: currentVersion, candidate: candidateVersion)
            }
        }

        let pinnedSHA1 = normalizedSHA1(expectedCertificateSHA1)
        try verifySignedCode(
            at: bundleURL,
            expectedIdentifier: expectedBundleIdentifier,
            expectedLeafSHA1: pinnedSHA1,
            isAppBundle: true
        )

        for relativePath in requiredNestedCodeRelativePaths {
            let nestedURL = bundleURL.appendingPathComponent(relativePath)
            guard FileManager.default.fileExists(atPath: nestedURL.path) else {
                throw InAppUpdateError.missingHelper(relativePath)
            }
            try verifySignedCode(
                at: nestedURL,
                expectedIdentifier: nil,
                expectedLeafSHA1: pinnedSHA1,
                isAppBundle: false
            )
        }

        return (expectedBundleIdentifier, candidateVersion ?? currentVersion)
    }

    static func verifySignedCode(
        at targetURL: URL,
        expectedIdentifier: String?,
        expectedLeafSHA1: String,
        isAppBundle: Bool
    ) throws {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(targetURL as CFURL, [], &staticCode)
        guard createStatus == errSecSuccess, let staticCode else {
            throw InAppUpdateError.signatureVerificationFailed(
                "SecStaticCodeCreateWithPath(\(targetURL.lastPathComponent)) status=\(createStatus)"
            )
        }

        let requirementString: String
        if let expectedIdentifier {
            requirementString = "identifier \"\(expectedIdentifier)\" and certificate leaf = H\"\(expectedLeafSHA1.lowercased())\""
        } else {
            requirementString = "certificate leaf = H\"\(expectedLeafSHA1.lowercased())\""
        }
        var requirement: SecRequirement?
        let reqStatus = SecRequirementCreateWithString(requirementString as CFString, [], &requirement)
        guard reqStatus == errSecSuccess, let requirement else {
            throw InAppUpdateError.signatureVerificationFailed("SecRequirementCreateWithString status=\(reqStatus)")
        }

        var flags = SecCSFlags(rawValue: kSecCSStrictValidate)
        if isAppBundle {
            flags.insert(SecCSFlags(rawValue: kSecCSCheckNestedCode))
        }
        var cfError: Unmanaged<CFError>?
        let validityStatus = SecStaticCodeCheckValidityWithErrors(staticCode, flags, requirement, &cfError)
        if validityStatus == errSecSuccess {
            return
        }

        // On machines where the self-signed certificate is not marked trusted
        // in Keychain (for example, another user's Mac), Security.framework
        // aborts trust evaluation with CSSMERR_TP_NOT_TRUSTED (-2147409622) or
        // errSecNotTrusted (-67843). Fall back to direct cryptographic
        // verification pinned to the exact leaf certificate SHA-1.
        let isUntrustedSelfSigned = validityStatus == -2147409622 || validityStatus == errSecNotTrusted
        guard isUntrustedSelfSigned else {
            let detail = cfError?.takeRetainedValue().localizedDescription ?? "OSStatus \(validityStatus)"
            throw InAppUpdateError.signatureVerificationFailed("\(targetURL.lastPathComponent): \(detail)")
        }

        try verifyPinnedSelfSignedCode(
            staticCode: staticCode,
            targetURL: targetURL,
            expectedIdentifier: expectedIdentifier,
            expectedLeafSHA1: expectedLeafSHA1,
            isAppBundle: isAppBundle
        )
    }

    private static func verifyPinnedSelfSignedCode(
        staticCode: SecStaticCode,
        targetURL: URL,
        expectedIdentifier: String?,
        expectedLeafSHA1: String,
        isAppBundle: Bool
    ) throws {
        var infoCF: CFDictionary?
        let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSInternalInformation)
        let infoStatus = SecCodeCopySigningInformation(staticCode, infoFlags, &infoCF)
        guard infoStatus == errSecSuccess, let info = infoCF as? [String: Any] else {
            throw InAppUpdateError.signatureVerificationFailed("SecCodeCopySigningInformation status=\(infoStatus)")
        }

        if let expectedIdentifier {
            let signedIdentifier = info[kSecCodeInfoIdentifier as String] as? String
            guard signedIdentifier == expectedIdentifier else {
                throw InAppUpdateError.signatureVerificationFailed(
                    "Signed identifier mismatch: expected \(expectedIdentifier), got \(signedIdentifier ?? "nil")"
                )
            }
        }

        guard let cmsData = info[kSecCodeInfoCMS as String] as? Data,
              let codeDirectoryData = info["CodeDirectory"] as? Data
        else {
            throw InAppUpdateError.signatureVerificationFailed(
                "Missing CMS signature or CodeDirectory for \(targetURL.lastPathComponent)"
            )
        }

        let leafSHA1 = try verifyCMSSignature(cmsData: cmsData, signedPayload: codeDirectoryData)
        guard leafSHA1 == expectedLeafSHA1 else {
            throw InAppUpdateError.signatureVerificationFailed(
                "Certificate SHA-1 mismatch for \(targetURL.lastPathComponent): expected \(expectedLeafSHA1), got \(leafSHA1)"
            )
        }

        let executableURL: URL
        if let mainExecutable = info[kSecCodeInfoMainExecutable as String] as? URL {
            executableURL = mainExecutable
        } else {
            executableURL = targetURL
        }
        try verifyCodeDirectorySeal(
            codeDirectoryData: codeDirectoryData,
            executableURL: executableURL,
            bundleURL: isAppBundle ? targetURL : nil
        )
    }

    private static func verifyCMSSignature(cmsData: Data, signedPayload: Data) throws -> String {
        var decoder: CMSDecoder?
        let createStatus = CMSDecoderCreate(&decoder)
        guard createStatus == errSecSuccess, let decoder else {
            throw InAppUpdateError.signatureVerificationFailed("CMSDecoderCreate status=\(createStatus)")
        }
        let updateStatus = cmsData.withUnsafeBytes { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return CMSDecoderUpdateMessage(decoder, baseAddress, buffer.count)
        }
        guard updateStatus == errSecSuccess else {
            throw InAppUpdateError.signatureVerificationFailed("CMSDecoderUpdateMessage status=\(updateStatus)")
        }
        let finalizeStatus = CMSDecoderFinalizeMessage(decoder)
        guard finalizeStatus == errSecSuccess else {
            throw InAppUpdateError.signatureVerificationFailed("CMSDecoderFinalizeMessage status=\(finalizeStatus)")
        }
        let detachedStatus = CMSDecoderSetDetachedContent(decoder, signedPayload as CFData)
        guard detachedStatus == errSecSuccess else {
            throw InAppUpdateError.signatureVerificationFailed("CMSDecoderSetDetachedContent status=\(detachedStatus)")
        }
        var signerCount: Int = 0
        let countStatus = CMSDecoderGetNumSigners(decoder, &signerCount)
        guard countStatus == errSecSuccess, signerCount > 0 else {
            throw InAppUpdateError.signatureVerificationFailed("No CMS signers found")
        }

        var signerStatus = CMSSignerStatus.unsigned
        var verifyResult: OSStatus = errSecInternalError
        let policy = SecPolicyCreateBasicX509()
        let statusCall = CMSDecoderCopySignerStatus(
            decoder,
            0,
            policy,
            false,
            &signerStatus,
            nil,
            &verifyResult
        )
        guard statusCall == errSecSuccess, signerStatus == .valid, verifyResult == errSecSuccess else {
            throw InAppUpdateError.signatureVerificationFailed(
                "Invalid CMS signature (statusCall=\(statusCall), signerStatus=\(signerStatus.rawValue), verifyResult=\(verifyResult))"
            )
        }

        var signerCert: SecCertificate?
        let certStatus = CMSDecoderCopySignerCert(decoder, 0, &signerCert)
        guard certStatus == errSecSuccess, let signerCert else {
            throw InAppUpdateError.signatureVerificationFailed("CMSDecoderCopySignerCert status=\(certStatus)")
        }
        let certDER = SecCertificateCopyData(signerCert) as Data
        return Insecure.SHA1.hash(data: certDER).map { String(format: "%02X", $0) }.joined()
    }

    /// Verifies Mach-O code page hashes, Info.plist, CodeResources, and sealed
    /// bundle files against the cryptographically verified `CodeDirectory`.
    private static func verifyCodeDirectorySeal(
        codeDirectoryData: Data,
        executableURL: URL,
        bundleURL: URL?
    ) throws {
        let bytes = [UInt8](codeDirectoryData)
        guard bytes.count >= 44 else {
            throw InAppUpdateError.signatureVerificationFailed("CodeDirectory too short")
        }
        func readUInt32(_ offset: Int) -> UInt32 {
            (UInt32(bytes[offset]) << 24)
                | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8)
                | UInt32(bytes[offset + 3])
        }

        let magic = readUInt32(0)
        guard magic == 0xFADE_0C02 else {
            throw InAppUpdateError.signatureVerificationFailed("Unexpected CodeDirectory magic")
        }
        let hashOffset = Int(readUInt32(16))
        let nSpecialSlots = Int(readUInt32(24))
        let nCodeSlots = Int(readUInt32(28))
        let codeLimit = Int(readUInt32(32))
        let hashSize = Int(bytes[36])
        let hashType = bytes[37]
        let pageShift = Int(bytes[39])

        guard hashType == 2, hashSize == 32 else {
            throw InAppUpdateError.signatureVerificationFailed(
                "Unsupported CodeDirectory hashType=\(hashType) hashSize=\(hashSize)"
            )
        }
        guard pageShift > 0, pageShift < 24 else {
            throw InAppUpdateError.signatureVerificationFailed("Invalid CodeDirectory pageShift=\(pageShift)")
        }
        let pageSize = 1 << pageShift
        guard hashOffset >= nSpecialSlots * hashSize,
              hashOffset + nCodeSlots * hashSize <= bytes.count
        else {
            throw InAppUpdateError.signatureVerificationFailed("Corrupt CodeDirectory slot bounds")
        }

        func expectedSlotHash(_ slotIndex: Int) -> Data {
            let offset = hashOffset + slotIndex * hashSize
            return Data(bytes[offset..<(offset + hashSize)])
        }

        let executableData = try Data(contentsOf: executableURL, options: .mappedIfSafe)
        guard codeLimit <= executableData.count else {
            throw InAppUpdateError.signatureVerificationFailed("Executable shorter than CodeDirectory codeLimit")
        }
        for slot in 0..<nCodeSlots {
            let start = slot * pageSize
            let end = min(start + pageSize, codeLimit)
            guard start < end else { break }
            let digest = Data(SHA256.hash(data: executableData[start..<end]))
            if digest != expectedSlotHash(slot) {
                throw InAppUpdateError.signatureVerificationFailed(
                    "Executable code page \(slot) hash mismatch in \(executableURL.lastPathComponent)"
                )
            }
        }

        guard let bundleURL else { return }
        let zeroHash = Data(repeating: 0, count: hashSize)

        if nSpecialSlots >= 1 {
            let infoSlot = expectedSlotHash(-1)
            if infoSlot != zeroHash {
                let infoData = try Data(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist"))
                if Data(SHA256.hash(data: infoData)) != infoSlot {
                    throw InAppUpdateError.signatureVerificationFailed("Info.plist hash mismatch")
                }
            }
        }

        if nSpecialSlots >= 3 {
            let resourcesSlot = expectedSlotHash(-3)
            guard resourcesSlot != zeroHash else {
                throw InAppUpdateError.signatureVerificationFailed("Missing CodeResources seal")
            }
            let resourcesURL = bundleURL.appendingPathComponent("Contents/_CodeSignature/CodeResources")
            let resourcesData = try Data(contentsOf: resourcesURL)
            guard Data(SHA256.hash(data: resourcesData)) == resourcesSlot else {
                throw InAppUpdateError.signatureVerificationFailed("CodeResources hash mismatch")
            }
            try verifySealedCodeResources(data: resourcesData, bundleURL: bundleURL)
        }
    }

    private static func verifySealedCodeResources(data: Data, bundleURL: URL) throws {
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let root = plist as? [String: Any],
              let files2 = root["files2"] as? [String: Any]
        else {
            throw InAppUpdateError.signatureVerificationFailed("CodeResources missing files2 dictionary")
        }
        let contentsURL = bundleURL.appendingPathComponent("Contents")
        for (relativePath, entry) in files2 {
            guard let dict = entry as? [String: Any],
                  let expectedHash2 = dict["hash2"] as? Data
            else { continue }
            let fileURL = contentsURL.appendingPathComponent(relativePath)
            let isOptional = (dict["optional"] as? Bool) ?? false
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                if isOptional { continue }
                throw InAppUpdateError.signatureVerificationFailed("Missing sealed resource: \(relativePath)")
            }
            let fileData = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            let actualHash2 = Data(SHA256.hash(data: fileData))
            guard actualHash2 == expectedHash2 else {
                throw InAppUpdateError.signatureVerificationFailed("Tampered resource: \(relativePath)")
            }
        }
    }
}

final class InAppReleaseUpdater: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var activeTask: URLSessionDownloadTask?
    private var activeSession: URLSession?
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private var currentSourceLabel = ""
    private var currentProgressHandler: (@Sendable (InAppUpdateStage) -> Void)?
    private var destinationZipURL: URL?
    private var isCancelled = false
    private let lock = NSLock()

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = activeTask
        let session = activeSession
        lock.unlock()
        task?.cancel()
        session?.invalidateAndCancel()
    }

    func prepareUpdate(
        candidates: [ReleaseDownloadCandidate],
        currentBundleURL: URL = Bundle.main.bundleURL,
        currentVersion: String = AppMetadata.versionShortString,
        expectedBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        expectedCertificateSHA1: String = AppMetadata.expectedReleaseSigningCertificateSHA1,
        onStageChange: @escaping @Sendable (InAppUpdateStage) -> Void
    ) async throws -> VerifiedStagedUpdate {
        guard currentBundleURL.pathExtension == "app" else {
            throw InAppUpdateError.invalidCurrentBundle
        }
        let parentDirectory = currentBundleURL.deletingLastPathComponent()
        let fileManager = FileManager.default
        guard fileManager.isWritableFile(atPath: parentDirectory.path),
              fileManager.isWritableFile(atPath: currentBundleURL.path)
        else {
            throw InAppUpdateError.destinationNotWritable(path: parentDirectory.path)
        }
        guard !candidates.isEmpty else {
            throw InAppUpdateError.noDownloadCandidates
        }
        guard let expectedBundleID = expectedBundleIdentifier, !expectedBundleID.isEmpty else {
            throw InAppUpdateError.invalidCurrentBundle
        }

        let stagingRoot = fileManager.temporaryDirectory
            .appendingPathComponent("StatusTrioUpdate-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        do {
            let zipURL = try await downloadWithFallback(
                candidates: candidates,
                stagingRoot: stagingRoot,
                onStageChange: onStageChange
            )

            try checkCancelled()
            onStageChange(.extracting)
            let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
            try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try await Task.detached(priority: .userInitiated) {
                try Self.extractArchive(zipURL: zipURL, destinationDirectory: extractDir)
            }.value

            try checkCancelled()
            onStageChange(.verifying)
            let stagedAppURL = try Self.locateAppBundle(in: extractDir)
            await Task.detached(priority: .userInitiated) {
                Self.stripQuarantineAttribute(at: stagedAppURL)
            }.value

            let verified = try await Task.detached(priority: .userInitiated) {
                try BundleUpdateVerifier.verifyStagedBundle(
                    at: stagedAppURL,
                    expectedBundleIdentifier: expectedBundleID,
                    currentVersion: currentVersion,
                    expectedCertificateSHA1: expectedCertificateSHA1
                )
            }.value

            try checkCancelled()
            onStageChange(.installing)
            return VerifiedStagedUpdate(
                stagedBundleURL: stagedAppURL,
                stagingRootURL: stagingRoot,
                bundleIdentifier: verified.bundleIdentifier,
                version: verified.version
            )
        } catch {
            try? fileManager.removeItem(at: stagingRoot)
            throw error
        }
    }

    private func checkCancelled() throws {
        lock.lock()
        let cancelled = isCancelled
        lock.unlock()
        if cancelled || Task.isCancelled {
            throw InAppUpdateError.cancelled
        }
    }

    private func downloadWithFallback(
        candidates: [ReleaseDownloadCandidate],
        stagingRoot: URL,
        onStageChange: @escaping @Sendable (InAppUpdateStage) -> Void
    ) async throws -> URL {
        var lastError: Error?
        for candidate in candidates {
            try checkCancelled()
            let targetZip = stagingRoot.appendingPathComponent("update.zip")
            try? FileManager.default.removeItem(at: targetZip)
            do {
                onStageChange(.downloading(sourceLabel: candidate.sourceLabel, bytesWritten: 0, totalBytes: -1))
                return try await downloadSingle(
                    candidate: candidate,
                    destinationURL: targetZip,
                    onStageChange: onStageChange
                )
            } catch InAppUpdateError.cancelled {
                throw InAppUpdateError.cancelled
            } catch {
                lastError = error
            }
        }
        throw lastError ?? InAppUpdateError.downloadFailed("Unknown error")
    }

    private func downloadSingle(
        candidate: ReleaseDownloadCandidate,
        destinationURL: URL,
        onStageChange: @escaping @Sendable (InAppUpdateStage) -> Void
    ) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)

        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if isCancelled {
                lock.unlock()
                session.invalidateAndCancel()
                continuation.resume(throwing: InAppUpdateError.cancelled)
                return
            }
            currentSourceLabel = candidate.sourceLabel
            currentProgressHandler = onStageChange
            destinationZipURL = destinationURL
            downloadContinuation = continuation
            activeSession = session
            var request = URLRequest(url: candidate.url)
            request.setValue("StatusTrio-LiquidGlass", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            activeTask = task
            lock.unlock()
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        lock.lock()
        let label = currentSourceLabel
        let handler = currentProgressHandler
        lock.unlock()
        handler?(.downloading(sourceLabel: label, bytesWritten: totalBytesWritten, totalBytes: totalBytesExpectedToWrite))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        let destination = destinationZipURL
        lock.unlock()
        guard let destination else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finishDownload(with: .failure(InAppUpdateError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finishDownload(with: .success(destination))
        } catch {
            finishDownload(with: .failure(InAppUpdateError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            finishDownload(with: .failure(InAppUpdateError.cancelled))
        } else {
            finishDownload(with: .failure(InAppUpdateError.downloadFailed(error.localizedDescription)))
        }
    }

    private func finishDownload(with result: Result<URL, Error>) {
        lock.lock()
        let continuation = downloadContinuation
        let session = activeSession
        downloadContinuation = nil
        activeTask = nil
        activeSession = nil
        currentProgressHandler = nil
        lock.unlock()
        session?.finishTasksAndInvalidate()
        continuation?.resume(with: result)
    }

    private static func extractArchive(zipURL: URL, destinationDirectory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-xk", zipURL.path, destinationDirectory.path]
        let stderrPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw InAppUpdateError.extractionFailed(message?.isEmpty == false ? message! : "ditto exit \(process.terminationStatus)")
        }
    }

    static func locateAppBundle(in directory: URL) throws -> URL {
        let fileManager = FileManager.default
        let topItems = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        if let direct = topItems.first(where: { isValidAppBundle($0) }) {
            return direct
        }
        for item in topItems {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: item.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else { continue }
            let nested = (try? fileManager.contentsOfDirectory(
                at: item,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            if let match = nested.first(where: { isValidAppBundle($0) }) {
                return match
            }
        }
        throw InAppUpdateError.appBundleNotFound
    }

    private static func isValidAppBundle(_ url: URL) -> Bool {
        guard url.pathExtension == "app" else { return false }
        return FileManager.default.fileExists(
            atPath: url.appendingPathComponent("Contents/Info.plist").path
        )
    }

    private static func stripQuarantineAttribute(at appURL: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-dr", "com.apple.quarantine", appURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
