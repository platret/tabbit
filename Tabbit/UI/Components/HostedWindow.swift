import AppKit
import SwiftUI

/// Builds the borderless-looking windows Tabbit uses (settings, onboarding): full-size content with a transparent
/// title bar, so SwiftUI draws everything and only the traffic lights remain.
enum HostedWindow {
    @MainActor
    static func make<Content: View>(title: String, size: CGSize, autosaveName: String, content: Content) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // An empty unified toolbar lowers the traffic lights into the sidebar, like System Settings.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
        let hostingView = NSHostingView(rootView: content)
        // The window has a fixed size; without this the hosting view adds the toolbar's safe area on top of it.
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.setContentSize(size)
        window.center()
        window.setFrameAutosaveName(autosaveName)
        // The autosaved frame brings back the old size too; the windows are not resizable, so keep ours.
        if window.frame.size != window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size {
            let top = window.frame.maxY
            window.setContentSize(size)
            window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
        }
        return window
    }

    /// Brings a window of this menu bar (LSUIElement) app to the front.
    @MainActor
    static func present(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
