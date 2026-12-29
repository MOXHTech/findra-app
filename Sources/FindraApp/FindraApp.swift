import AppKit
import SwiftUI

let appCopyright = "Copyright © 2026 MOXHTech. All rights reserved."

@main
struct FindraApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var lifecycleDelegate
    @StateObject private var appModel = AppModel()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {
        Window("Findra", id: "search") {
            SearchView(model: appModel.search, updater: appModel.updater)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear {
                    configureRuntime()
                }
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Findra") {
                    appModel.showAboutPanel()
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    appModel.checkForUpdatesAndShowSettings { openSettings() }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Quick Search") {
                    appModel.showSearchWindow {
                        openWindow(id: "search")
                    }
                }
            }
            CommandGroup(replacing: .help) {
                Button("Findra Help (findra.top)") {
                    NSWorkspace.shared.open(FindraLinks.website)
                }
                Button("Release Notes") {
                    appModel.updater.openReleaseNotes()
                }
                Button("Report an Issue") {
                    NSWorkspace.shared.open(FindraLinks.issues)
                }
                Divider()
                Button("Support Findra") {
                    NSWorkspace.shared.open(FindraLinks.sponsor)
                }
            }
        }

        Settings {
            PreferencesView(model: appModel.preferences, updater: appModel.updater)
        }
    }

    private func configureRuntime() {
        lifecycleDelegate.configure(
            daemon: appModel.daemon,
            hotKey: appModel.hotKey,
            preferences: appModel.preferences,
            statusItem: appModel.statusItem
        )
        appModel.configureServices(
            openSearchWindow: { openWindow(id: "search") },
            openSettingsWindow: { openSettings() }
        )
    }
}

@MainActor
final class AppModel: ObservableObject {
    let daemon: DaemonClient
    let search: SearchViewModel
    let preferences: PreferencesViewModel
    let updater: UpdateChecker
    let hotKey = HotKeyCenter()
    let statusItem = StatusItemController()

    private var didConfigureServices = false
    private var didHandleLoginLaunch = false

    init(daemon: DaemonClient = SocketDaemonClient()) {
        self.daemon = daemon
        self.preferences = PreferencesViewModel()
        self.updater = UpdateChecker()
        self.search = SearchViewModel(daemon: daemon, preferences: preferences)
    }

    func configureServices(
        openSearchWindow: @escaping () -> Void,
        openSettingsWindow: @escaping () -> Void
    ) {
        guard !didConfigureServices else { return }
        didConfigureServices = true

        preferences.onHotKeyShortcutChanged = { [weak self] shortcut in
            self?.hotKey.update(shortcut: shortcut)
            self?.statusItem.updateShortcutDisplay(shortcut.displayString)
        }
        preferences.onMenuBarVisibilityChanged = { [weak self] in
            self?.syncMenuBarVisibility()
        }

        statusItem.configure(
            shortcutDisplay: preferences.hotKeyShortcut.displayString,
            actions: StatusItemController.Actions(
                onQuickSearch: { [weak self] in
                    self?.showSearchWindow(openWindow: openSearchWindow)
                },
                onSettings: { [weak self] in
                    self?.showSettingsWindow(openSettings: openSettingsWindow)
                },
                onCheckUpdates: { [weak self] in
                    self?.checkForUpdatesAndShowSettings(openSettings: openSettingsWindow)
                },
                onAbout: { [weak self] in
                    self?.showAboutPanel()
                },
                onHelp: {
                    NSWorkspace.shared.open(FindraLinks.website)
                },
                onQuit: {
                    NSApplication.shared.terminate(nil)
                }
            )
        )
        statusItem.setVisible(true)

        hotKey.start(shortcut: preferences.hotKeyShortcut) { [weak self] in
            self?.showSearchWindow(openWindow: openSearchWindow)
        }

        Task {
            await updater.checkAutomaticallyIfNeeded(
                enabled: preferences.automaticallyCheckForUpdates
            )
        }

        if ProcessInfo.processInfo.arguments.contains(LaunchAgentLoginItem.loginArgument), !didHandleLoginLaunch {
            didHandleLoginLaunch = true
            DispatchQueue.main.async {
                for window in NSApplication.shared.windows where window.title == "Findra" {
                    window.orderOut(nil)
                }
                NSApplication.shared.setActivationPolicy(.accessory)
            }
        }
    }

