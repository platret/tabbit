import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // As a unit-test host, start nothing: no event tap, no onboarding window, no permission prompts.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        MainActor.assumeIsolated {
            AppServices.shared.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppServices.shared.stop()
        }
    }

    /// Opening Tabbit again from Finder or Spotlight shows Settings (there is no Dock icon).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            SettingsWindowController.shared.show()
        }
        return true
    }
}
