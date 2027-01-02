import AppKit
import Observation
import Sparkle
import os

/// Sparkle, wrapped for SwiftUI. One shared instance: create it at launch so scheduled checks run.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    /// False when the build has no update signing key (local and CI builds); update checks are then unavailable.
    let isConfigured: Bool
    private(set) var canCheckForUpdates = false

    /// Sparkle's "check automatically" setting: a check each time Tabbit starts (see `checkSoonAfterLaunch`) and
    /// Sparkle's own check every four hours while it runs.
    var automaticallyChecksForUpdates: Bool {
        get {
            access(keyPath: \.automaticallyChecksForUpdates)
            return controller.updater.automaticallyChecksForUpdates
        }
        set {
            withMutation(keyPath: \.automaticallyChecksForUpdates) {
                controller.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    /// Sparkle keeps its delegates weakly; this is the strong reference.
    @ObservationIgnored let delegate = UpdaterDelegate()
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    init(bundle: Bundle = .main) {
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: delegate,
                                                  userDriverDelegate: delegate)
        isConfigured = Self.hasSigningKey(bundle)
        // Set before the updater starts: on a first launch Sparkle's own scheduled check is overdue and runs at once.
        delegate.welcomeTourActive = Self.welcomeTourActive

        guard isConfigured else {
            Logger.settingsUI.info("Updates disabled: this build has no SUPublicEDKey")
            return
        }
        // Brings an update found by the startup check forward. While an update is on show, Sparkle's
        // "check for updates" puts that same alert in front (and activates Tabbit) instead of checking again.
        delegate.bringUpdateToFront = { [weak controller] in controller?.checkForUpdates(nil) }
        controller.startUpdater()
        canCheckForUpdates = controller.updater.canCheckForUpdates
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            guard let canCheck = change.newValue else { return }
            Task { @MainActor in self?.canCheckForUpdates = canCheck }
        }
    }

    func checkForUpdates() {
        guard isConfigured else { return }
        controller.checkForUpdates(nil)
    }

    /// The check on every start: a few seconds after launch, look for a new version in the background and, if
    /// there is one, show the update window in front. `welcomeTourActive` is read now and again when the check
    /// is due: a first run (straight from the download, so already the newest) gets the tour, not an update.
    func checkSoonAfterLaunch(welcomeTourActive: @escaping @MainActor () -> Bool = Updater.welcomeTourActive) {
        delegate.welcomeTourActive = welcomeTourActive
        guard launchCheck(welcomeTourActive: welcomeTourActive()) != .skip else { return }
        // From now on, also covers Sparkle's own check every four hours if it happens to fire first.
        delegate.showsNextUpdateInFront = true
        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchUpdateCheck.delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch self.launchCheck(welcomeTourActive: welcomeTourActive()) {
                case .check:
                    self.delegate.showsNextUpdateInFront = true
                    self.controller.updater.checkForUpdatesInBackground()
                case .joinRunningCheck:
                    self.delegate.showsNextUpdateInFront = true
                case .skip:
                    self.delegate.showsNextUpdateInFront = false
                }
            }
        }
    }

    private func launchCheck(welcomeTourActive: Bool) -> LaunchUpdateCheck {
        guard isConfigured else { return .skip }
        let updater = controller.updater
        return LaunchUpdateCheck.decide(
            isConfigured: isConfigured,
            automaticallyChecks: updater.automaticallyChecksForUpdates,
            welcomeTourActive: welcomeTourActive,
            sessionInProgress: updater.sessionInProgress,
            canCheckForUpdates: updater.canCheckForUpdates,
            secondsSinceLastCheck: updater.lastUpdateCheckDate.map { Date().timeIntervalSince($0) })
    }

    /// Setup is not finished or the welcome tour is open: no update window may appear over it.
    static func welcomeTourActive() -> Bool {
        !Preferences.shared.hasCompletedOnboarding || OnboardingWindowController.shared.isOpen
    }

    static func hasSigningKey(_ bundle: Bundle) -> Bool {
        let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// What the check on every start does.
enum LaunchUpdateCheck: Equatable {
    /// Look for a new version now, in the background.
    case check
    /// A check is already running (Sparkle's own one every four hours): treat it as the startup check.
    case joinRunningCheck
    /// Nothing: updates are off or unavailable, the welcome tour is up, or Sparkle just looked.
    case skip

    /// How long after launch the check runs, so it never competes with the first window.
    static let delay: TimeInterval = 5
    /// A check this recent (Sparkle's own, right at launch) makes another one pointless.
    static let recentCheckInterval: TimeInterval = 60

    static func decide(isConfigured: Bool, automaticallyChecks: Bool, welcomeTourActive: Bool,
                       sessionInProgress: Bool, canCheckForUpdates: Bool,
                       secondsSinceLastCheck: TimeInterval?) -> LaunchUpdateCheck {
        guard isConfigured, automaticallyChecks, !welcomeTourActive else { return .skip }
        if sessionInProgress { return .joinRunningCheck }
        if let secondsSinceLastCheck, secondsSinceLastCheck >= 0, secondsSinceLastCheck < recentCheckInterval {
            return .skip
        }
        return canCheckForUpdates ? .check : .skip
    }
}

/// How Tabbit shows an update window that Sparkle is about to put up.
struct UpdateAlertPlan: Equatable {
    /// Put Tabbit in the Dock (if it is menu bar only) while the update window is open, so it can be found again.
    var showsInDock: Bool
    /// Tabbit itself brings the window forward and makes it key.
    var bringsToFront: Bool

    /// `handledBySparkle` is false only for the startup check, which Tabbit shows itself, in front.
    /// A check the user asked for is brought forward by Sparkle. Sparkle's quiet scheduled check keeps its gentle
    /// behaviour (it never takes the focus from the app the user is typing in).
    static func make(handledBySparkle: Bool, userInitiated: Bool) -> UpdateAlertPlan {
        if !handledBySparkle { return UpdateAlertPlan(showsInDock: true, bringsToFront: true) }
        if userInitiated { return UpdateAlertPlan(showsInDock: true, bringsToFront: false) }
        return UpdateAlertPlan(showsInDock: false, bringsToFront: false)
    }
}

/// Sparkle's delegates. Tabbit is often a menu bar (accessory) app, where Sparkle would show a scheduled update
/// behind other apps; for the check at startup Tabbit takes over and shows it in front instead.
/// Sparkle calls these on the main thread.
final class UpdaterDelegate: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// Set while the startup check runs: the update it finds is shown in front, not gently.
    var showsNextUpdateInFront = false
    /// Puts the update alert in front and makes it key. Set by `Updater` once its controller exists.
    var bringUpdateToFront: (() -> Void)?
    /// True while Tabbit is in the Dock only because an update window is open.
    private(set) var addedDockIcon = false
    /// While this says the welcome tour is up, Sparkle's own background checks are held back (see
    /// `updater(_:mayPerform:)`). Set by `Updater` before the updater starts.
    var welcomeTourActive: (@MainActor () -> Bool)?

    // MARK: SPUStandardUserDriverDelegate

    /// Tabbit handles scheduled updates itself (see below), so Sparkle need not warn about a background app.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// No side effects here (Sparkle's rule): only says who shows the update.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        !showsNextUpdateInFront
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        let plan = UpdateAlertPlan.make(handledBySparkle: handleShowingUpdate, userInitiated: state.userInitiated)
        showsNextUpdateInFront = false
        MainActor.assumeIsolated {
            if plan.showsInDock {
                DockPresence.updateWindowOpen = true
                showDockIcon()
            }
            guard plan.bringsToFront else { return }
            // Next turn of the run loop: a Dock icon that just appeared settles first, so the menu bar comes too.
            DispatchQueue.main.async { [weak self] in self?.bringUpdateToFront?() }
        }
    }

    func standardUserDriverWillFinishUpdateSession() {
        showsNextUpdateInFront = false
        addedDockIcon = false
        MainActor.assumeIsolated {
            guard DockPresence.updateWindowOpen else { return }
            DockPresence.updateWindowOpen = false
            // Back to menu bar only, unless "Show in the Dock" is on or a Tabbit window is open.
            DockPresence.windowDidClose()
        }
    }

    // MARK: SPUUpdaterDelegate

    /// Sparkle's scheduled check runs right at launch when it is overdue, as on a first launch. Held back while the
    /// welcome tour is up, so no update window lands on top of setup. A check the user asks for always runs.
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        let tourActive = MainActor.assumeIsolated { welcomeTourActive?() ?? false }
        guard Self.mayPerform(updateCheck, welcomeTourActive: tourActive) else {
            throw NSError(domain: "app.tabbit.Tabbit.updates", code: 1, userInfo: [
                NSLocalizedDescriptionKey: tr("Update checks wait until the welcome tour is finished.")])
        }
    }

    /// The pure part of `updater(_:mayPerform:)`.
    static func mayPerform(_ updateCheck: SPUUpdateCheck, welcomeTourActive: Bool) -> Bool {
        updateCheck != .updatesInBackground || !welcomeTourActive
    }

    /// Ends the startup check also when it found nothing (no update window, so no session end above).
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        showsNextUpdateInFront = false
    }

    @MainActor
    private func showDockIcon() {
        guard NSApp.activationPolicy() == .accessory else { return }
        NSApp.setActivationPolicy(.regular)
        addedDockIcon = true
    }
}
