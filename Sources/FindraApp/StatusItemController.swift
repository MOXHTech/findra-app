import AppKit

@MainActor
final class StatusItemController: NSObject {
    struct Actions {
        let onQuickSearch: () -> Void
        let onSettings: () -> Void
        let onCheckUpdates: () -> Void
        let onAbout: () -> Void
        let onHelp: () -> Void
        let onQuit: () -> Void
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var actions: Actions?
    private var observesAppearance = false
    private weak var quickSearchItem: NSMenuItem?

    func configure(shortcutDisplay: String, actions: Actions) {
        self.actions = actions
        guard let button = statusItem.button else { return }
        updateImage()
        button.imagePosition = .imageOnly

        let menu = NSMenu()
        let quickSearch = NSMenuItem(
            title: "Quick Search (\(shortcutDisplay))",
            action: #selector(quickSearchClicked),
            keyEquivalent: ""
        )
        quickSearch.target = self
        menu.addItem(quickSearch)
        self.quickSearchItem = quickSearch

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Settings...", action: #selector(settingsClicked), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let updates = NSMenuItem(title: "Check for Updates...", action: #selector(checkUpdatesClicked), keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)

        let about = NSMenuItem(title: "About Findra", action: #selector(aboutClicked), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let help = NSMenuItem(title: "Help", action: #selector(helpClicked), keyEquivalent: "")
        help.target = self
        menu.addItem(help)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Findra", action: #selector(quitClicked), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu

        if !observesAppearance {
            observesAppearance = true
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(systemAppearanceChanged),
                name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
                object: nil
            )
        }
    }

    func updateShortcutDisplay(_ display: String) {
        quickSearchItem?.title = "Quick Search (\(display))"
    }

    func setVisible(_ visible: Bool) {
        statusItem.isVisible = visible
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func quickSearchClicked() { actions?.onQuickSearch() }
    @objc private func settingsClicked() { actions?.onSettings() }
    @objc private func checkUpdatesClicked() { actions?.onCheckUpdates() }
    @objc private func aboutClicked() { actions?.onAbout() }
    @objc private func helpClicked() { actions?.onHelp() }
    @objc private func quitClicked() { actions?.onQuit() }

    @objc private func systemAppearanceChanged() {
        updateImage()
    }

    private func updateImage() {
        guard let button = statusItem.button else { return }
        button.image = Self.makeStatusTemplateImage(side: 18)
    }

    static func makeStatusTemplateImage(side: CGFloat) -> NSImage {
        let size = NSSize(width: side, height: side)
        let scale = side / 18
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let center = NSPoint(x: rect.midX - 0.3 * scale, y: rect.midY - 0.1 * scale)
            strokeArc(center: center, radius: 5.4 * scale, start: 145, end: 382, color: .black, width: 1.75 * scale)
            strokeArc(center: center, radius: 5.4 * scale, start: -40, end: 90, color: .black, width: 1.75 * scale)
            strokeArc(center: center, radius: 3.0 * scale, start: 202, end: 496, color: .black, width: 1.35 * scale)
            strokeArc(center: center, radius: 3.0 * scale, start: 20, end: 165, color: .black, width: 1.35 * scale)
            dot(at: NSPoint(x: rect.midX - 2.4 * scale, y: rect.midY - 2.2 * scale), radius: 0.85 * scale, color: .black)
            dot(at: NSPoint(x: rect.midX + 2.0 * scale, y: rect.midY + 2.1 * scale), radius: 0.8 * scale, color: .black)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Findra"
        return image
    }

    private static func strokeArc(center: NSPoint, radius: CGFloat, start: CGFloat, end: CGFloat, color: NSColor, width: CGFloat) {
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end)
        path.lineWidth = width
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }

    private static func dot(at center: NSPoint, radius: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
    }
}
