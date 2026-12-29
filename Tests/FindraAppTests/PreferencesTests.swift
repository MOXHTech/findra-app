import XCTest
@testable import FindraApp

@MainActor
final class PreferencesTests: XCTestCase {
    func testLoginItemReadsSystemStateAndAppliesToggle() {
        let loginItem = TestLoginItem()
        loginItem.isEnabled = true
        let model = PreferencesViewModel(loginItem: loginItem)
        XCTAssertTrue(model.launchAtLogin)

        model.launchAtLogin = false

        XCTAssertFalse(loginItem.isEnabled)
        XCTAssertEqual(loginItem.changes, [false])
        XCTAssertNil(model.loginItemError)
    }

    func testLoginItemFailureRestoresStateAndShowsError() {
        let loginItem = TestLoginItem()
        loginItem.fails = true
        let model = PreferencesViewModel(loginItem: loginItem)

        model.launchAtLogin = true

        XCTAssertFalse(model.launchAtLogin)
        XCTAssertFalse(loginItem.isEnabled)
        XCTAssertEqual(loginItem.changes, [true])
        XCTAssertNotNil(model.loginItemError)
    }

    func testPermissionWarningIgnoreListPersists() {
        let suiteName = "FindraAppTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesViewModel(defaults: defaults)

        preferences.ignorePermissionWarning(path: "/Users/test/Library/Application Scripts")

        XCTAssertTrue(preferences.isPermissionWarningIgnored("/Users/test/Library/Application Scripts"))
        XCTAssertFalse(preferences.isPermissionWarningIgnored("/Users/test/Documents"))
    }
}

@MainActor
private final class TestLoginItem: LoginItemService {
    var isEnabled = false
    var fails = false
    var changes: [Bool] = []

    func setEnabled(_ enabled: Bool) throws {
        changes.append(enabled)
        if fails { throw CocoaError(.featureUnsupported) }
        isEnabled = enabled
    }
}
