import AppKit
import SwiftUI

@main
struct FindraApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var lifecycleDelegate
    @StateObject private var appModel = AppModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Findra", id: "search") {
            SearchView(model: appModel.search, updater: appModel.updater)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear {
                    lifecycleDelegate.configure(daemon: appModel.daemon, hotKey: appModel.hotKey)
                    appModel.statusItem.configure {
                        appModel.showSearchWindow {
                            openWindow(id: "search")
                        }
                    }
                    appModel.hotKey.start {
                        appModel.showSearchWindow {
                            openWindow(id: "search")
                        }
                    }
                    Task {
                        await appModel.updater.checkAutomaticallyIfNeeded(
                            enabled: appModel.preferences.automaticallyCheckForUpdates
                        )
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Findra") {
                Button("Search") {
                    appModel.showSearchWindow {
                        openWindow(id: "search")
                    }
                }
                .keyboardShortcut(" ", modifiers: [.option])
                Divider()
                Button("Check for Updates...") {
                    Task { await appModel.updater.checkForUpdates() }
                }
            }
            CommandGroup(replacing: .help) {
                Button("Findra Website (findra.top)") {
                    NSWorkspace.shared.open(FindraLinks.website)
                }
                Button("Release Notes") {
                    appModel.updater.openReleaseNotes()
                }
                Button("Report an Issue") {
                    NSWorkspace.shared.open(FindraLinks.issues)
                }
            }
        }

        Settings {
            PreferencesView(model: appModel.preferences, updater: appModel.updater)
        }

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

    init(daemon: DaemonClient = SocketDaemonClient()) {
        self.daemon = daemon
        self.preferences = PreferencesViewModel()
        self.updater = UpdateChecker()
        self.search = SearchViewModel(daemon: daemon, preferences: preferences)
    }

    func showSearchWindow(openWindow: () -> Void) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window = NSApplication.shared.windows.first(where: { $0.title == "Findra" }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow()
        }
    }
}

@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    private var daemon: DaemonClient?
    private var hotKey: HotKeyCenter?
    private var isTerminating = false
    private var didReplyToTermination = false

    func configure(daemon: DaemonClient, hotKey: HotKeyCenter) {
        self.daemon = daemon
        self.hotKey = hotKey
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
        false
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

    @objc private func windowWillClose() {
        DispatchQueue.main.async {
            guard NSApplication.shared.windows.allSatisfy({ !$0.isVisible }) else { return }
            NSApplication.shared.setActivationPolicy(.accessory)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
