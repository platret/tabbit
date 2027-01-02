import AppKit
import SwiftUI

/// Builds the borderless-looking windows Tabbit uses (settings, onboarding): full-size content with a transparent
/// title bar, so SwiftUI draws everything and only the traffic lights remain.
enum HostedWindow {
    @MainActor
    static func make<Content: View>(title: AppText, size: CGSize, autosaveName: String, content: Content) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        keepTitle(title, on: window)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // An empty unified toolbar lowers the traffic lights into the sidebar, like System Settings.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        // Takes part in Cmd-` cycling and Mission Control like any app window. It comes to the current Space when
        // opened from the Dock or the menu bar icon instead of switching Spaces; no full screen for fixed sizes.
        window.collectionBehavior = [.managed, .participatesInCycle, .moveToActiveSpace, .fullScreenNone]
        window.isExcludedFromWindowsMenu = false
        window.contentView = fixedSizeHost(for: content, size: size)
        window.setContentSize(size)
        window.center()
        window.setFrameAutosaveName(autosaveName)
        // Put the window back where the user left it, also after a relaunch (centred only the first time).
        window.setFrameUsingName(autosaveName)
        keepDesignedSize(window, size: size)
        return window
    }

    /// The window's name in the app's language, also after that changes while the window is open.
    @MainActor
    static func keepTitle(_ title: AppText, on window: NSWindow) {
        withObservationTracking {
            window.title = tr(title)
        } onChange: { [weak window] in
            Task { @MainActor in
                if let window { keepTitle(title, on: window) }
            }
        }
    }

    /// The SwiftUI content inside a plain container view the size of the window. As the window's own content view,
    /// a hosting view resizes the window to its content plus the title bar's safe area once it first lays out,
    /// even with no sizing options: 66 pt taller with the unified toolbar (720 x 586 for the 720 x 520 tour,
    /// 860 x 706 for Settings), an empty band the size of the toolbar. One level down it just fills the container
    /// and the window keeps the designed size, with the traffic lights over the content as designed. The root
    /// views ignore the safe area, so they draw exactly as before.
    @MainActor
    static func fixedSizeHost<Content: View>(for content: Content, size: CGSize) -> NSView {
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        let hostingView = NSHostingView(rootView: content)
        hostingView.sizingOptions = []
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        return container
    }

    /// The autosaved frame brings back the old size too; the windows are not resizable, so put ours back, keeping
    /// the saved top-left corner. With full-size content the frame is exactly the designed size: the toolbar and
    /// the traffic lights sit on top of the content, with no band of their own. (Builds where the hosting view was
    /// the content view saved frames 66 pt taller, e.g. 720 x 586 for the 720 x 520 tour; this shrinks those back.)
    @MainActor
    static func keepDesignedSize(_ window: NSWindow, size: CGSize) {
        guard window.frame.size != window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size else { return }
        let top = window.frame.maxY
        window.setContentSize(size)
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
    }

    /// Brings a window to the front, makes it key and activates Tabbit. Works both as a Dock app and as a
    /// menu bar only app (`showInDock` off), where the status item menu is the usual way in.
    @MainActor
    static func present(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        // A menu bar only Tabbit may have hidden itself to hand focus back (see `DockPresence`); come back first.
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        // Not every window follows a click on Tabbit: Settings opened from Shortcuts or Spotlight, the welcome tour
        // at a login-item launch, the status item menu of a menu bar only app. Asking politely with `activate()`
        // can be refused there, leaving the window behind another app and not key (no typing in the name field),
        // so Tabbit asks to come forward ahead of the app the user was in.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
