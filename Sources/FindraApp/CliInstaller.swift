import AppKit
import Foundation

enum CliInstallStatus: Equatable, Sendable {
    case installed(linkPath: String, targetPath: String)
    case conflict(linkPath: String, existingTarget: String?)
    case notInstalled(linkPath: String)
    case binaryUnavailable

    var isInstalled: Bool {
        if case .installed = self { return true }
        return false
    }
}

enum CliInstallerError: LocalizedError {
    case binaryNotFound
    case adminCancelled
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "Bundled 'findra' command-line binary was not found."
        case .adminCancelled:
            return "Administrator authorization was cancelled."
        case .commandFailed(let message):
            return message
        }
    }
}

@MainActor
protocol CliInstallerService {
    var linkPath: String { get }
    func status() -> CliInstallStatus
    func install() throws
    func uninstall() throws
}

@MainActor
struct SystemCliInstaller: CliInstallerService {
    typealias AdminRunner = (_ shellCommand: String) throws -> Void

    let linkPath: String
    private let locateBinary: () -> URL?
    private let runAdmin: AdminRunner

    init(
        linkPath: String = "/usr/local/bin/findra",
        locateBinary: (() -> URL?)? = nil,
        runAdmin: AdminRunner? = nil
    ) {
        self.linkPath = linkPath
        self.locateBinary = locateBinary ?? Self.defaultLocateBinary
        self.runAdmin = runAdmin ?? Self.defaultRunAdmin
    }

    func status() -> CliInstallStatus {
        guard let binaryURL = locateBinary() else {
            return .binaryUnavailable
        }
        let targetPath = binaryURL.standardizedFileURL.path
        let fm = FileManager.default
        if let destination = try? fm.destinationOfSymbolicLink(atPath: linkPath) {
            let resolved = URL(fileURLWithPath: destination, relativeTo: URL(fileURLWithPath: linkPath).deletingLastPathComponent())
                .standardizedFileURL.path
            if resolved == targetPath {
                return .installed(linkPath: linkPath, targetPath: targetPath)
            }
            return .conflict(linkPath: linkPath, existingTarget: resolved)
        }
        if fm.fileExists(atPath: linkPath) {
            return .conflict(linkPath: linkPath, existingTarget: nil)
        }
        return .notInstalled(linkPath: linkPath)
    }

    func install() throws {
        guard let binaryURL = locateBinary() else {
            throw CliInstallerError.binaryNotFound
        }
        let targetPath = binaryURL.standardizedFileURL.path
        let linkURL = URL(fileURLWithPath: linkPath)
        let parentDir = linkURL.deletingLastPathComponent()
        let fm = FileManager.default

        do {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: linkPath) || (try? fm.destinationOfSymbolicLink(atPath: linkPath)) != nil {
                try fm.removeItem(atPath: linkPath)
            }
            try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: targetPath)
        } catch where Self.isPermissionError(error) {
            let cmd = "mkdir -p \(Self.shellQuote(parentDir.path)) && ln -sf \(Self.shellQuote(targetPath)) \(Self.shellQuote(linkPath))"
            try runAdmin(cmd)
        }
    }

    func uninstall() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: linkPath) || (try? fm.destinationOfSymbolicLink(atPath: linkPath)) != nil else {
            return
        }
        do {
            try fm.removeItem(atPath: linkPath)
        } catch where Self.isPermissionError(error) {
            let cmd = "rm -f \(Self.shellQuote(linkPath))"
            try runAdmin(cmd)
        }
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            return nsError.code == NSFileWriteNoPermissionError || nsError.code == NSFileReadNoPermissionError
        }
        if nsError.domain == NSPOSIXErrorDomain {
            return nsError.code == Int(EACCES) || nsError.code == Int(EPERM)
        }
        return false
    }

    private static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func defaultLocateBinary() -> URL? {
        let fm = FileManager.default
        let bundleCandidates = [
            Bundle.main.resourceURL?.appending(path: "vendor-bin/findra"),
            Bundle.main.resourceURL?.appending(path: "findra")
        ].compactMap { $0 }
        for candidate in bundleCandidates where fm.isExecutableFile(atPath: candidate.path) {
            return candidate
        }

        let sourceURL = URL(fileURLWithPath: #filePath)
        let repoRoot = sourceURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let siblingFindra = repoRoot
            .deletingLastPathComponent()
            .appending(path: "findra")
        let devCandidates = [
            siblingFindra.appending(path: "target/release/findra"),
            siblingFindra.appending(path: "target/debug/findra")
        ]
        for candidate in devCandidates where fm.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    private static func defaultRunAdmin(_ shellCommand: String) throws {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        guard let script = NSAppleScript(source: source) else {
            throw CliInstallerError.commandFailed("Failed to initialize authorization script.")
        }
        var errorInfo: NSDictionary?
        script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let number = errorInfo[NSAppleScript.errorNumber] as? Int
            if number == -128 {
                throw CliInstallerError.adminCancelled
            }
            let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? "Authorization failed."
            throw CliInstallerError.commandFailed(message)
        }
    }
}
