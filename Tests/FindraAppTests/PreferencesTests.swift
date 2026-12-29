import Carbon
import XCTest
@testable import FindraApp

@MainActor
final class PreferencesTests: XCTestCase {
    func testPermissionWarningIgnoreListPersists() {
        let suiteName = "FindraAppTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesViewModel(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))

        preferences.ignorePermissionWarning(path: "/Users/test/Library/Application Scripts")

        XCTAssertTrue(preferences.isPermissionWarningIgnored("/Users/test/Library/Application Scripts"))
        XCTAssertFalse(preferences.isPermissionWarningIgnored("/Users/test/Documents"))
    }

    func testLaunchAgentLoginItemWritesAndRemovesPlistWithLoginFlag() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "findra-launch-agents-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = LaunchAgentLoginItem(
            launchAgentsDirectory: tempDir,
            executableURL: { URL(fileURLWithPath: "/Applications/Findra.app/Contents/MacOS/Findra") }
        )

        XCTAssertFalse(service.isEnabled)
        try service.setEnabled(true)
        XCTAssertTrue(service.isEnabled)

        let plistURL = tempDir.appending(path: "\(LaunchAgentLoginItem.label).plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["Label"] as? String, LaunchAgentLoginItem.label)
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(
            plist["ProgramArguments"] as? [String],
            ["/Applications/Findra.app/Contents/MacOS/Findra", LaunchAgentLoginItem.loginArgument]
        )

        try service.setEnabled(false)
        XCTAssertFalse(service.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plistURL.path))
    }

    func testLoginItemFailureRestoresStateAndShowsError() {
        let suiteName = "FindraAppTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let loginItem = FakeLoginItem(isEnabled: false, shouldThrow: true)
        let preferences = PreferencesViewModel(defaults: defaults, loginItem: loginItem)

        preferences.launchAtLogin = true

        XCTAssertFalse(preferences.launchAtLogin)
        XCTAssertNotNil(preferences.loginItemError)
    }

    func testCloseWindowRetentionPolicyAndShortcutPersistence() {
        let suiteName = "FindraAppTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = PreferencesViewModel(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))
        XCTAssertFalse(preferences.keepDockIconWhenClosed)
        XCTAssertTrue(preferences.keepMenuBarIconWhenClosed)
        XCTAssertFalse(preferences.shouldTerminateAfterLastWindowClosed)

        preferences.keepMenuBarIconWhenClosed = false
        XCTAssertTrue(preferences.shouldTerminateAfterLastWindowClosed)

        let custom = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_F), carbonModifiers: UInt32(cmdKey | shiftKey))
        preferences.hotKeyShortcut = custom
        XCTAssertEqual(custom.displayString, "⇧ ⌘ F")

        let reloaded = PreferencesViewModel(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))
        XCTAssertEqual(reloaded.hotKeyShortcut, custom)
        XCTAssertFalse(reloaded.keepMenuBarIconWhenClosed)
    }
}

@MainActor
private final class FakeLoginItem: LoginItemService {
    var isEnabled: Bool
    let shouldThrow: Bool

    init(isEnabled: Bool, shouldThrow: Bool = false) {
        self.isEnabled = isEnabled
        self.shouldThrow = shouldThrow
    }

    func setEnabled(_ enabled: Bool) throws {
        if shouldThrow {
            throw CocoaError(.fileWriteNoPermission)
        }
        isEnabled = enabled
    }
}
