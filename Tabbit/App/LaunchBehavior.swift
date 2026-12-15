import AppKit
import Observation

/// Which window Tabbit opens when it starts.
enum LaunchWindowDecision: Equatable {
    /// The welcome tour: setup is not finished (or a new tour came out).
    case onboarding
    /// The Settings window on its General page: an ordinary launch from the Dock, Finder or Spotlight. Opened only
    /// once Tabbit comes to the front (see `opensSettingsOnActivation`): a launch in the background, such as a
    /// Shortcuts action, stays quiet.
    case settings
    /// Nothing: Tabbit started quietly at login and keeps working from the menu bar.
    case none

    /// Unfinished onboarding always wins, even at login: without it suggestions may not work at all, and a new
    /// tour is shown only once. Otherwise a login-item launch stays quiet and any other launch opens Settings.
    static func decide(onboardingNeeded: Bool, launchedAsLoginItem: Bool) -> LaunchWindowDecision {
        if onboardingNeeded { return .onboarding }
        return launchedAsLoginItem ? .none : .settings
    }

    /// How long after launch Tabbit coming to the front still counts as the user opening it.
    static let foregroundLaunchGrace: TimeInterval = 3

    /// For a `.settings` launch: open Settings when Tabbit comes to the front soon after launching (the user opened
    /// it from the Dock, Finder or Spotlight, or a restart brought it back), unless a window is already up, e.g.
    /// one a Shortcuts action opened itself. A launch that never comes to the front (a Shortcuts action run in
    /// the background) opens nothing.
    static func opensSettingsOnActivation(hasOpenWindow: Bool, secondsSinceLaunch: TimeInterval) -> Bool {
        !hasOpenWindow && secondsSinceLaunch <= foregroundLaunchGrace
    }

    /// What clicking the Dock icon (or opening Tabbit again from Finder) does when none of its windows is open.
    static func decideReopen(onboardingNeeded: Bool) -> LaunchWindowDecision {
        onboardingNeeded ? .onboarding : .settings
    }
}

/// How the app was launched, read from the launch Apple event.
enum LaunchContext {
    /// True when macOS opened Tabbit as a login item ("Open Tabbit at login", backed by SMAppService).
    /// Only meaningful during `applicationWillFinishLaunching` / `applicationDidFinishLaunching`, while the
    /// open-application event is still the current Apple event.
    @MainActor
    static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return isLoginItemLaunch(eventID: event.eventID,
                                 propData: event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue)
    }

    /// The pure part of `launchedAsLoginItem()`: an open-application event marked "launched as login item".
    static func isLoginItemLaunch(eventID: AEEventID, propData: OSType?) -> Bool {
        eventID == AEEventID(kAEOpenApplication) && propData == OSType(keyAELaunchedAsLogInItem)
    }
}

/// Shows or hides the Dock icon (and with it the app menu). Tabbit is a regular Dock app when
/// `Preferences.showInDock` is on, and also while one of its windows (Settings, the welcome tour or an update
/// window) is open, so an open window can always be found in the Dock and Cmd-Tab and has its menu bar. With the
/// setting off it goes back to the menu bar only when the last window closes.
@MainActor
enum DockPresence {
    /// The whole decision: a Dock app when the user wants one, or while a Tabbit window is open.
    static func policy(showInDock: Bool, hasOpenWindow: Bool = false) -> NSApplication.ActivationPolicy {
        showInDock || hasOpenWindow ? .regular : .accessory
    }

    /// What a window that just closed means for focus: hand it on (back to the app the user was in before the
    /// window opened) only when Tabbit just left the Dock while still active with no window left.
    /// If the user already switched to another app, Tabbit is not active and stays out of the way.
    static func shouldHandOffFocus(becameAccessory: Bool, isActive: Bool, hasVisibleWindow: Bool) -> Bool {
        becameAccessory && isActive && !hasVisibleWindow
    }

