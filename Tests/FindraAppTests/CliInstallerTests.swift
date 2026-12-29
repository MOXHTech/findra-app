import Foundation
import XCTest
@testable import FindraApp

@MainActor
final class CliInstallerTests: XCTestCase {
    func testInstallStatusAndUninstallRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "findra-cli-installer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let fakeBinary = tempDir.appending(path: "findra")
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: fakeBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBinary.path)

        let linkURL = tempDir.appending(path: "bin/findra")
        let installer = SystemCliInstaller(
            linkPath: linkURL.path,
            locateBinary: { fakeBinary },
            runAdmin: { _ in XCTFail("Should not invoke admin fallback in writable temp dir") }
        )

        XCTAssertEqual(installer.status(), .notInstalled(linkPath: linkURL.path))

        try installer.install()
        XCTAssertEqual(
            installer.status(),
            .installed(linkPath: linkURL.path, targetPath: fakeBinary.standardizedFileURL.path)
        )

        try installer.uninstall()
        XCTAssertEqual(installer.status(), .notInstalled(linkPath: linkURL.path))
    }

    func testDetectsConflictWhenSymlinkPointsElsewhere() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "findra-cli-conflict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let fakeBinary = tempDir.appending(path: "findra")
        let otherBinary = tempDir.appending(path: "other-findra")
        try Data().write(to: fakeBinary)
        try Data().write(to: otherBinary)

        let linkURL = tempDir.appending(path: "findra-link")
        try FileManager.default.createSymbolicLink(atPath: linkURL.path, withDestinationPath: otherBinary.path)

        let installer = SystemCliInstaller(
            linkPath: linkURL.path,
            locateBinary: { fakeBinary }
        )

        XCTAssertEqual(
            installer.status(),
            .conflict(linkPath: linkURL.path, existingTarget: otherBinary.standardizedFileURL.path)
        )
    }

    func testBinaryUnavailableWhenNotFound() {
        let installer = SystemCliInstaller(
            linkPath: "/tmp/nonexistent-findra-link",
            locateBinary: { nil }
        )
        XCTAssertEqual(installer.status(), .binaryUnavailable)
    }
}
