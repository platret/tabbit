import AppKit
import SwiftUI

/// Owns the onboarding window.
@MainActor
final class OnboardingWindowController {
    static let shared = OnboardingWindowController()

    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    /// Shows onboarding on first launch only.
    func showIfNeeded() {
        guard !Preferences.shared.hasCompletedOnboarding else { return }
        show()
    }

    /// Shows onboarding from the first step (also used by About › Show Onboarding).
    func show() {
        window?.close()
        let window = HostedWindow.make(
            title: "Welcome to \(Brand.name)",
            size: OnboardingStage.size,
            autosaveName: "TabbitOnboarding",
            content: OnboardingView(onFinish: { [weak self] in self?.close() })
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
    }
}
