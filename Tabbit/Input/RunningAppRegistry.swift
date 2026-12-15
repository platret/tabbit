import AppKit

/// Per-process facts Tabbit needs on every keystroke, cached by pid:
/// bundle ID, name, `AppFamily`, and whether its web accessibility has been switched on.
@MainActor
final class RunningAppRegistry {
    struct AppInfo {
        var bundleID: String
        var name: String
        var family: AppFamily
    }

    static let shared = RunningAppRegistry()

    private var apps: [pid_t: AppInfo] = [:]
    private var accessibilityEnabled: Set<pid_t> = []
    private var terminationObserver: NSObjectProtocol?

    init() {
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.forget(pid) }
        }
    }

    func info(for pid: pid_t) -> AppInfo? {
        if let cached = apps[pid] { return cached }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        let bundleID = app.bundleIdentifier ?? ""
        let info = AppInfo(
            bundleID: bundleID,
            name: app.localizedName ?? bundleID,
            family: AppCatalog.family(bundleID: bundleID, bundleURL: app.bundleURL))
        apps[pid] = info
        return info
    }

    func family(for pid: pid_t) -> AppFamily { info(for: pid)?.family ?? .native }

    /// Chromium and Electron only build their accessibility tree for assistive apps, so ask once per process.
    ///
    /// Electron understands `AXManualAccessibility`, which has no side effects. Recent Chromium browsers
    /// accept it too; older ones, and apps that host Chromium in another process (the new Microsoft Teams, on
    /// Edge WebView2), only react to `AXEnhancedUserInterface`, the flag VoiceOver sets. Teams answers "not
    /// implemented" to it yet builds the tree, so the result of that call is not checked. The flag makes some
    /// apps animate window moves and resizes (window managers see it), so it is only the fallback, and never
    /// set on native apps, which expose their text without it.
    func enableWebAccessibilityIfNeeded(pid: pid_t) {
        guard !accessibilityEnabled.contains(pid) else { return }
        accessibilityEnabled.insert(pid)
        let app = AXElement.application(pid)
        switch family(for: pid) {
        case .native:
            break
        case .electron, .chromiumBrowser:
            if app.set(AXExtraAttribute.manualAccessibility, to: kCFBooleanTrue) != .success {
                app.set(AXExtraAttribute.enhancedUserInterface, to: kCFBooleanTrue)
            }
        }
    }

    private func forget(_ pid: pid_t) {
        apps[pid] = nil
        accessibilityEnabled.remove(pid)
    }
}
