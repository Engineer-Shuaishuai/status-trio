import Foundation

enum ReleaseUpdateChannel: String, Equatable, Sendable {
    case github
    case gitee

    func displayName(isChinese: Bool) -> String {
        switch self {
        case .github:
            return "GitHub"
        case .gitee:
            return isChinese ? "Gitee 镜像" : "Gitee Mirror"
        }
    }
}

struct ReleaseDownloadCandidate: Equatable, Sendable {
    let sourceLabel: String
    let url: URL
}

struct ResolvedReleaseUpdate: Equatable, Sendable {
    let channel: ReleaseUpdateChannel
    let result: GitHubReleaseUpdateResult
}

struct ReleaseChannelCheckStatus: Equatable, Sendable, Identifiable {
    let channel: ReleaseUpdateChannel
    let release: GitHubReleaseInfo?
    let latestVersion: String?
    let hasUpdate: Bool
    let errorMessage: String?

    var id: ReleaseUpdateChannel { channel }

    var downloadCandidates: [ReleaseDownloadCandidate] {
        guard let release, hasUpdate else { return [] }
        return GitHubReleaseUpdateChecker.downloadCandidatesForSelectedChannel(
            for: release,
            channel: channel
        )
    }
}

struct DualChannelUpdateCheckReport: Equatable, Sendable {
    let currentVersion: String
    let channels: [ReleaseChannelCheckStatus]

    var giteeStatus: ReleaseChannelCheckStatus? {
        channels.first(where: { $0.channel == .gitee })
    }

    var githubStatus: ReleaseChannelCheckStatus? {
        channels.first(where: { $0.channel == .github })
    }

    /// Prefers Gitee whenever Gitee has an updatable release; falls back to GitHub otherwise.
    var preferredUpdatableChannel: ReleaseChannelCheckStatus? {
        if let gitee = giteeStatus, gitee.hasUpdate {
            return gitee
        }
        if let github = githubStatus, github.hasUpdate {
            return github
        }
        return nil
    }

    var hasAnyUpdate: Bool {
        preferredUpdatableChannel != nil
    }

    var anySucceeded: Bool {
        channels.contains(where: { $0.release != nil })
    }

    var highestKnownVersion: String? {
        let versions = channels.compactMap(\.latestVersion)
        return versions.reduce(nil) { current, candidate in
            guard let current else { return candidate }
            return GitHubReleaseUpdateChecker.isRemoteVersionNewer(candidate, than: current)
                ? candidate
                : current
        }
    }

    func status(for channel: ReleaseUpdateChannel) -> ReleaseChannelCheckStatus? {
        channels.first(where: { $0.channel == channel })
    }
}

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

struct GiteeReleasePayload: Decodable, Equatable, Sendable {
    struct Asset: Decodable, Equatable, Sendable {
        let name: String?
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let assets: [Asset]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case assets
    }

    func toReleaseInfo(repository: String = AppMetadata.giteeRepositorySlug) -> GitHubReleaseInfo? {
        let encodedTag = tagName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tagName
        guard let htmlURL = URL(string: "https://gitee.com/\(repository)/releases/tag/\(encodedTag)") else {
            return nil
        }
        let mappedAssets: [GitHubReleaseInfo.Asset] = (assets ?? []).compactMap { asset in
            let lowerURL = asset.browserDownloadURL.absoluteString.lowercased()
            if lowerURL.contains("/repository/archive/") || lowerURL.contains("/archive/refs/") {
                return nil
            }
            let inferredName = asset.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let assetName = (inferredName?.isEmpty == false)
                ? inferredName!
                : asset.browserDownloadURL.lastPathComponent
            return GitHubReleaseInfo.Asset(name: assetName, browserDownloadURL: asset.browserDownloadURL)
        }
        return GitHubReleaseInfo(
            tagName: tagName,
            name: name,
            htmlURL: htmlURL,
            body: body,
            assets: mappedAssets
        )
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
    case rateLimited(resetDate: Date?)
    case invalidRedirect(URL?)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Invalid GitHub Releases API URL."
        case .httpStatus(let code):
            return "GitHub Releases API returned HTTP \(code)."
        case .rateLimited(let resetDate):
            if let resetDate {
                return "GitHub API rate limit exceeded; resets at \(resetDate)."
            }
            return "GitHub API rate limit exceeded."
        case .invalidRedirect(let url):
            return "GitHub Releases redirect did not contain a version tag: \(url?.absoluteString ?? "nil")."
        }
    }
}

