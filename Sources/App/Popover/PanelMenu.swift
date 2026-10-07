import AppKit
import OSLog
import SwiftUI

/// SoundSplit's app menu: Open at Login (✓ when on), Pause All / Resume All, Replay Onboarding…,
/// Check for Updates…, Quit SoundSplit ⌘Q. One native NSMenu, shown from the panel's ⋯ button (dropping down,
/// trailing-aligned so it stays over the panel) and on right-click / Control-click of the
/// menu-bar item (the menu-bar utility convention: Quit is always one click away).
@MainActor
final class PanelMenu: NSObject {
    static let shared = PanelMenu()

    private weak var store: RouteStore?
    private var replayOnboarding: (() -> Void)?
    private var monitor: Any?

    func configure(store: RouteStore, replayOnboarding: @escaping () -> Void) {
        self.store = store
        self.replayOnboarding = replayOnboarding
        installStatusItemMonitor()
        // Isolated verification runs record the menu once (after the updater has started), so a
        // build can be checked without clicking.
        if SupportDirectory.isOverridden, !loggedMenu {
            loggedMenu = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                let titles = self.makeMenu().items.map { $0.isSeparatorItem ? "—" : $0.title + ($0.isEnabled ? "" : " (disabled)") }
                Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Menu")
                    .notice("App menu: \(titles.joined(separator: " | "), privacy: .public)")
            }
        }
    }
    private var loggedMenu = false

    /// A fresh menu reflecting current state.
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let login = item("Open at Login", #selector(toggleLogin))
        login.state = (store?.launchAtLogin ?? false) ? .on : .off
        menu.addItem(login)
        if store?.allPaused ?? true {
            let resume = item("Resume All", #selector(resumeAll))
            resume.isEnabled = !(store?.routes.isEmpty ?? true)
            menu.addItem(resume)
        } else {
            menu.addItem(item("Pause All", #selector(pauseAll)))
        }
        let restore = item("Restore All Defaults…", #selector(restoreAll))
        restore.isEnabled = !(store?.routes.isEmpty ?? true)
        menu.addItem(restore)
        menu.addItem(item("Replay Onboarding…", #selector(replay)))
        menu.addItem(.separator())
        let updates = item("Check for Updates…", #selector(checkForUpdates))
        updates.isEnabled = SoftwareUpdater.shared.canCheckForUpdates   // off while a check runs
        menu.addItem(updates)
        menu.addItem(item("Quit SoundSplit", #selector(quit), key: "q"))
        return menu
    }

    /// Drops the menu down from `view`, its trailing edge on the view's trailing edge.
    func popUp(below view: NSView) {
        let menu = makeMenu()
        let width = menu.size.width
        menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.maxX - width, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleLogin() { if let store { store.setLaunchAtLogin(!store.launchAtLogin) } }
    @objc private func pauseAll() { store?.pauseAll() }
    @objc private func resumeAll() { store?.resumeAll() }
    @objc private func replay() { replayOnboarding?() }
    @objc private func checkForUpdates() { SoftwareUpdater.shared.checkForUpdates() }
    @objc private func restoreAll() {
        guard let store else { return }
        let alert = NSAlert()
        alert.messageText = "Restore all apps to default?"
        alert.informativeText = "Every app goes back to Same as Mac at 100% volume."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.appAudio.resetAll()
    }
    @objc private func quit() {
        store?.shutdown()
        NSApplication.shared.terminate(nil)
    }

    // MARK: Menu-bar item right-click

    private func installStatusItemMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, let window = event.window, String(describing: type(of: window)).contains("StatusBarWindow"),
                  event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                  let button = window.contentView else { return event }
            let menu = self.makeMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 4 : -4), in: button)
            return nil
        }
    }
}

/// The panel's quiet ⋯ button: low contrast at rest, brighter on hover, hit-target sized.
struct PanelMenuButton: NSViewRepresentable {
    func makeNSView(context: Context) -> MenuButtonView { MenuButtonView() }
    func updateNSView(_ view: MenuButtonView, context: Context) {}

    final class MenuButtonView: NSView {
        private let image = NSImageView()
        private var tracking: NSTrackingArea?
        private var hovering = false { didSet { updateLook() } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            image.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "More")?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
            image.contentTintColor = .tertiaryLabelColor
            image.translatesAutoresizingMaskIntoConstraints = false
            addSubview(image)
            NSLayoutConstraint.activate([image.centerXAnchor.constraint(equalTo: centerXAnchor),
                                         image.centerYAnchor.constraint(equalTo: centerYAnchor)])
            wantsLayer = true
            layer?.cornerRadius = 6
            setAccessibilityElement(true)
            setAccessibilityRole(.menuButton)
            setAccessibilityLabel("More")
        }

        required init?(coder: NSCoder) { fatalError() }

        override var intrinsicContentSize: NSSize { NSSize(width: HitTarget.minimum.width, height: HitTarget.minimum.height + 2) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) { hovering = true }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override func mouseDown(with event: NSEvent) {
            hovering = true
            PanelMenu.shared.popUp(below: self)
            hovering = false
        }
        override func accessibilityPerformPress() -> Bool {
            PanelMenu.shared.popUp(below: self)
            return true
        }

        private func updateLook() {
            image.contentTintColor = hovering ? .secondaryLabelColor : .tertiaryLabelColor
            layer?.backgroundColor = hovering ? NSColor.labelColor.withAlphaComponent(0.06).cgColor : nil
        }
    }
}
