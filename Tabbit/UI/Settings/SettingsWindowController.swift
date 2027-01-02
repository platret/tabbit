import AppKit
import SwiftUI

/// Owns the settings window, the only one: the app menu (Settings…, About Tabbit), the menu bar icon, the Dock
/// icon and App Intents all open it through here.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    let navigator = SettingsNavigator()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    /// True while the settings window is open (also when minimized).
    var isOpen: Bool { window != nil }

    /// Opens (or focuses) the settings window, optionally on a specific page.
    func show(page: SettingsPage? = nil) {
        if let page { navigator.go(to: page) }
        let window = window ?? makeWindow()
        self.window = window
        DockPresence.windowWillShow(window)
        HostedWindow.present(window)
    }

    func close() {
        window?.close()
    }

    /// Closing tears the SwiftUI content down (like the onboarding window), so its live bunnies and timers stop
    /// instead of running in a hidden window for the rest of the session. `show()` builds a fresh one; the
    /// navigator keeps the page.
    private func tearDown() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window?.contentView = nil
        window = nil
        DockPresence.windowDidClose()
    }

    private func makeWindow() -> NSWindow {
        let window = HostedWindow.make(
            title: tr("\(Brand.name) Settings"),
            size: CGSize(width: 860, height: 640),
            autosaveName: "TabbitSettingsWindow",
            content: SettingsRootView(navigator: navigator)
        )
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            MainActor.assumeIsolated { SettingsWindowController.shared.tearDown() }
        }
        return window
    }
}
