import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// As a unit-test host, start nothing: no event tap, no windows, no permission prompts, no Dock changes.
    private var isTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// Read while the launch Apple event is still current; used once the app has finished launching.
    private var launchedAsLoginItem = false
    /// Waits for Tabbit to come to the front after a `.settings` launch.
    private var launchActivationObserver: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !isTestHost else { return }
        MainActor.assumeIsolated {
            launchedAsLoginItem = LaunchContext.launchedAsLoginItem()
            // Before any window appears: a Dock app by default, menu bar only when "Show Tabbit in the Dock" is off
            // (and no Tabbit window is open). Keeps following the setting and the windows while the app runs.
            DockPresence.follow(Preferences.shared)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isTestHost else { return }
        MainActor.assumeIsolated {
            // The open-application event is current here too; either reading counts.
            launchedAsLoginItem = launchedAsLoginItem || LaunchContext.launchedAsLoginItem()
            AppServices.shared.start()
            BrandWord.learnIfNeeded(spellChecker: SystemSpellChecker.shared, preferences: Preferences.shared)
            // A restart from a Settings page (Settings › Permissions) comes back on that page; read once.
            let page = Preferences.shared.takeSettingsPageForRelaunch().flatMap(SettingsPage.init(rawValue:))
            let decision = LaunchWindowDecision.decide(
                onboardingNeeded: !Preferences.shared.hasCompletedOnboarding,
                launchedAsLoginItem: launchedAsLoginItem
            )
            if decision == .settings {
                openSettingsOnceInFront(page: page ?? .general)
            } else {
                open(decision, settingsPage: page ?? .general)
            }
            // Look for a new version on every start, a few seconds in; not while the welcome tour is up.
            Updater.shared.checkSoonAfterLaunch()
        }
    }

    /// Opens Settings when Tabbit comes to the front right after launching: the user opened it, or a restart
    /// brought it back. A background launch (a Shortcuts action with `openAppWhenRun = false`) never comes to the
    /// front, so it never puts a window over the app the user is in.
    @MainActor
    private func openSettingsOnceInFront(page: SettingsPage) {
        let launchedAt = Date()
        let openIfStillWanted: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.stopWaitingForLaunchActivation()
            guard LaunchWindowDecision.opensSettingsOnActivation(
                hasOpenWindow: DockPresence.hasOpenWindow,
                secondsSinceLaunch: Date().timeIntervalSince(launchedAt)) else { return }
            self.open(.settings, settingsPage: page)
        }
        if NSApp.isActive {
            openIfStillWanted()
            return
        }
        launchActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { openIfStillWanted() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchWindowDecision.foregroundLaunchGrace) { [weak self] in
            self?.stopWaitingForLaunchActivation()
        }
    }

    private func stopWaitingForLaunchActivation() {
        if let launchActivationObserver { NotificationCenter.default.removeObserver(launchActivationObserver) }
        launchActivationObserver = nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !isTestHost else { return }
        MainActor.assumeIsolated {
            AppServices.shared.stop()
        }
    }

    /// Clicking the Dock icon, or opening Tabbit again from Finder or Spotlight: bring back the window that is
    /// open, else open onboarding (while unfinished) or Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isTestHost else { return true }
        MainActor.assumeIsolated {
            let onboarding = OnboardingWindowController.shared
            let settings = SettingsWindowController.shared
            if onboarding.isOpen {
                onboarding.focusOrShow()
            } else if settings.isOpen {
                settings.show()
            } else {
                open(LaunchWindowDecision.decideReopen(onboardingNeeded: !Preferences.shared.hasCompletedOnboarding),
                     settingsPage: nil)
            }
        }
        // Handled here; AppKit has nothing more to do.
        return false
    }

    /// Closing the last window keeps Tabbit running: suggestions work with no window open.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @MainActor
    private func open(_ decision: LaunchWindowDecision, settingsPage: SettingsPage?) {
        switch decision {
        case .onboarding: OnboardingWindowController.shared.focusOrShow()
        case .settings: SettingsWindowController.shared.show(page: settingsPage)
        case .none: break
        }
    }
}
