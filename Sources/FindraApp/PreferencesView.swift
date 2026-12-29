import AppKit
import SwiftUI

@MainActor
final class PreferencesViewModel: ObservableObject {
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue, !isUpdatingLoginItem else { return }
            isUpdatingLoginItem = true
            defer { isUpdatingLoginItem = false }
            do {
                try loginItem.setEnabled(launchAtLogin)
                loginItemError = nil
                launchAtLogin = loginItem.isEnabled
            } catch {
                launchAtLogin = oldValue
                loginItemError = "Could not update login item: \(error.localizedDescription)"
            }
        }
    }
    @Published var hotKeyShortcut: HotKeyShortcut {
        didSet {
            guard hotKeyShortcut != oldValue else { return }
            if let encoded = try? JSONEncoder().encode(hotKeyShortcut) {
                defaults.set(encoded, forKey: Self.hotKeyShortcutKey)
            }
            onHotKeyShortcutChanged?(hotKeyShortcut)
        }
    }
    @Published var keepDockIconWhenClosed: Bool {
        didSet { defaults.set(keepDockIconWhenClosed, forKey: "keepDockIconWhenClosed") }
    }
    @Published var keepMenuBarIconWhenClosed: Bool {
        didSet {
            defaults.set(keepMenuBarIconWhenClosed, forKey: "keepMenuBarIconWhenClosed")
            onMenuBarVisibilityChanged?()
        }
    }
    @Published var skipPermissionOnboarding: Bool {
        didSet { defaults.set(skipPermissionOnboarding, forKey: "skipPermissionOnboarding") }
    }
    @Published var automaticallyCheckForUpdates: Bool {
        didSet { defaults.set(automaticallyCheckForUpdates, forKey: "automaticallyCheckForUpdates") }
    }
    @Published private(set) var ignoredPermissionPaths: [String] {
        didSet { defaults.set(ignoredPermissionPaths, forKey: "ignoredPermissionPaths") }
    }
    @Published private(set) var loginItemError: String?
    @Published private(set) var cliStatus: CliInstallStatus = .binaryUnavailable
    @Published private(set) var cliError: String?

    var onHotKeyShortcutChanged: ((HotKeyShortcut) -> Void)?
    var onMenuBarVisibilityChanged: (() -> Void)?

    private var isUpdatingLoginItem = false
    private let loginItem: any LoginItemService
    private let cliInstaller: any CliInstallerService
    private let defaults: UserDefaults
    private static let hotKeyShortcutKey = "hotKeyShortcutData"

    init(
        defaults: UserDefaults = .standard,
        loginItem: any LoginItemService = LaunchAgentLoginItem(),
        cliInstaller: any CliInstallerService = SystemCliInstaller()
    ) {
        self.defaults = defaults
        self.loginItem = loginItem
        self.cliInstaller = cliInstaller
        self.launchAtLogin = loginItem.isEnabled
        if let data = defaults.data(forKey: Self.hotKeyShortcutKey),
           let decoded = try? JSONDecoder().decode(HotKeyShortcut.self, from: data) {
            self.hotKeyShortcut = decoded
        } else {
            self.hotKeyShortcut = .defaultShortcut
        }
        self.keepDockIconWhenClosed = defaults.object(forKey: "keepDockIconWhenClosed") as? Bool ?? false
        self.keepMenuBarIconWhenClosed = defaults.object(forKey: "keepMenuBarIconWhenClosed") as? Bool ?? true
        self.skipPermissionOnboarding = defaults.object(forKey: "skipPermissionOnboarding") as? Bool ?? false
        self.automaticallyCheckForUpdates = defaults.object(forKey: "automaticallyCheckForUpdates") as? Bool ?? true
        self.ignoredPermissionPaths = defaults.stringArray(forKey: "ignoredPermissionPaths") ?? []
        self.cliStatus = cliInstaller.status()
    }

    var cliLinkPath: String {
        cliInstaller.linkPath
    }

    func refreshCliStatus() {
        cliStatus = cliInstaller.status()
    }

    func installCliCommand() {
        do {
            try cliInstaller.install()
            cliError = nil
        } catch {
            cliError = error.localizedDescription
        }
        cliStatus = cliInstaller.status()
    }

    func uninstallCliCommand() {
        do {
            try cliInstaller.uninstall()
            cliError = nil
        } catch {
            cliError = error.localizedDescription
        }
        cliStatus = cliInstaller.status()
    }

    var shouldTerminateAfterLastWindowClosed: Bool {
        !keepDockIconWhenClosed && !keepMenuBarIconWhenClosed
    }

    func isPermissionWarningIgnored(_ path: String) -> Bool {
        ignoredPermissionPaths.contains(path)
    }

    func ignorePermissionWarning(path: String) {
        guard !ignoredPermissionPaths.contains(path) else { return }
        ignoredPermissionPaths.append(path)
    }

    func removeIgnoredPermissionPath(_ path: String) {
        ignoredPermissionPaths.removeAll { $0 == path }
    }
}

struct PreferencesView: View {
    @ObservedObject var model: PreferencesViewModel
    @ObservedObject var updater: UpdateChecker
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Section("Updates") {
                updatesSection
            }

