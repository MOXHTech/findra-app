import AppKit
import CryptoKit
import Foundation

enum FindraLinks {
    static let website = URL(string: "https://findra.top")!
    static let help = URL(string: "https://findra.top")!
    static let sponsor = URL(string: "https://findra.top/#sponsor")!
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
    let releaseNotes: String?
    let downloadURL: URL
    let archiveURL: URL?
    let checksumURL: URL?
    let publishedAt: String?
}

enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(ReleaseUpdate)
    case downloading(ReleaseUpdate, progress: Double?)
    case readyToInstall(ReleaseUpdate, stagedAppURL: URL)
    case installing(ReleaseUpdate)
    case failed(String)

    var availableUpdate: ReleaseUpdate? {
        switch self {
        case .available(let update),
             .downloading(let update, _),
             .readyToInstall(let update, _),
             .installing(let update):
            return update
        default:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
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
    let body: String?
    let publishedAt: String?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case body
        case publishedAt = "published_at"
        case assets
    }
}

enum UpdateError: LocalizedError {
    case checksumMismatch
    case invalidArchive
    case unsupportedInstallLocation
    case extractionFailed(String)

    var errorDescription: String? {
        switch self {
        case .checksumMismatch:
            return "Downloaded update failed SHA-256 checksum verification."
        case .invalidArchive:
            return "Downloaded update does not contain a valid Findra.app bundle."
        case .unsupportedInstallLocation:
            return "Automatic replacement is only available when running from an installed Findra.app bundle."
        case .extractionFailed(let detail):
            return "Failed to extract update archive: \(detail)"
        }
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    typealias DataFetcher = @Sendable (URL) async throws -> Data
    typealias ArchiveDownloader = @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> URL
    typealias ArchiveExtractor = @Sendable (URL, URL) async throws -> URL
    typealias InstallLauncher = @Sendable (_ stagedApp: URL, _ targetApp: URL, _ currentPID: Int32) throws -> Void

    @Published private(set) var state: UpdateState = .idle

    private let currentVersion: String
    private let architecture: String
    private let defaults: UserDefaults
    private let now: () -> Date
    private let fetchData: DataFetcher
    private let downloadArchive: ArchiveDownloader
    private let extractApp: ArchiveExtractor
    private let launchInstaller: InstallLauncher
    private let targetBundleURL: () -> URL
    private let terminateApp: () -> Void
    private let autoCheckInterval: TimeInterval = 24 * 60 * 60
    private static let lastCheckKey = "lastUpdateCheckAt"

    init(
        currentVersion: String = appVersion,
        architecture: String? = nil,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        fetchLatestRelease: (@Sendable () async throws -> Data)? = nil,
        fetchData: DataFetcher? = nil,
        downloadArchive: ArchiveDownloader? = nil,
        extractApp: ArchiveExtractor? = nil,
        launchInstaller: InstallLauncher? = nil,
        targetBundleURL: @escaping () -> URL = { Bundle.main.bundleURL },
        terminateApp: @escaping () -> Void = { NSApplication.shared.terminate(nil) }
    ) {
        self.currentVersion = currentVersion
        self.architecture = architecture ?? Self.currentArchitecture
        self.defaults = defaults
        self.now = now
        if let fetchData {
            self.fetchData = fetchData
        } else if let fetchLatestRelease {
            self.fetchData = { _ in try await fetchLatestRelease() }
        } else {
            self.fetchData = Self.defaultDataFetcher(currentVersion: currentVersion)
        }
        self.downloadArchive = downloadArchive ?? Self.defaultArchiveDownloader(currentVersion: currentVersion)
        self.extractApp = extractApp ?? Self.defaultArchiveExtractor
        self.launchInstaller = launchInstaller ?? Self.defaultInstallLauncher
        self.targetBundleURL = targetBundleURL
        self.terminateApp = terminateApp
    }

    func checkForUpdates() async {
        guard !state.isBusy else { return }
        state = .checking
        do {
            let data = try await fetchData(FindraLinks.latestReleaseAPI)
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

    func downloadUpdate(promptToRestart: Bool = true) async {
        guard case .available(let update) = state else { return }
        guard let archiveURL = update.archiveURL else {
            NSWorkspace.shared.open(update.downloadURL)
            return
        }

        state = .downloading(update, progress: 0)
        do {
            let downloadedFile = try await downloadArchive(archiveURL) { [weak self] progress in
                Task { @MainActor in
                    guard let self, case .downloading(let current, _) = self.state, current == update else { return }
                    self.state = .downloading(update, progress: progress)
                }
            }

            if let checksumURL = update.checksumURL {
                let checksumData = try await fetchData(checksumURL)
                if let expected = Self.parseSHA256(from: checksumData) {
                    let actual = try Self.sha256Hex(of: downloadedFile)
                    guard actual.lowercased() == expected.lowercased() else {
                        try? FileManager.default.removeItem(at: downloadedFile)
                        throw UpdateError.checksumMismatch
                    }
                }
            }

            let stagingDir = FileManager.default.temporaryDirectory
                .appending(path: "findra-update-\(update.version)-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            let stagedApp = try await extractApp(downloadedFile, stagingDir)
            try? FileManager.default.removeItem(at: downloadedFile)

            state = .readyToInstall(update, stagedAppURL: stagedApp)
            if promptToRestart {
                presentRestartPrompt(for: update)
            }
        } catch {
            state = .failed("Update download failed: \(error.localizedDescription)")
        }
    }

    func restartAndInstall() {
        guard case .readyToInstall(let update, let stagedAppURL) = state else { return }
        let targetApp = targetBundleURL()
        guard targetApp.pathExtension == "app" else {
            NSWorkspace.shared.activateFileViewerSelecting([stagedAppURL])
            state = .failed(UpdateError.unsupportedInstallLocation.localizedDescription)
            return
        }

        state = .installing(update)
        do {
            try launchInstaller(stagedAppURL, targetApp, ProcessInfo.processInfo.processIdentifier)
            terminateApp()
        } catch {
            state = .failed("Failed to install update: \(error.localizedDescription)")
        }
    }

    func openDownload() {
        guard let update = state.availableUpdate else { return }
        NSWorkspace.shared.open(update.downloadURL)
    }

    func openReleaseNotes() {
        let url = state.availableUpdate?.releaseNotesURL ?? FindraLinks.releases
        NSWorkspace.shared.open(url)
    }

    private func presentRestartPrompt(for update: ReleaseUpdate) {
        guard NSClassFromString("XCTestCase") == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Findra v\(update.version) is ready to install"
        alert.informativeText = "The update has been downloaded and verified. Restart Findra now to replace the current app and launch v\(update.version)."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Restart & Update")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            restartAndInstall()
        }
    }

    static func parseSHA256(from data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let token = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map(String.init)
        guard let token, token.count == 64, token.allSatisfy(\.isHexDigit) else { return nil }
        return token.lowercased()
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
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
        let archToken = architecture.lowercased()
        let matchingArch = release.assets.filter { $0.name.lowercased().contains(archToken) }
        let zipAsset = matchingArch.first(where: { $0.name.lowercased().hasSuffix(".zip") })
            ?? release.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") })
        let dmgAsset = matchingArch.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
            ?? release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
        let checksumAsset = zipAsset.flatMap { zip in
            release.assets.first(where: { $0.name.lowercased() == "\(zip.name.lowercased()).sha256" })
        }

        let trimmedNotes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ReleaseUpdate(
            version: normalizedVersion,
            releaseNotesURL: release.htmlURL,
            releaseNotes: trimmedNotes?.isEmpty == true ? nil : trimmedNotes,
            downloadURL: dmgAsset?.browserDownloadURL ?? zipAsset?.browserDownloadURL ?? release.htmlURL,
            archiveURL: zipAsset?.browserDownloadURL,
            checksumURL: checksumAsset?.browserDownloadURL,
            publishedAt: release.publishedAt
        )
    }

    private static var currentArchitecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    private static func defaultDataFetcher(currentVersion: String) -> DataFetcher {
        { url in
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Findra/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            return data
        }
    }

    private static func defaultArchiveDownloader(currentVersion: String) -> ArchiveDownloader {
        { url, onProgress in
            var request = URLRequest(url: url)
            request.timeoutInterval = 120
            request.setValue("Findra/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            let expectedLength = response.expectedContentLength
            let destination = FileManager.default.temporaryDirectory
                .appending(path: "findra-download-\(UUID().uuidString).zip")
            FileManager.default.createFile(atPath: destination.path, contents: nil)
            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }

            var buffer = Data()
            buffer.reserveCapacity(64 * 1024)
            var downloaded: Int64 = 0
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: buffer)
                    downloaded += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    if expectedLength > 0 {
                        onProgress(min(1.0, Double(downloaded) / Double(expectedLength)))
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                downloaded += Int64(buffer.count)
                if expectedLength > 0 {
                    onProgress(min(1.0, Double(downloaded) / Double(expectedLength)))
                }
            }
            return destination
        }
    }

    private nonisolated static func defaultArchiveExtractor(archiveURL: URL, stagingDir: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-xk", archiveURL.path, stagingDir.path]
            let stderr = Pipe()
            process.standardError = stderr
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let message = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "ditto failed"
                throw UpdateError.extractionFailed(message.trimmingCharacters(in: .whitespacesAndNewlines))
            }

            let direct = stagingDir.appending(path: "Findra.app")
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
            let children = try FileManager.default.contentsOfDirectory(
                at: stagingDir,
                includingPropertiesForKeys: nil
            )
            if let found = children.first(where: { $0.pathExtension == "app" }) {
                return found
            }
            throw UpdateError.invalidArchive
        }.value
    }

