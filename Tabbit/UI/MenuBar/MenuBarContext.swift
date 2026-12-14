import AppKit
import Observation

/// What the menu bar menu needs to know about the app the user was just in.
/// The menu bar icon never activates Tabbit, so the frontmost app is still the one the user is typing in.
@MainActor
@Observable
final class MenuBarContext {
    static let shared = MenuBarContext()

    struct FrontmostApp: Equatable {
        var bundleID: String
        var name: String
    }

    private(set) var frontmostApp: FrontmostApp?
    /// Host of the frontmost browser tab, when there is one.
    private(set) var frontmostHost: String?
    /// Time of the last refresh, so pause state ("Resume") is re-evaluated when the menu opens.
    private(set) var now = Date()

    /// Set by AppServices to the focus reader's answers. Defaults to NSWorkspace for the app and no host.
    @ObservationIgnored var appProvider: () -> FrontmostApp? = MenuBarContext.workspaceFrontmostApp
    @ObservationIgnored var hostProvider: () -> String? = { nil }

    @ObservationIgnored private var activationObserver: NSObjectProtocol?

    init() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        now = Date()
        let app = appProvider()
        // While Tabbit's own windows are in front there is nothing sensible to block.
        guard let app, app.bundleID != Bundle.main.bundleIdentifier else { return }
        frontmostApp = app
        frontmostHost = hostProvider()
    }

    static func workspaceFrontmostApp() -> FrontmostApp? {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier else { return nil }
        return FrontmostApp(bundleID: bundleID, name: app.localizedName ?? bundleID)
    }
}
