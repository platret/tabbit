import SwiftUI

/// The app menu bar shown while Tabbit is in front as a Dock app. SwiftUI supplies the standard items (Hide,
/// Hide Others, Show All, Quit, the Edit menu's Undo…Select All, the Window menu); this adds Tabbit's own.
struct TabbitCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(tr("About \(Brand.name)")) { AppMenuActions.showAbout() }
            Button(tr("Check for Updates…")) { Updater.shared.checkForUpdates() }
                .disabled(!Updater.shared.canCheckForUpdates)
        }
        CommandGroup(replacing: .appSettings) {
            Button(tr("Settings…")) { AppMenuActions.showSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button(tr("Show Welcome Tour")) { AppMenuActions.showWelcomeTour() }
        }
        // Tabbit has no documents, no sidebar to toggle and no help book.
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .sidebar) {}
        CommandGroup(replacing: .toolbar) {}
        CommandGroup(replacing: .help) {}
        CommandGroup(after: .windowSize) {
            Button(tr("Close")) { AppMenuActions.closeFrontWindow() }
                .keyboardShortcut("w", modifiers: .command)
        }
    }
}

/// What the app menu items do, kept apart from the SwiftUI menu so AppDelegate can share them.
@MainActor
enum AppMenuActions {
    static func showAbout() {
        SettingsWindowController.shared.show(page: .about)
    }

    static func showSettings() {
        SettingsWindowController.shared.show()
    }

    /// Brings an open tour forward where the user left off; starts one from the first step only when none is open.
    static func showWelcomeTour() {
        OnboardingWindowController.shared.focusOrShow()
    }

    /// Window › Close (Cmd-W): the key window, through the responder chain so a window can still refuse.
    static func closeFrontWindow() {
        NSApp.keyWindow?.performClose(nil)
    }
}