    private nonisolated static func defaultInstallLauncher(stagedApp: URL, targetApp: URL, currentPID: Int32) throws {
        let stagingParent = stagedApp.deletingLastPathComponent()
        let scriptURL = FileManager.default.temporaryDirectory
            .appending(path: "findra-relaunch-\(UUID().uuidString).sh")
        let script = """
        #!/bin/sh
        set -eu
        OLD_PID="$1"
        STAGED_APP="$2"
        TARGET_APP="$3"
        STAGING_DIR="$4"
        BACKUP_APP="${TARGET_APP}.backup.$$"

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
            sleep 0.1
            i=$((i + 1))
        done

        /usr/bin/xattr -dr com.apple.quarantine "$STAGED_APP" 2>/dev/null || true

        if [ -d "$TARGET_APP" ]; then
            mv "$TARGET_APP" "$BACKUP_APP"
        fi
        if mv "$STAGED_APP" "$TARGET_APP"; then
            rm -rf "$BACKUP_APP" "$STAGING_DIR"
        else
            if [ -d "$BACKUP_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP" || true
            fi
            exit 1
        fi

        /usr/bin/open -n "$TARGET_APP"
        rm -f "$0"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [scriptURL.path, String(currentPID), stagedApp.path, targetApp.path, stagingParent.path]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
    }
}
