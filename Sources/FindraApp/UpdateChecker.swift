import AppKit
import Foundation

enum FindraLinks {
    static let website = URL(string: "https://findra.top")!
    static let help = URL(string: "https://findra.top")!
    static let repository = URL(string: "https://github.com/MOXHTech/findra-app")!
    static let releases = URL(string: "https://github.com/MOXHTech/findra-app/releases")!
    static let issues = URL(string: "https://github.com/MOXHTech/findra-app/issues")!
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/MOXHTech/findra-app/releases/latest")!
}

struct SemanticVersion: Comparable, Equatable, Hashable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: String?

    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
        let baseAndMeta = stripped.split(separator: "+", maxSplits: 1)[0]
        let parts = baseAndMeta.split(separator: "-", maxSplits: 1)
        let numbers = parts[0].split(separator: ".").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers[2]
        self.prerelease = parts.count > 1 ? String(parts[1]) : nil
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case let (l?, r?):
            return l.localizedStandardCompare(r) == .orderedAscending
        }
    }
}

struct ReleaseUpdate: Equatable, Sendable {
    let version: String
    let releaseNotesURL: URL
    let downloadURL: URL
    let publishedAt: String?
}

enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(ReleaseUpdate)
    case failed(String)

    var availableUpdate: ReleaseUpdate? {
        if case .available(let update) = self { return update }
        return nil
    }
}

private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let htmlURL: URL
    let publishedAt: String?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case assets
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    typealias ReleaseFetcher = @Sendable () async throws -> Data

    @Published private(set) var state: UpdateState = .idle

    private let currentVersion: String
    private let architecture: String
    private let defaults: UserDefaults
    private let now: () -> Date
    private let fetchLatestRelease: ReleaseFetcher
    private let autoCheckInterval: TimeInterval = 24 * 60 * 60
    private static let lastCheckKey = "lastUpdateCheckAt"

    init(
        currentVersion: String = appVersion,
        architecture: String? = nil,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        fetchLatestRelease: ReleaseFetcher? = nil
    ) {
        self.currentVersion = currentVersion
        self.architecture = architecture ?? Self.currentArchitecture
        self.defaults = defaults
        self.now = now
        self.fetchLatestRelease = fetchLatestRelease ?? Self.defaultFetcher(currentVersion: currentVersion)
    }

    func checkForUpdates() async {
        guard state != .checking else { return }
        state = .checking
        do {
            let data = try await fetchLatestRelease()
            defaults.set(now().timeIntervalSince1970, forKey: Self.lastCheckKey)
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            if let update = Self.resolveUpdate(from: release, currentVersion: currentVersion, architecture: architecture) {
                state = .available(update)
            } else {
                state = .upToDate(currentVersion: currentVersion)
            }
        } catch {
            state = .failed("Unable to check for updates: \(error.localizedDescription)")
        }
    }

    func checkAutomaticallyIfNeeded(enabled: Bool) async {
        guard enabled else { return }
        let lastCheck = defaults.double(forKey: Self.lastCheckKey)
        if lastCheck > 0, now().timeIntervalSince1970 - lastCheck < autoCheckInterval {
            return
        }
        await checkForUpdates()
    }

    func openDownload() {
        guard let update = state.availableUpdate else { return }
        NSWorkspace.shared.open(update.downloadURL)
    }

    func openReleaseNotes() {
        let url = state.availableUpdate?.releaseNotesURL ?? FindraLinks.releases
        NSWorkspace.shared.open(url)
    }

    private static func resolveUpdate(
        from release: GitHubRelease,
        currentVersion: String,
        architecture: String
    ) -> ReleaseUpdate? {
        guard
            let latest = SemanticVersion(release.tagName),
            let current = SemanticVersion(currentVersion),
            latest > current
        else {
            return nil
        }

        let normalizedVersion = release.tagName.hasPrefix("v") || release.tagName.hasPrefix("V")
            ? String(release.tagName.dropFirst())
            : release.tagName
        let downloadURL = preferredDownloadURL(from: release.assets, architecture: architecture) ?? release.htmlURL
        return ReleaseUpdate(
            version: normalizedVersion,
            releaseNotesURL: release.htmlURL,
            downloadURL: downloadURL,
            publishedAt: release.publishedAt
        )
    }

    private static func preferredDownloadURL(from assets: [GitHubRelease.Asset], architecture: String) -> URL? {
        let archToken = architecture.lowercased()
        let matchingArch = assets.filter { $0.name.lowercased().contains(archToken) }
        if let dmg = matchingArch.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) {
            return dmg.browserDownloadURL
        }
        if let zip = matchingArch.first(where: { $0.name.lowercased().hasSuffix(".zip") }) {
            return zip.browserDownloadURL
        }
        return assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })?.browserDownloadURL
    }

    private static var currentArchitecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    private static func defaultFetcher(currentVersion: String) -> ReleaseFetcher {
        {
            var request = URLRequest(url: FindraLinks.latestReleaseAPI)
            request.timeoutInterval = 10
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Findra/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            return data
        }
    }
}
