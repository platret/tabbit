import AppKit
import SwiftUI

/// Owns the "Not working here?" window, opened from the menu bar menu and the Support page. Makes the report
/// when it opens, so it describes the app as it is right then.
@MainActor
final class DiagnosticReportWindowController {
    static let shared = DiagnosticReportWindowController()

    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    /// True while the window is open (also when minimized).
    var isOpen: Bool { window != nil }

    /// Checks `app` (the app the user was just in) and shows the report. Called before Tabbit's window takes
    /// focus, though the check asks the app itself and so works with Tabbit in front too.
    func show(for app: MenuBarContext.FrontmostApp) {
        let services = AppServices.shared
        let snapshot = DiagnosticCollector.collect(
            for: app, focus: services.focusReader, lastTry: services.engine.lastTry(in: app.bundleID),
            timings: services.engine.timings(in: app.bundleID))
        let content = DiagnosticReportView(snapshot: snapshot, onClose: { [weak self] in self?.close() })
        let window: NSWindow
        if let open = self.window {
            window = open
            window.contentView = HostedWindow.fixedSizeHost(for: content, size: DiagnosticReportView.size)
        } else {
            window = makeWindow(content: content)
            self.window = window
        }
        DockPresence.windowWillShow(window)
        HostedWindow.present(window)
    }

    func close() {
        window?.close()
    }

    /// Closing tears the content down; the next `show` makes a fresh report.
    private func tearDown() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window?.contentView = nil
        window = nil
        DockPresence.windowDidClose()
    }

    private func makeWindow(content: DiagnosticReportView) -> NSWindow {
        let window = HostedWindow.make(
            title: tr("Not working here?"),
            size: DiagnosticReportView.size,
            autosaveName: "TabbitCheckupWindow",
            content: content
        )
        window.styleMask.remove(.miniaturizable)
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            MainActor.assumeIsolated { DiagnosticReportWindowController.shared.tearDown() }
        }
        return window
    }
}
