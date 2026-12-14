import SwiftUI

/// Tabbit is a menu bar app (LSUIElement). The settings and onboarding windows are plain NSWindows owned by
/// `SettingsWindowController` and `OnboardingWindowController`, so the menu and AppDelegate can open them directly.
@main
struct TabbitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarMenu()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.menu)
    }
}

/// The menu bar icon: the template mark drawn at 18 pt (macOS tints it for light and dark menu bars).
/// It claps its ears with the overlay badge on every accepted suggestion, winces when one is undone and closes its
/// eyes while paused (`AppServices.start` calls `MenuBarClapAnimator.follow(preferences)`).
struct MenuBarLabel: View {
    static let pointSize: CGFloat = 18

    @State private var animator = MenuBarClapAnimator.shared

    var body: some View {
        Image(nsImage: MenuBarMarkImages.image(pose: animator.current, pointSize: Self.pointSize))
    }
}
