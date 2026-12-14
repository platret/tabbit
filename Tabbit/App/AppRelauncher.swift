import AppKit
import os

/// Restarts Tabbit: the "Restart Tabbit" button macOS asks for after some permissions (Input Monitoring only
/// takes effect in a fresh process). The welcome tour saved its step, so it comes back where it was.
///
/// A small detached shell waits for this process to exit, then opens the very same app bundle again
/// (`Bundle.main.bundleURL`, never another copy found by bundle ID). Waiting first means there are never two
/// Tabbits with two event taps, and `open` launches a fresh instance instead of re-activating the dying one.
enum AppRelauncher {
    /// What to run to bring the app back.
    struct Command: Equatable {
        var executable: URL
        var arguments: [String]
    }

    /// How long the helper waits for the old process to exit before opening the app anyway. If the quit was
    /// cancelled, `open` then just brings the running Tabbit forward: still never a second copy.
    static let exitTimeout: Double = 10
    /// A short pause after the old process is gone, so Launch Services has let go of it.
    static let settleDelay: Double = 0.3

    /// The helper command. The pid and the bundle path go in as positional arguments (`$1`, `$2`), never pasted
    /// into the script, so a path with spaces or quotes cannot break it.
    static func command(bundleURL: URL, waitingFor pid: Int32,
                        timeout: Double = exitTimeout, settle: Double = settleDelay) -> Command {
        let ticks = max(1, Int((timeout * 10).rounded()))
        let script = """
        i=0; while kill -0 "$1" 2>/dev/null && [ "$i" -lt \(ticks) ]; do sleep 0.1; i=$((i+1)); done; \
        sleep \(String(format: "%.2f", max(0, settle))); exec /usr/bin/open "$2"
        """
        return Command(executable: URL(fileURLWithPath: "/bin/sh"),
                       arguments: ["-c", script, "tabbit-relaunch", String(pid), bundleURL.path])
    }

    @MainActor private static var isRelaunching = false
    private static let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "App")

    /// Starts the helper, then quits. A second click while quitting does nothing. `page`: the Settings page the
    /// restart was started from, opened again once Tabbit is back so the user sees it worked.
    @MainActor
    static func relaunch(reopeningSettingsOn page: SettingsPage? = nil, bundleURL: URL = Bundle.main.bundleURL) {
        guard !isRelaunching else { return }
        isRelaunching = true
        Preferences.shared.rememberSettingsPageForRelaunch(page?.rawValue)
        let command = command(bundleURL: bundleURL, waitingFor: ProcessInfo.processInfo.processIdentifier)
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            // No shell: open a new instance of this same bundle directly, then quit once it is on its way.
            logger.error("Relaunch helper failed: \(error.localizedDescription, privacy: .public)")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, error in
                let failure = error?.localizedDescription
                Task { @MainActor in
                    if let failure {
                        logger.error("Relaunch failed: \(failure, privacy: .public)")
                        Preferences.shared.rememberSettingsPageForRelaunch(nil)
                        isRelaunching = false
                    } else {
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }
}
