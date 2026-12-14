import AppKit
import SwiftUI

/// A borderless, non-activating panel with a rounded, adaptive material background.
/// Showing it never activates Tabbit, so the app the user is writing in stays frontmost
/// and keeps its selection.
final class RewritePanelWindow: NSPanel {
    private let allowsKey: Bool

    init(contentRect: CGRect, allowsKey: Bool) {
        self.allowsKey = allowsKey
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        // Works over the app being written in: hiding Tabbit must not take it away.
        canHide = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    /// Puts `content` on a material background clipped to `cornerRadius`.
    func setContent(_ content: NSView, cornerRadius: CGFloat) {
        let background = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: cornerRadius)
        content.frame = background.bounds
        content.autoresizingMask = [.width, .height]
        background.addSubview(content)
        contentView = background
    }

    /// The mask also shapes the window shadow, which AppKit derives from the content's alpha.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A hosting view that takes the first click even when its window is not key,
/// so buttons in non-activating panels react on the first click.
final class RewriteFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