    func showSearchWindow(openWindow: () -> Void) {
        statusItem.setVisible(true)
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window = NSApplication.shared.windows.first(where: { $0.title == "Findra" }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow()
        }
    }

    func showSettingsWindow(openSettings: () -> Void) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        openSettings()
    }

    func checkForUpdatesAndShowSettings(openSettings: () -> Void) {
        showSettingsWindow(openSettings: openSettings)
        Task {
            await updater.checkForUpdates()
        }
    }

    func showAboutPanel() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: "Findra",
            .applicationVersion: appVersion,
            .version: appVersion
        ]
        // Info.plist provides NSHumanReadableCopyright in bundled builds; only supply a fallback in unbundled dev runs.
        if Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") == nil {
            options[.init(rawValue: "Copyright")] = appCopyright
        }
        NSApplication.shared.orderFrontStandardAboutPanel(options: options)
    }

    private func syncMenuBarVisibility() {
        let hasVisibleWindow = AppLifecycleDelegate.hasVisibleAppWindow()
        if hasVisibleWindow {
            statusItem.setVisible(true)
        } else {
            statusItem.setVisible(preferences.keepMenuBarIconWhenClosed)
        }
    }
}

@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    private var daemon: DaemonClient?
    private var hotKey: HotKeyCenter?
    private var preferences: PreferencesViewModel?
    private var statusItem: StatusItemController?
    private var isTerminating = false
    private var didReplyToTermination = false

    func configure(
        daemon: DaemonClient,
        hotKey: HotKeyCenter,
        preferences: PreferencesViewModel,
        statusItem: StatusItemController
    ) {
        self.daemon = daemon
        self.hotKey = hotKey
        self.preferences = preferences
        self.statusItem = statusItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose),
            name: NSWindow.willCloseNotification,
            object: nil
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        preferences?.shouldTerminateAfterLastWindowClosed ?? false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        hotKey?.stop()
        guard !isTerminating else {
            return .terminateNow
        }
        guard let daemon else {
            return .terminateNow
        }

        isTerminating = true
        // An independent deadline must not wait for blocking socket I/O to cancel.
        let deadline = Task {
            try await Task.sleep(for: .milliseconds(1500))
            replyToTermination(sender)
        }
        Task {
            if await DaemonSupervisor.shared.hasSpawnedRunningDaemon() {
                try? await daemon.stopDaemon()
            }
            deadline.cancel()
            replyToTermination(sender)
        }
        return .terminateLater
    }

    private func replyToTermination(_ sender: NSApplication) {
        guard !didReplyToTermination else { return }
        didReplyToTermination = true
        sender.reply(toApplicationShouldTerminate: true)
    }

    static func hasVisibleAppWindow(excluding closingWindow: NSWindow? = nil) -> Bool {
        NSApplication.shared.windows.contains { window in
            guard window !== closingWindow else { return false }
            guard window.isVisible, window.level == .normal else { return false }
            return !window.className.contains("StatusBar")
        }
    }

    @objc private func windowWillClose(_ notification: Notification) {
        let closingWindow = notification.object as? NSWindow
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard !Self.hasVisibleAppWindow(excluding: closingWindow) else { return }
            guard let preferences = self.preferences else {
                NSApplication.shared.setActivationPolicy(.accessory)
                return
            }
            if preferences.shouldTerminateAfterLastWindowClosed {
                NSApplication.shared.terminate(nil)
                return
            }
            NSApplication.shared.setActivationPolicy(preferences.keepDockIconWhenClosed ? .regular : .accessory)
            self.statusItem?.setVisible(preferences.keepMenuBarIconWhenClosed)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
