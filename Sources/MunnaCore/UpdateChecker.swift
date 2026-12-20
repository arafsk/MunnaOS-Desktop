import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A version number like "0.1.0" (major.minor.patch). Missing parts count as 0.
public struct AppVersion: Equatable, Comparable, CustomStringConvertible, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Accepts "1", "1.2", "1.2.3", with an optional leading "v".
    /// A suffix like "-beta" is ignored when comparing versions.
    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" }) { s = String(s[..<cut]) }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        self.major = numbers[0]
        self.minor = numbers.count > 1 ? numbers[1] : 0
        self.patch = numbers.count > 2 ? numbers[2] : 0
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// One asset of a GitHub Release (only the fields the update check needs).
public struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    public let name: String
    public let browserDownloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }

    public init(name: String, browserDownloadURL: URL) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
    }
}

/// One entry of GitHub's "list releases" response (`/repos/{owner}/{repo}/releases`).
public struct GitHubRelease: Codable, Equatable, Sendable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let htmlURL: URL?
    public let draft: Bool
    public let prerelease: Bool
    public let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body
        case htmlURL = "html_url"
        case draft, prerelease, assets
    }

    public init(tagName: String, name: String? = nil, body: String? = nil,
                htmlURL: URL? = nil, draft: Bool = false, prerelease: Bool = false,
                assets: [GitHubReleaseAsset] = []) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decode(String.self, forKey: .tagName)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        htmlURL = try c.decodeIfPresent(URL.self, forKey: .htmlURL)
        draft = try c.decodeIfPresent(Bool.self, forKey: .draft) ?? false
        prerelease = try c.decodeIfPresent(Bool.self, forKey: .prerelease) ?? false
        assets = try c.decodeIfPresent([GitHubReleaseAsset].self, forKey: .assets) ?? []
    }
}

/// A newer version of the app found on GitHub Releases.
public struct AppUpdate: Equatable, Sendable {
    public let version: AppVersion
    public let tag: String
    public let title: String?
    public let notes: String?
    public let pageURL: URL?
    /// The `.dmg` download when the release has one, otherwise the release page.
    public let downloadURL: URL?

    public init(version: AppVersion, tag: String, title: String? = nil, notes: String? = nil,
                pageURL: URL? = nil, downloadURL: URL? = nil) {
        self.version = version
        self.tag = tag
        self.title = title
        self.notes = notes
        self.pageURL = pageURL
        self.downloadURL = downloadURL
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate(current: AppVersion)
    case updateAvailable(AppUpdate)
}

public enum UpdateCheckError: Error, Equatable, LocalizedError {
    case invalidCurrentVersion(String)
    case noReleasesFound

    public var errorDescription: String? {
        switch self {
        case .invalidCurrentVersion(let value):
            return "The app version \"\(value)\" is not valid."
        case .noReleasesFound:
            return "No app releases were found on GitHub."
        }
    }
}

/// Checks GitHub Releases for a newer version of MunnaOS Desktop.
///
/// Release convention: app releases are tagged `app-vX.Y.Z` (for example `app-v0.2.0`)
/// and should include a `.dmg` asset. The same GitHub repository also hosts the base
/// image releases (`base-...`), which are ignored here.
///
/// Privacy: the only thing sent is the app version, in the HTTP User-Agent header.
/// No account, device name or identifier is sent.
public enum UpdateChecker {
    public static let defaultReleasesURL = URL(string: "https://api.github.com/repos/arafsk/MunnaOS-Desktop/releases?per_page=30")!
    public static let appTagPrefix = "app-"

    /// Extracts the version from a release tag such as `app-v0.2.0` -> 0.2.0.
    public static func version(fromTag tag: String, prefix: String = appTagPrefix) -> AppVersion? {
        guard tag.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        return AppVersion(String(tag.dropFirst(prefix.count)))
    }

    /// Picks the newest non-draft, non-prerelease `app-...` release from a GitHub release list.
    public static func latestAppUpdate(in releases: [GitHubRelease],
                                       tagPrefix: String = appTagPrefix) -> AppUpdate? {
        var best: (AppVersion, GitHubRelease)?
        for release in releases where !release.draft && !release.prerelease {
            guard let v = version(fromTag: release.tagName, prefix: tagPrefix) else { continue }
            if let current = best {
                if v > current.0 { best = (v, release) }
            } else {
                best = (v, release)
            }
        }
        guard let (version, release) = best else { return nil }
        let dmg = release.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        return AppUpdate(version: version,
                         tag: release.tagName,
                         title: release.name,
                         notes: release.body,
                         pageURL: release.htmlURL,
                         downloadURL: dmg?.browserDownloadURL ?? release.htmlURL)
    }

    /// Fetches the release list from GitHub and compares it with `currentVersion`.
    public static func checkForUpdate(currentVersion: String,
                                      releasesURL: URL = defaultReleasesURL,
                                      tagPrefix: String = appTagPrefix,
                                      retry: RetryPolicy = RetryPolicy(),
                                      sessionConfiguration: URLSessionConfiguration = .ephemeral) async throws -> UpdateCheckResult {
        guard let current = AppVersion(currentVersion) else {
            throw UpdateCheckError.invalidCurrentVersion(currentVersion)
        }
        var attempt = 0
        var lastError: Error?
        while attempt < retry.maxAttempts {
            attempt += 1
            do {
                var request = URLRequest(url: releasesURL)
                request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                request.timeoutInterval = 30
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("MunnaOS-Desktop/\(current)", forHTTPHeaderField: "User-Agent")
                let session = URLSession(configuration: sessionConfiguration)
                defer { session.finishTasksAndInvalidate() }
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw DownloadError.notHTTP }
                guard (200..<300).contains(http.statusCode) else {
                    throw DownloadError.badStatus(http.statusCode)
                }
                let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
                guard let update = latestAppUpdate(in: releases, tagPrefix: tagPrefix) else {
                    return .upToDate(current: current)
                }
                return update.version > current ? .updateAvailable(update) : .upToDate(current: current)
            } catch {
                lastError = error
                if attempt < retry.maxAttempts, isRetryable(error) {
                    let delay = min(retry.maxDelay, retry.initialDelay * pow(2, Double(max(0, attempt - 1))))
                    if delay > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    }
                    continue
                }
                throw error
            }
        }
        throw lastError ?? DownloadError.invalidResponse
    }

    private static func isRetryable(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled, .badURL, .unsupportedURL, .fileDoesNotExist, .noPermissionsToReadFile:
                return false
            default:
                return true
            }
        }
        if let dl = error as? DownloadError {
            switch dl {
            case .badStatus(let code):
                return code == 408 || code == 429 || (500...599).contains(code)
            case .notHTTP, .invalidResponse, .incomplete:
                return true
            case .cancelled:
                return false
            }
        }
        return false
    }
}