            Section("General") {
                Toggle("Launch Findra at login (menu bar only)", isOn: $model.launchAtLogin)
                if let error = model.loginItemError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                LabeledContent("Global shortcut") {
                    ShortcutRecorderButton(shortcut: $model.hotKeyShortcut)
                }
                Toggle("Keep Dock icon when window is closed", isOn: $model.keepDockIconWhenClosed)
                Toggle("Keep menu bar icon when window is closed", isOn: $model.keepMenuBarIconWhenClosed)
                if model.shouldTerminateAfterLastWindowClosed {
                    Text("Closing the main window will quit Findra.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Hide permission warning", isOn: $model.skipPermissionOnboarding)
            }

            Section("Command Line Tool") {
                cliToolSection
            }

            Section("Permission warning whitelist") {
                if model.ignoredPermissionPaths.isEmpty {
                    Text("No paths are hidden from permission warnings.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.ignoredPermissionPaths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                model.removeIgnoredPermissionPath(path)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .padding()
        .frame(width: 520)
        .background(FindraPalette.windowBackground(colorScheme))
        .onAppear { model.refreshCliStatus() }
    }

    private var cliToolSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("findra CLI")
                        .font(.headline)
                    cliStatusLabel
                }
                Spacer()
                switch model.cliStatus {
                case .installed:
                    Button("Uninstall") {
                        model.uninstallCliCommand()
                    }
                case .conflict:
                    Button("Replace Link") {
                        model.installCliCommand()
                    }
                case .notInstalled:
                    Button("Install 'findra' Command") {
                        model.installCliCommand()
                    }
                    .buttonStyle(.borderedProminent)
                case .binaryUnavailable:
                    Button("Unavailable") {}
                        .disabled(true)
                }
            }
            if let error = model.cliError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var cliStatusLabel: some View {
        switch model.cliStatus {
        case .installed(let linkPath, _):
            Label("Installed at \(linkPath)", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .conflict(let linkPath, let existingTarget):
            Label(
                existingTarget.map { "\(linkPath) points to \($0)" } ?? "\(linkPath) already exists",
                systemImage: "exclamationmark.triangle"
            )
            .font(.caption)
            .foregroundStyle(.orange)
        case .notInstalled(let linkPath):
            Text("Creates a symlink at \(linkPath) sharing the same local index.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .binaryUnavailable:
            Text("Bundled 'findra' binary is not present in this build.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var updatesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Findra v\(appVersion)")
                        .font(.headline)
                        .monospacedDigit()
                    updateStatusRow
                }
                Spacer()
                Button {
                    Task { await updater.checkForUpdates() }
                } label: {
                    HStack(spacing: 6) {
                        if updater.state.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text("Check for Updates")
                    }
                }
                .disabled(updater.state.isBusy)
            }

            Toggle("Automatically check for updates", isOn: $model.automaticallyCheckForUpdates)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var updateStatusRow: some View {
        switch updater.state {
        case .idle:
            Text("Checks GitHub Releases for newer versions.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .checking:
            Text("Checking GitHub Releases...")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .upToDate(let version):
            Label("Findra v\(version) is up to date.", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .available(let update):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label("Findra v\(update.version) is available.", systemImage: "arrow.down.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                    Button("Download Update") {
                        Task { await updater.downloadUpdate() }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }
                if let notes = update.releaseNotes {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        case .downloading(let update, let progress):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Downloading v\(update.version)...")
                    if let progress {
                        Text("\(Int((progress * 100).rounded()))%")
                            .monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView()
                }
            }
        case .readyToInstall(let update, _):
            HStack(spacing: 8) {
                Label("v\(update.version) ready. Restart to apply.", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Button("Restart & Update") {
                    updater.restartAndInstall()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        case .installing(let update):
            Text("Installing v\(update.version) and restarting...")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

private struct ShortcutRecorderButton: View {
    @Binding var shortcut: HotKeyShortcut
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "Press shortcut..." : shortcut.displayString)
                    .monospacedDigit()
                    .frame(minWidth: 110)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : nil)
            .help(isRecording ? "Press a modifier + key combination, or Esc to cancel" : "Click to record a new global shortcut")

            if shortcut != .defaultShortcut && !isRecording {
                Button("Reset") {
                    shortcut = .defaultShortcut
                }
                .controlSize(.small)
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape
                stopRecording()
                return nil
            }
            if let recorded = HotKeyShortcut(event: event) {
                shortcut = recorded
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }
}

@MainActor
protocol LoginItemService {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}

/// Uses a per-user LaunchAgent plist so login startup works reliably for both
/// ad-hoc signed and Developer ID signed builds and passes `--launched-at-login`
/// to keep the initial launch menu-bar-only.
@MainActor
struct LaunchAgentLoginItem: LoginItemService {
    static let label = "com.findra.app"
    static let loginArgument = "--launched-at-login"

    private let launchAgentsDirectory: URL
    private let executableURL: () -> URL?

    init(
        launchAgentsDirectory: URL = URL(fileURLWithPath: NSHomeDirectory())
            .appending(path: "Library/LaunchAgents"),
        executableURL: @escaping () -> URL? = { Bundle.main.executableURL }
    ) {
        self.launchAgentsDirectory = launchAgentsDirectory
        self.executableURL = executableURL
    }

    private var plistURL: URL {
        launchAgentsDirectory.appending(path: "\(Self.label).plist")
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            guard let executablePath = executableURL()?.path, !executablePath.isEmpty else {
                throw CocoaError(.fileNoSuchFile)
            }
            try FileManager.default.createDirectory(
                at: launchAgentsDirectory,
                withIntermediateDirectories: true
            )
            let plist: [String: Any] = [
                "Label": Self.label,
                "ProgramArguments": [executablePath, Self.loginArgument],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .xml,
                options: 0
            )
            try data.write(to: plistURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }
}