    /// Set by `follow(_:)`. nil in a unit-test host, where windows come and go without touching the policy.
    private static var preferences: Preferences?
    /// The app the user was in when a Tabbit window opened, to give the focus back to when it closes.
    private static var previousApp: NSRunningApplication?

    /// True while an update window that put Tabbit in the Dock is open. Set and cleared by `UpdaterDelegate`.
    static var updateWindowOpen = false

    /// True while the Settings window, the welcome tour, the "Not working here?" report or an update window is
    /// open (also when minimized: a minimized window lives in the Dock, so the Dock icon has to stay).
    static var hasOpenWindow: Bool {
        OnboardingWindowController.shared.isOpen || SettingsWindowController.shared.isOpen
            || DiagnosticReportWindowController.shared.isOpen || updateWindowOpen
    }

    /// Call right before a Tabbit window is shown: with "Show in the Dock" off, Tabbit becomes a Dock app first,
    /// so the window comes up with its Dock icon and menu bar.
    static func windowWillShow(_ window: NSWindow) {
        guard let preferences else { return }
        if let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current {
            previousApp = front
        }
        let target = policy(showInDock: preferences.showInDock, hasOpenWindow: true)
        guard NSApp.activationPolicy() != target else { return }
        NSApp.setActivationPolicy(target)
        // The menu bar of an app that just turned regular only shows once it is activated again; the caller
        // presents the window now, this brings it forward once more after the switch has settled.
        DispatchQueue.main.async {
            if window.isVisible { HostedWindow.present(window) }
        }
    }

    /// Call when a Tabbit window has closed. Checked on the next turn of the run loop, once the window is really
    /// gone (and after a window that replaces it, like a restarted tour, has opened). Never brings a window
    /// forward: closing must not pull Tabbit in front of the app the user went to.
    static func windowDidClose() {
        guard preferences != nil else { return }
        DispatchQueue.main.async { settleAfterClose() }
    }

    private static func settleAfterClose() {
        guard let preferences else { return }
        let target = policy(showInDock: preferences.showInDock, hasOpenWindow: hasOpenWindow)
        guard NSApp.activationPolicy() != target else { return }
        NSApp.setActivationPolicy(target)
        let hasVisibleWindow = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        if shouldHandOffFocus(becameAccessory: target == .accessory, isActive: NSApp.isActive,
                              hasVisibleWindow: hasVisibleWindow) {
            handFocusBack()
        }
        previousApp = nil
    }

    /// Gives the focus back to the app the user was in. Never hides Tabbit: hiding would take the suggestion
    /// overlay and the rewrite panels with it, and nothing would bring them back while the user types elsewhere.
    private static func handFocusBack() {
        if let previousApp, !previousApp.isTerminated {
            NSApp.yieldActivation(to: previousApp)
            if previousApp.activate(options: []) { return }
        }
        // Nobody to go back to: hiding lets macOS bring the next app forward. Tabbit's floating panels have
        // `canHide == false` so they stay, and unhiding at once keeps Tabbit itself out of the hidden state.
        NSApp.hide(nil)
        DispatchQueue.main.async { NSApp.unhideWithoutActivation() }
    }

    /// Switches the activation policy when the setting changes. A window that is open stays in front and key.
    private static func apply(showInDock: Bool) {
        let target = policy(showInDock: showInDock, hasOpenWindow: hasOpenWindow)
        guard NSApp.activationPolicy() != target else { return }
        let frontWindow = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey && !$0.isMiniaturized }
        NSApp.setActivationPolicy(target)
        guard let frontWindow else { return }
        // The policy change deactivates the app on its way out; bring the window back once it has settled.
        DispatchQueue.main.async {
            HostedWindow.present(frontWindow)
        }
    }

    /// Re-applies the policy every time `showInDock` changes, for as long as the app runs.
    static func follow(_ preferences: Preferences) {
        self.preferences = preferences
        let showInDock = withObservationTracking {
            preferences.showInDock
        } onChange: {
            Task { @MainActor in follow(preferences) }
        }
        apply(showInDock: showInDock)
    }
}
