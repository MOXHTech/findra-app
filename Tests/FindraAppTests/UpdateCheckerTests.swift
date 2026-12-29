import Foundation
import XCTest
@testable import FindraApp

@MainActor
final class UpdateCheckerTests: XCTestCase {
    func testSemanticVersionComparison() {
        XCTAssertTrue(SemanticVersion("1.2.0")! < SemanticVersion("v1.2.1")!)
        XCTAssertTrue(SemanticVersion("1.2.0-beta.1")! < SemanticVersion("1.2.0")!)
        XCTAssertEqual(SemanticVersion("1.2.0"), SemanticVersion("v1.2.0"))
        XCTAssertFalse(SemanticVersion("1.2.0")! < SemanticVersion("1.1.9")!)
        XCTAssertNil(SemanticVersion("not-a-version"))
    }

    func testCheckForUpdatesResolvesZipArchiveChecksumAndNotes() async {
        let suiteName = "UpdateCheckerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let payload = """
        {
          "tag_name": "v1.3.0",
          "html_url": "https://github.com/MOXHTech/findra-app/releases/tag/v1.3.0",
          "body": "- Faster search\\n- One-click self-update",
          "published_at": "2026-12-29T00:00:00Z",
          "assets": [
            {
              "name": "Findra-1.3.0-macos-arm64.zip",
              "browser_download_url": "https://github.com/MOXHTech/findra-app/releases/download/v1.3.0/Findra-1.3.0-macos-arm64.zip"
            },
            {
              "name": "Findra-1.3.0-macos-arm64.zip.sha256",
              "browser_download_url": "https://github.com/MOXHTech/findra-app/releases/download/v1.3.0/Findra-1.3.0-macos-arm64.zip.sha256"
            },
            {
              "name": "Findra-1.3.0-macos-arm64.dmg",
              "browser_download_url": "https://github.com/MOXHTech/findra-app/releases/download/v1.3.0/Findra-1.3.0-macos-arm64.dmg"
            }
          ]
        }
        """

        let checker = UpdateChecker(
            currentVersion: "1.2.1",
            architecture: "arm64",
            defaults: defaults,
            fetchLatestRelease: { Data(payload.utf8) }
        )

        await checker.checkForUpdates()
        guard case .available(let update) = checker.state else {
            return XCTFail("Expected available update, got \(checker.state)")
        }
        XCTAssertEqual(update.version, "1.3.0")
        XCTAssertTrue(update.downloadURL.absoluteString.hasSuffix("Findra-1.3.0-macos-arm64.dmg"))
        XCTAssertTrue(update.archiveURL?.absoluteString.hasSuffix("Findra-1.3.0-macos-arm64.zip") == true)
        XCTAssertTrue(update.checksumURL?.absoluteString.hasSuffix("Findra-1.3.0-macos-arm64.zip.sha256") == true)
        XCTAssertEqual(update.releaseNotes, "- Faster search\n- One-click self-update")
    }

    func testDownloadVerifiesChecksumExtractsAndTriggersRestartInstall() async throws {
        let suiteName = "UpdateCheckerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempArchive = FileManager.default.temporaryDirectory.appending(path: "findra-test-\(UUID().uuidString).zip")
        try Data("fake-zip-bytes".utf8).write(to: tempArchive)
        let validHash = try UpdateChecker.sha256Hex(of: tempArchive)
        let fakeTargetApp = FileManager.default.temporaryDirectory.appending(path: "FindraTarget-\(UUID().uuidString).app")

        let payload = """
        {
          "tag_name": "v1.3.0",
          "html_url": "https://github.com/MOXHTech/findra-app/releases/tag/v1.3.0",
          "assets": [
            {
              "name": "Findra-1.3.0-macos-arm64.zip",
              "browser_download_url": "https://example.com/Findra-1.3.0-macos-arm64.zip"
            },
            {
              "name": "Findra-1.3.0-macos-arm64.zip.sha256",
              "browser_download_url": "https://example.com/Findra-1.3.0-macos-arm64.zip.sha256"
            }
          ]
        }
        """

        final class InstallSpy: @unchecked Sendable {
            var launchedStaged: URL?
            var launchedTarget: URL?
            var terminated = false
        }
        let spy = InstallSpy()

        let checker = UpdateChecker(
            currentVersion: "1.2.1",
            architecture: "arm64",
            defaults: defaults,
            fetchData: { url in
                if url.absoluteString.hasSuffix(".sha256") {
                    return Data("\(validHash)  Findra-1.3.0-macos-arm64.zip\n".utf8)
                }
                return Data(payload.utf8)
            },
            downloadArchive: { _, progress in
                progress(0.5)
                progress(1.0)
                return tempArchive
            },
            extractApp: { _, stagingDir in
                let staged = stagingDir.appending(path: "Findra.app")
                try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
                return staged
            },
            launchInstaller: { staged, target, _ in
                spy.launchedStaged = staged
                spy.launchedTarget = target
            },
            targetBundleURL: { fakeTargetApp },
            terminateApp: { spy.terminated = true }
        )

        await checker.checkForUpdates()
        await checker.downloadUpdate(promptToRestart: false)

        guard case .readyToInstall(let update, let stagedURL) = checker.state else {
            return XCTFail("Expected readyToInstall, got \(checker.state)")
        }
        defer { try? FileManager.default.removeItem(at: stagedURL.deletingLastPathComponent()) }
        XCTAssertEqual(update.version, "1.3.0")

        checker.restartAndInstall()
        XCTAssertEqual(spy.launchedStaged, stagedURL)
        XCTAssertEqual(spy.launchedTarget, fakeTargetApp)
        XCTAssertTrue(spy.terminated)
    }

    func testDownloadRejectsChecksumMismatch() async throws {
        let suiteName = "UpdateCheckerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempArchive = FileManager.default.temporaryDirectory.appending(path: "findra-bad-\(UUID().uuidString).zip")
        try Data("tampered".utf8).write(to: tempArchive)
        let badHash = String(repeating: "0", count: 64)

        let payload = """
        {
          "tag_name": "v1.3.0",
          "html_url": "https://github.com/MOXHTech/findra-app/releases/tag/v1.3.0",
          "assets": [
            {
              "name": "Findra-1.3.0-macos-arm64.zip",
              "browser_download_url": "https://example.com/Findra-1.3.0-macos-arm64.zip"
            },
            {
              "name": "Findra-1.3.0-macos-arm64.zip.sha256",
              "browser_download_url": "https://example.com/Findra-1.3.0-macos-arm64.zip.sha256"
            }
          ]
        }
        """

        let checker = UpdateChecker(
            currentVersion: "1.2.1",
            architecture: "arm64",
            defaults: defaults,
            fetchData: { url in
                if url.absoluteString.hasSuffix(".sha256") {
                    return Data("\(badHash)  Findra-1.3.0-macos-arm64.zip\n".utf8)
                }
                return Data(payload.utf8)
            },
            downloadArchive: { _, _ in tempArchive }
        )

        await checker.checkForUpdates()
        await checker.downloadUpdate(promptToRestart: false)

        guard case .failed(let message) = checker.state else {
            return XCTFail("Expected checksum failure, got \(checker.state)")
        }
        XCTAssertTrue(message.contains("checksum"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempArchive.path))
    }

    func testCheckForUpdatesReportsUpToDateAndThrottlesAutoCheck() async {
        let suiteName = "UpdateCheckerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class Counter: @unchecked Sendable {
            var calls = 0
        }
        let counter = Counter()
        let payload = """
        {
          "tag_name": "v1.2.1",
          "html_url": "https://github.com/MOXHTech/findra-app/releases/tag/v1.2.1",
          "assets": []
        }
        """

        let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let checker = UpdateChecker(
            currentVersion: "1.2.1",
            defaults: defaults,
            now: { fixedDate },
            fetchLatestRelease: {
                counter.calls += 1
                return Data(payload.utf8)
            }
        )

        await checker.checkAutomaticallyIfNeeded(enabled: true)
        XCTAssertEqual(checker.state, .upToDate(currentVersion: "1.2.1"))
        XCTAssertEqual(counter.calls, 1)

        await checker.checkAutomaticallyIfNeeded(enabled: true)
        XCTAssertEqual(counter.calls, 1)
    }

    func testCheckForUpdatesHandlesErrorsGracefully() async {
        let suiteName = "UpdateCheckerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let checker = UpdateChecker(
            currentVersion: "1.2.1",
            defaults: defaults,
            fetchLatestRelease: { throw URLError(.notConnectedToInternet) }
        )

        await checker.checkForUpdates()
        guard case .failed = checker.state else {
            return XCTFail("Expected failed state, got \(checker.state)")
        }
    }
}
