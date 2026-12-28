import Foundation

struct GitHubReleaseInfo: Decodable, Equatable, Sendable {
    struct Asset: Decodable, Equatable, Sendable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let name: String?
    let htmlURL: URL
    let body: String?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case body
        case assets
    }
}

enum GitHubReleaseUpdateResult: Equatable, Sendable {
    case updateAvailable(
        release: GitHubReleaseInfo,
        currentVersion: String,
        latestVersion: String
    )
    case upToDate(currentVersion: String, latestVersion: String)
}

enum GitHubReleaseUpdateError: LocalizedError, Sendable {
    case invalidEndpoint
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Invalid GitHub Releases API URL."
        case .httpStatus(let code):
            return "GitHub Releases API returned HTTP \(code)."
        }
    }
}

enum GitHubReleaseUpdateChecker {
    static func latestReleaseEndpoint(repository: String = AppMetadata.forkRepositorySlug) -> URL? {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
    }

    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func numericComponents(of raw: String) -> [Int]? {
        let normalized = normalizeVersion(raw)
        let core = normalized.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? normalized
        let parts = core.split(separator: ".")
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard let value = Int(part), value >= 0 else { return nil }
            numbers.append(value)
        }
        return numbers
    }

    static func isRemoteVersionNewer(_ remoteTag: String, than currentVersion: String) -> Bool {
        guard let remote = numericComponents(of: remoteTag),
              let current = numericComponents(of: currentVersion)
        else {
            return normalizeVersion(remoteTag) != normalizeVersion(currentVersion)
        }
        let count = max(remote.count, current.count)
        for index in 0..<count {
            let remoteValue = index < remote.count ? remote[index] : 0
            let currentValue = index < current.count ? current[index] : 0
            if remoteValue != currentValue {
                return remoteValue > currentValue
            }
        }
        return false
    }

    static func preferredDownloadURL(for release: GitHubReleaseInfo) -> URL? {
        if let zipAsset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) {
            return zipAsset.browserDownloadURL
        }
        if let dmgAsset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) {
            return dmgAsset.browserDownloadURL
        }
        return nil
    }

    static func evaluate(
        release: GitHubReleaseInfo,
        currentVersion: String
    ) -> GitHubReleaseUpdateResult {
        let normalizedCurrent = normalizeVersion(currentVersion)
        let normalizedRemote = normalizeVersion(release.tagName)
        if isRemoteVersionNewer(normalizedRemote, than: normalizedCurrent) {
            return .updateAvailable(
                release: release,
                currentVersion: normalizedCurrent,
                latestVersion: normalizedRemote
            )
        }
        return .upToDate(
            currentVersion: normalizedCurrent,
            latestVersion: normalizedRemote
        )
    }

    static func fetchLatestRelease(
        repository: String = AppMetadata.forkRepositorySlug,
        session: URLSession = .shared
    ) async throws -> GitHubReleaseInfo {
        guard let url = latestReleaseEndpoint(repository: repository) else {
            throw GitHubReleaseUpdateError.invalidEndpoint
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("StatusTrio-LiquidGlass", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw GitHubReleaseUpdateError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
    }

    static func checkForUpdates(
        currentVersion: String = AppMetadata.versionShortString,
        repository: String = AppMetadata.forkRepositorySlug,
        session: URLSession = .shared
    ) async throws -> GitHubReleaseUpdateResult {
        let release = try await fetchLatestRelease(repository: repository, session: session)
        return evaluate(release: release, currentVersion: currentVersion)
    }

    static func summarizedNotes(_ body: String?, maxLines: Int = 6) -> String? {
        guard let body else { return nil }
        let cleaned = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("|") && !$0.hasPrefix(">") }
        guard !cleaned.isEmpty else { return nil }
        let limited = cleaned.prefix(maxLines)
        let summary = limited.joined(separator: "\n")
        return cleaned.count > maxLines ? summary + "\n…" : summary
    }
}
