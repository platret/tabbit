import AppKit
import SwiftUI

/// A transparent, click-through panel that floats over every app without ever taking focus or keystrokes.
final class OverlayPanel<Content: View>: NSPanel {
    let hostingView: NSHostingView<Content>

    init(rootView: Content) {
        hostingView = NSHostingView(rootView: rootView)
        // The panel's frame is set by the layout code; the hosting view must not resize the window.
        hostingView.sizingOptions = []

        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        contentView = hostingView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Swaps the content and frame in the same pass and draws right away, so the panel never
    /// shows stale content at its new position.
    func present(_ rootView: Content, frame: CGRect) {
        hostingView.rootView = rootView
        let alignedFrame = backingAlignedRect(frame, options: .alignAllEdgesOutward)
        if self.frame != alignedFrame {
            setFrame(alignedFrame, display: false)
        }
        hostingView.layoutSubtreeIfNeeded()
        display()
        if hasShadow {
            invalidateShadow()
        }
        if !isVisible {
            orderFrontRegardless()
        }
    }
}
