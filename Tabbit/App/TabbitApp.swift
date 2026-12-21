import SwiftUI

/// Tabbit is a Dock app with a menu bar icon (the Dock icon can be turned off in Settings › General). The settings
/// and onboarding windows are plain NSWindows owned by `SettingsWindowController` and `OnboardingWindowController`,
/// so the app menu, the menu bar icon and AppDelegate all open the same windows. There is deliberately no SwiftUI
/// `Settings` scene: Settings… in the app menu opens `SettingsWindowController`'s window.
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
        .commands { TabbitCommands() }
    }
}

/// The menu bar icon: the template mark drawn at 18 pt (macOS tints it for light and dark menu bars).
/// It claps its ears with the overlay badge on every accepted suggestion, winces when one is undone, and
/// closes its eyes and lowers its ears while paused or while the model is asleep (`MenuBarClapAnimator.follow`).
struct MenuBarLabel: View {
    static let pointSize: CGFloat = 18

    @State private var animator = MenuBarClapAnimator.shared

    var body: some View {
        Image(nsImage: MenuBarMarkImages.image(pose: animator.current, pointSize: Self.pointSize))
    }
}
