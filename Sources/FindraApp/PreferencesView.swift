import SwiftUI
import ServiceManagement

@MainActor
final class PreferencesViewModel: ObservableObject {
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue, !isUpdatingLoginItem else { return }
            isUpdatingLoginItem = true
            defer { isUpdatingLoginItem = false }
            do {
                try loginItem.setEnabled(launchAtLogin)
                loginItemError = loginItem.isEnabled == launchAtLogin
                    ? nil : "Allow Findra in System Settings > General > Login Items."
                launchAtLogin = loginItem.isEnabled
            } catch {
                launchAtLogin = oldValue
                loginItemError = "Could not update login item: \(error.localizedDescription)"
            }
        }
    }
    @Published var globalShortcut: String {
        didSet { defaults.set(globalShortcut, forKey: "globalShortcut") }
    }
    @Published var skipPermissionOnboarding: Bool {
        didSet { defaults.set(skipPermissionOnboarding, forKey: "skipPermissionOnboarding") }
    }
    @Published var automaticallyCheckForUpdates: Bool {
        didSet { defaults.set(automaticallyCheckForUpdates, forKey: "automaticallyCheckForUpdates") }
    }
    @Published var dismissedStarBanner: Bool {
        didSet { defaults.set(dismissedStarBanner, forKey: "dismissedStarBanner") }
    }
    @Published private(set) var ignoredPermissionPaths: [String] {
        didSet { defaults.set(ignoredPermissionPaths, forKey: "ignoredPermissionPaths") }
    }
    @Published private(set) var loginItemError: String?
    private var isUpdatingLoginItem = false
    private let loginItem: any LoginItemService
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, loginItem: any LoginItemService = SystemLoginItem()) {
        self.defaults = defaults
        self.loginItem = loginItem
        self.launchAtLogin = loginItem.isEnabled
        self.globalShortcut = defaults.string(forKey: "globalShortcut") ?? "Option Space"
        self.skipPermissionOnboarding = defaults.object(forKey: "skipPermissionOnboarding") as? Bool ?? false
        self.automaticallyCheckForUpdates = defaults.object(forKey: "automaticallyCheckForUpdates") as? Bool ?? true
        self.dismissedStarBanner = defaults.object(forKey: "dismissedStarBanner") as? Bool ?? false
        self.ignoredPermissionPaths = defaults.stringArray(forKey: "ignoredPermissionPaths") ?? []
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
            Section {
                aboutAndUpdatesCard
            }

            Section("General") {
                Toggle("Launch Findra at login", isOn: $model.launchAtLogin)
                if let error = model.loginItemError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                LabeledContent("Global shortcut", value: model.globalShortcut)
                Toggle("Hide permission warning", isOn: $model.skipPermissionOnboarding)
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

            Section("Search engine") {
                LabeledContent("Findra", value: appVersion)
                Text("Findra uses one local index shared by the app and CLI.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .padding()
        .frame(width: 540)
        .background(FindraPalette.windowBackground(colorScheme))
    }

    private var aboutAndUpdatesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let icon = NSApplication.shared.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 40, height: 40)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Findra")
                        .font(.headline)
                    Text("Version v\(appVersion)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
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

            updateStatusRow

            Divider()

            HStack {
                HStack(spacing: 6) {
                    Text("Automatically check for updates")
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(.secondary)
                        .help("Checks GitHub Releases once a day for new Findra versions.")
                }
                Spacer()
                Toggle("", isOn: $model.automaticallyCheckForUpdates)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    NSWorkspace.shared.open(FindraLinks.website)
                } label: {
                    Label("Website", systemImage: "globe")
                }
                Button {
                    updater.openReleaseNotes()
                } label: {
                    Label("Release Notes", systemImage: "arrow.up.right.square")
                }
                Button {
                    NSWorkspace.shared.open(FindraLinks.help)
                } label: {
                    Label("Help & Guide", systemImage: "graduationcap")
                }
                Spacer()
            }

            if !model.dismissedStarBanner {
                HStack(spacing: 8) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.orange)
                    Text("Enjoying Findra? Star us on GitHub.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Star on GitHub") {
                        NSWorkspace.shared.open(FindraLinks.repository)
                    }
                    .controlSize(.small)
                    Button {
                        model.dismissedStarBanner = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var updateStatusRow: some View {
        switch updater.state {
        case .idle:
            EmptyView()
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
                    Spacer()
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
                        .lineLimit(4)
                }
            }
        case .downloading(let update, let progress):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Downloading Findra v\(update.version)...")
                    Spacer()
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
                Label("Findra v\(update.version) downloaded. Restart to apply.", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Spacer()
                Button("Restart & Update") {
                    updater.restartAndInstall()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        case .installing(let update):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Installing Findra v\(update.version) and restarting...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

@MainActor
protocol LoginItemService {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}

@MainActor
struct SystemLoginItem: LoginItemService {
    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
            && NSClassFromString("XCTestCase") == nil
    }

    var isEnabled: Bool {
        isAppBundle && SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) throws {
        guard isAppBundle else {
            throw CocoaError(.featureUnsupported)
        }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
