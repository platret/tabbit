import KeyboardShortcuts

/// The user-recorded global shortcuts that turn suggestions on and off.
@MainActor
final class HotkeyController {
    private let preferences: Preferences
    private let focus: FocusReading

    /// Called after a shortcut changed whether suggestions run, e.g. to hide the one on screen.
    var onToggle: (() -> Void)?

    init(preferences: Preferences, focus: FocusReading) {
        self.preferences = preferences
        self.focus = focus
    }

    func start() {
        stop()
        KeyboardShortcuts.onKeyUp(for: .toggleGlobally) { [weak self] in self?.toggleGlobally() }
        KeyboardShortcuts.onKeyUp(for: .toggleCurrentApp) { [weak self] in self?.toggleCurrentApp() }
    }

    func stop() {
        KeyboardShortcuts.removeHandler(for: .toggleGlobally)
        KeyboardShortcuts.removeHandler(for: .toggleCurrentApp)
    }

    /// Turns suggestions off everywhere, or back on (which also ends a pause).
    func toggleGlobally() {
        if preferences.isActive {
            preferences.suggestionsEnabled = false
        } else {
            preferences.suggestionsEnabled = true
            preferences.pausedUntil = nil
        }
        onToggle?()
    }

    /// Adds the frontmost app to the blocklist, or takes it off.
    func toggleCurrentApp() {
        guard let app = focus.frontmostApp(), app.bundleID != Brand.bundleID else { return }
        if preferences.isBlocked(bundleID: app.bundleID) {
            preferences.blockedApps.removeAll { $0.bundleID == app.bundleID }
        } else {
            preferences.blockedApps.append(BlockedApp(bundleID: app.bundleID, name: app.name))
        }
        onToggle?()
    }
}