enum GitHubReleaseUpdateChecker {
    static func latestReleaseWebEndpoint(repository: String = AppMetadata.forkRepositorySlug) -> URL? {
        URL(string: "https://github.com/\(repository)/releases/latest")
    }

    static func latestReleaseEndpoint(repository: String = AppMetadata.forkRepositorySlug) -> URL? {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
    }

    static func latestGiteeReleaseEndpoint(repository: String = AppMetadata.giteeRepositorySlug) -> URL? {
        URL(string: "https://gitee.com/api/v5/repos/\(repository)/releases/latest")
    }

    static let defaultAppZipAssetName = "StatusTrio-LiquidGlass-app.zip"

    static func tag(fromResolvedLatestURL url: URL) -> String? {
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count >= 2 else { return nil }
        let markerIndex = components.count - 2
        guard components[markerIndex] == "tag" else { return nil }
        let tag = components.last ?? ""
        return tag.isEmpty ? nil : tag.removingPercentEncoding ?? tag
    }

    static func synthesizedRelease(tag: String, repository: String = AppMetadata.forkRepositorySlug) -> GitHubReleaseInfo? {
        let normalizedTag = normalizeVersion(tag)
        guard !normalizedTag.isEmpty,
              let htmlURL = URL(string: "https://github.com/\(repository)/releases/tag/\(tag)")
        else { return nil }
        let downloadURL = URL(
            string: "https://github.com/\(repository)/releases/download/\(tag)/StatusTrio-LiquidGlass-app.zip"
        )
        let assets = downloadURL.map {
            [GitHubReleaseInfo.Asset(name: "StatusTrio-LiquidGlass-app.zip", browserDownloadURL: $0)]
        } ?? []
        return GitHubReleaseInfo(
            tagName: tag,
            name: normalizedTag,
            htmlURL: htmlURL,
            body: nil,
            assets: assets
        )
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
        let installableAssets = release.assets.filter { asset in
            let lowerURL = asset.browserDownloadURL.absoluteString.lowercased()
            return !lowerURL.contains("/repository/archive/") && !lowerURL.contains("/archive/refs/")
        }
        if let appZip = installableAssets.first(where: {
            let lower = $0.name.lowercased()
            return lower.hasSuffix("-app.zip") || (lower.contains("statustrio") && lower.hasSuffix(".zip"))
        }) {
            return appZip.browserDownloadURL
        }
        if let zipAsset = installableAssets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) {
            return zipAsset.browserDownloadURL
        }
        if let dmgAsset = installableAssets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) {
            return dmgAsset.browserDownloadURL
        }
        return nil
    }

    static func downloadCandidates(
        for release: GitHubReleaseInfo,
        channel: ReleaseUpdateChannel,
        githubRepository: String = AppMetadata.forkRepositorySlug,
        giteeRepository: String = AppMetadata.giteeRepositorySlug
    ) -> [ReleaseDownloadCandidate] {
        let encodedTag = release.tagName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? release.tagName
        let preferredAsset = release.assets.first(where: { $0.browserDownloadURL == preferredDownloadURL(for: release) })
        let assetFileName = preferredAsset?.name.isEmpty == false
            ? preferredAsset!.name
            : defaultAppZipAssetName
        let encodedAsset = assetFileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? assetFileName

        let githubURL = URL(string: "https://github.com/\(githubRepository)/releases/download/\(encodedTag)/\(encodedAsset)")
        let giteeURL = URL(string: "https://gitee.com/\(giteeRepository)/releases/download/\(encodedTag)/\(encodedAsset)")

        var candidates: [ReleaseDownloadCandidate] = []
        var seen = Set<String>()
        func append(_ label: String, _ url: URL?) {
            guard let url else { return }
            let key = url.absoluteString
            guard seen.insert(key).inserted else { return }
            candidates.append(ReleaseDownloadCandidate(sourceLabel: label, url: url))
        }

        if let direct = preferredDownloadURL(for: release) {
            append(channel == .gitee ? "Gitee" : "GitHub", direct)
        }
        switch channel {
        case .github:
            append("GitHub", githubURL)
            append("Gitee", giteeURL)
        case .gitee:
            append("Gitee", giteeURL)
            append("GitHub", githubURL)
        }
        if let githubURL {
            append("GitHub Mirror", UpdateSource.ghProxy.url(for: githubURL))
            append("GitHub Mirror", UpdateSource.ghFast.url(for: githubURL))
        }
        return candidates
    }

    static func downloadCandidatesForSelectedChannel(
        for release: GitHubReleaseInfo,
        channel: ReleaseUpdateChannel,
        githubRepository: String = AppMetadata.forkRepositorySlug,
        giteeRepository: String = AppMetadata.giteeRepositorySlug
    ) -> [ReleaseDownloadCandidate] {
        let encodedTag = release.tagName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? release.tagName
        let preferredAsset = release.assets.first(where: { $0.browserDownloadURL == preferredDownloadURL(for: release) })
        let assetFileName = preferredAsset?.name.isEmpty == false
            ? preferredAsset!.name
            : defaultAppZipAssetName
        let encodedAsset = assetFileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? assetFileName

        var candidates: [ReleaseDownloadCandidate] = []
        var seen = Set<String>()
        func append(_ label: String, _ url: URL?) {
            guard let url else { return }
            let key = url.absoluteString
            guard seen.insert(key).inserted else { return }
            candidates.append(ReleaseDownloadCandidate(sourceLabel: label, url: url))
        }

        switch channel {
        case .gitee:
            if let direct = preferredDownloadURL(for: release) {
                append("Gitee", direct)
            }
            let giteeURL = URL(string: "https://gitee.com/\(giteeRepository)/releases/download/\(encodedTag)/\(encodedAsset)")
            append("Gitee", giteeURL)
        case .github:
            if let direct = preferredDownloadURL(for: release) {
                append("GitHub", direct)
            }
            let githubURL = URL(string: "https://github.com/\(githubRepository)/releases/download/\(encodedTag)/\(encodedAsset)")
            append("GitHub", githubURL)
            if let githubURL {
                append("GitHub Mirror", UpdateSource.ghProxy.url(for: githubURL))
                append("GitHub Mirror", UpdateSource.ghFast.url(for: githubURL))
            }
        }
        return candidates
    }

    static func checkBothChannels(
        currentVersion: String = AppMetadata.versionShortString,
        githubRepository: String = AppMetadata.forkRepositorySlug,
        giteeRepository: String = AppMetadata.giteeRepositorySlug,
        session: URLSession = .shared
    ) async -> DualChannelUpdateCheckReport {
        await checkBothChannels(
            currentVersion: currentVersion,
            fetchGitee: {
                try await fetchLatestGiteeRelease(repository: giteeRepository, session: session)
            },
            fetchGitHub: {
                try await fetchLatestRelease(repository: githubRepository, session: session)
            }
        )
    }

    static func checkBothChannels(
        currentVersion: String,
        fetchGitee: @escaping @Sendable () async throws -> GitHubReleaseInfo,
        fetchGitHub: @escaping @Sendable () async throws -> GitHubReleaseInfo
    ) async -> DualChannelUpdateCheckReport {
        let normalizedCurrent = normalizeVersion(currentVersion)
        async let giteeOutcome = probeChannel(
            .gitee,
            currentVersion: normalizedCurrent,
            fetch: fetchGitee
        )
        async let githubOutcome = probeChannel(
            .github,
            currentVersion: normalizedCurrent,
            fetch: fetchGitHub
        )
        let (giteeStatus, githubStatus) = await (giteeOutcome, githubOutcome)
        return DualChannelUpdateCheckReport(
            currentVersion: normalizedCurrent,
            channels: [giteeStatus, githubStatus]
        )
    }

    private static func probeChannel(
        _ channel: ReleaseUpdateChannel,
        currentVersion: String,
        fetch: @escaping @Sendable () async throws -> GitHubReleaseInfo
    ) async -> ReleaseChannelCheckStatus {
        do {
            let release = try await fetch()
            let latest = normalizeVersion(release.tagName)
            let isNewer = isRemoteVersionNewer(latest, than: currentVersion)
            let hasDownloadableAsset = preferredDownloadURL(for: release) != nil
            if isNewer && !hasDownloadableAsset {
                return ReleaseChannelCheckStatus(
                    channel: channel,
                    release: release,
                    latestVersion: latest,
                    hasUpdate: false,
                    errorMessage: "该版本缺少可安装附件"
                )
            }
            return ReleaseChannelCheckStatus(
                channel: channel,
                release: release,
                latestVersion: latest,
                hasUpdate: isNewer && hasDownloadableAsset,
                errorMessage: nil
            )
        } catch {
            return ReleaseChannelCheckStatus(
                channel: channel,
                release: nil,
                latestVersion: nil,
                hasUpdate: false,
                errorMessage: error.localizedDescription
            )
        }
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

    static func fetchLatestReleaseViaWeb(
        repository: String = AppMetadata.forkRepositorySlug,
        session: URLSession = .shared
    ) async throws -> GitHubReleaseInfo {
        guard let url = latestReleaseWebEndpoint(repository: repository) else {
            throw GitHubReleaseUpdateError.invalidEndpoint
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "GET"
        request.setValue("StatusTrio-LiquidGlass", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubReleaseUpdateError.invalidRedirect(response.url)
        }
        guard (200...399).contains(http.statusCode) else {
            throw GitHubReleaseUpdateError.httpStatus(http.statusCode)
        }
        let resolvedURL = http.url ?? url
        guard resolvedURL != url,
              let tag = tag(fromResolvedLatestURL: resolvedURL),
              let release = synthesizedRelease(tag: tag, repository: repository)
        else {
            throw GitHubReleaseUpdateError.invalidRedirect(resolvedURL)
        }
        return release
    }

    static func fetchLatestReleaseViaAPI(
        repository: String = AppMetadata.forkRepositorySlug,
        session: URLSession = .shared
    ) async throws -> GitHubReleaseInfo {
        guard let url = latestReleaseEndpoint(repository: repository) else {
            throw GitHubReleaseUpdateError.invalidEndpoint
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("StatusTrio-LiquidGlass", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 403 || http.statusCode == 429 {
                let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset")
                    .flatMap(TimeInterval.init)
                    .map(Date.init(timeIntervalSince1970:))
                throw GitHubReleaseUpdateError.rateLimited(resetDate: reset)
            }
            throw GitHubReleaseUpdateError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
    }

    static func fetchLatestRelease(
        repository: String = AppMetadata.forkRepositorySlug,
        session: URLSession = .shared
    ) async throws -> GitHubReleaseInfo {
        // GitHub's unauthenticated REST API caps a shared egress IP at 60
        // requests/hour. The public `/releases/latest` web redirect carries the
        // same tag without consuming that quota, so it is the primary channel;
        // the JSON API is only a fallback for an unexpected redirect shape.
        do {
            return try await fetchLatestReleaseViaWeb(repository: repository, session: session)
        } catch {
            // If github.com itself failed at the transport layer (timeout, DNS,
            // blocked network), do not burn another timeout on api.github.com;
            // let the caller fall back to Gitee immediately.
            if error is URLError || error is CancellationError {
                throw error
            }
            return try await fetchLatestReleaseViaAPI(repository: repository, session: session)
        }
    }

    static func fetchLatestGiteeRelease(
        repository: String = AppMetadata.giteeRepositorySlug,
        session: URLSession = .shared
    ) async throws -> GitHubReleaseInfo {
        guard let url = latestGiteeReleaseEndpoint(repository: repository) else {
            throw GitHubReleaseUpdateError.invalidEndpoint
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("StatusTrio-LiquidGlass", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw GitHubReleaseUpdateError.httpStatus(http.statusCode)
        }
        let payload = try JSONDecoder().decode(GiteeReleasePayload.self, from: data)
        guard let release = payload.toReleaseInfo(repository: repository) else {
            throw GitHubReleaseUpdateError.invalidEndpoint
        }
        return release
    }

    static func fetchLatestRelease(
        preference: UpdatePreference,
        githubRepository: String = AppMetadata.forkRepositorySlug,
        giteeRepository: String = AppMetadata.giteeRepositorySlug,
        session: URLSession = .shared,
        githubHeadStart: Duration = .milliseconds(2500)
    ) async throws -> (release: GitHubReleaseInfo, channel: ReleaseUpdateChannel) {
        if preference == .giteeFirst {
            do {
                let release = try await fetchLatestGiteeRelease(repository: giteeRepository, session: session)
                return (release, .gitee)
            } catch {
                if error is CancellationError { throw error }
                let release = try await fetchLatestRelease(repository: githubRepository, session: session)
                return (release, .github)
            }
        }

        return try await fetchGitHubFirstWithStaggeredGiteeFallback(
            githubHeadStart: githubHeadStart,
            fetchGitHub: {
                try await fetchLatestRelease(repository: githubRepository, session: session)
            },
            fetchGitee: {
                try await fetchLatestGiteeRelease(repository: giteeRepository, session: session)
            }
        )
    }

    /// Gives GitHub a short head start, then races Gitee concurrently if GitHub
    /// has not answered yet. Overseas users stay on GitHub without touching
    /// Gitee; mainland China users transparently complete via Gitee in ~3s
    /// instead of waiting through full timeouts.
    static func fetchGitHubFirstWithStaggeredGiteeFallback(
        githubHeadStart: Duration = .milliseconds(2500),
        fetchGitHub: @escaping @Sendable () async throws -> GitHubReleaseInfo,
        fetchGitee: @escaping @Sendable () async throws -> GitHubReleaseInfo
    ) async throws -> (release: GitHubReleaseInfo, channel: ReleaseUpdateChannel) {
        enum AttemptOutcome: Sendable {
            case success(GitHubReleaseInfo, ReleaseUpdateChannel)
            case failure(Error)
            case headStartElapsed
        }

        return try await withThrowingTaskGroup(of: AttemptOutcome.self) { group in
            group.addTask {
                do {
                    let release = try await fetchGitHub()
                    return .success(release, .github)
                } catch {
                    return .failure(error)
                }
            }

            var giteeTaskLaunched = false
            func launchGiteeIfNeeded() {
                guard !giteeTaskLaunched else { return }
                giteeTaskLaunched = true
                group.addTask {
                    do {
                        let release = try await fetchGitee()
                        return .success(release, .gitee)
                    } catch {
                        return .failure(error)
                    }
                }
            }

            group.addTask {
                try? await Task.sleep(for: githubHeadStart)
                return .headStartElapsed
            }

            var lastRealError: Error?
            var realFailures = 0
            while let outcome = try await group.next() {
                switch outcome {
                case let .success(release, channel):
                    group.cancelAll()
                    return (release, channel)
                case .headStartElapsed:
                    if Task.isCancelled {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    launchGiteeIfNeeded()
                case let .failure(error):
                    if error is CancellationError, Task.isCancelled {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    lastRealError = error
                    realFailures += 1
                    launchGiteeIfNeeded()
                    if realFailures >= 2 {
                        group.cancelAll()
                        throw lastRealError ?? GitHubReleaseUpdateError.invalidEndpoint
                    }
                }
            }
            throw lastRealError ?? GitHubReleaseUpdateError.invalidEndpoint
        }
    }

    static func checkForUpdates(
        preference: UpdatePreference,
        currentVersion: String = AppMetadata.versionShortString,
        githubRepository: String = AppMetadata.forkRepositorySlug,
        giteeRepository: String = AppMetadata.giteeRepositorySlug,
        session: URLSession = .shared
    ) async throws -> ResolvedReleaseUpdate {
        let fetched = try await fetchLatestRelease(
            preference: preference,
            githubRepository: githubRepository,
            giteeRepository: giteeRepository,
            session: session
        )
        return ResolvedReleaseUpdate(
            channel: fetched.channel,
            result: evaluate(release: fetched.release, currentVersion: currentVersion)
        )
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
