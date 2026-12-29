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

    func testCheckForUpdatesFindsMatchingArchitectureDMG() async {
        let suiteName = "UpdateCheckerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let payload = """
        {
          "tag_name": "v1.3.0",
          "html_url": "https://github.com/MOXHTech/findra-app/releases/tag/v1.3.0",
          "published_at": "2026-12-29T00:00:00Z",
          "assets": [
            {
              "name": "Findra-1.3.0-macos-arm64.zip",
              "browser_download_url": "https://github.com/MOXHTech/findra-app/releases/download/v1.3.0/Findra-1.3.0-macos-arm64.zip"
            },
            {
              "name": "Findra-1.3.0-macos-arm64.dmg",
              "browser_download_url": "https://github.com/MOXHTech/findra-app/releases/download/v1.3.0/Findra-1.3.0-macos-arm64.dmg"
            }
          ]
        }
        """

        let checker = UpdateChecker(
            currentVersion: "1.2.0",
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
          "tag_name": "v1.2.0",
          "html_url": "https://github.com/MOXHTech/findra-app/releases/tag/v1.2.0",
          "assets": []
        }
        """

        let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let checker = UpdateChecker(
            currentVersion: "1.2.0",
            defaults: defaults,
            now: { fixedDate },
            fetchLatestRelease: {
                counter.calls += 1
                return Data(payload.utf8)
            }
        )

        await checker.checkAutomaticallyIfNeeded(enabled: true)
        XCTAssertEqual(checker.state, .upToDate(currentVersion: "1.2.0"))
        XCTAssertEqual(counter.calls, 1)

        await checker.checkAutomaticallyIfNeeded(enabled: true)
        XCTAssertEqual(counter.calls, 1)
    }

    func testCheckForUpdatesHandlesErrorsGracefully() async {
        let suiteName = "UpdateCheckerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let checker = UpdateChecker(
            currentVersion: "1.2.0",
            defaults: defaults,
            fetchLatestRelease: { throw URLError(.notConnectedToInternet) }
        )

        await checker.checkForUpdates()
        guard case .failed = checker.state else {
            return XCTFail("Expected failed state, got \(checker.state)")
        }
    }
}
