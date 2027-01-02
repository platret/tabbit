import AppKit
import SwiftUI

/// Owns the onboarding window.
@MainActor
final class OnboardingWindowController {
    static let shared = OnboardingWindowController()

    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    /// True while the onboarding window is open (also when minimized).
    var isOpen: Bool { window != nil }

    /// Shows onboarding while the current version of it has not been finished.
    func showIfNeeded() {
        guard !Preferences.shared.hasCompletedOnboarding else { return }
        show()
    }

    /// Brings an open onboarding window forward where it left off, or starts a new one (the Dock icon,
    /// Tabbit › Show Welcome Tour and About › Show Welcome Tour).
    func focusOrShow() {
        if let window {
            DockPresence.windowWillShow(window)
            HostedWindow.present(window)
        } else {
            show()
        }
    }

    /// Shows onboarding, closing any open one. An unfinished tour opens at the step it was on (also after a
    /// relaunch); a finished one starts from the first step.
    func show() {
        window?.close()
        let model = OnboardingModel.forApp(systemPredictions: .shared)
        model.onSound = { TourSounds.shared.play($0) }
        let window = HostedWindow.make(
            title: tr("Welcome to \(Brand.name)"),
            size: OnboardingStage.size,
            autosaveName: "TabbitOnboarding",
            content: OnboardingView(model: model, onFinish: { [weak self] in self?.close() })
        )
        // The practice step only listens to keys typed in this window.
        window.identifier = NSUserInterfaceItemIdentifier(WindowID.onboarding)
        self.window = window
        // Closing with the red button tears the view down too, so the live bunny, the typing bubble and the
        // practice key monitor stop instead of running in a hidden window.
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            MainActor.assumeIsolated { OnboardingWindowController.shared.tearDown() }
        }
        DockPresence.windowWillShow(window)
        HostedWindow.present(window)
    }

    func close() {
        window?.close()
        tearDown()
    }

    private func tearDown() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window?.contentView = nil
        window = nil
        DockPresence.windowDidClose()
    }
}
