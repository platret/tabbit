import AppKit
import ApplicationServices

/// Where the selection is on screen, read from the Accessibility API. All results are AppKit global
/// coordinates (bottom-left origin); AX rects are converted on the way out.
enum RewriteSelectionGeometry {
    /// Bounds of the whole selection, or the caret / field as a fallback.
    @MainActor
    static func selectionRect(in field: FieldSnapshot) -> CGRect? {
        let range = selectedRange(of: field.element)
        let rect = range.flatMap { bounds(of: $0, in: field.element) } ?? field.caretRect ?? field.fieldFrame
        return rect.map(CGRect.appKitRect(fromQuartz:))
    }

    /// Bounds of the last selected character, where the selection ends.
    @MainActor
    static func selectionEndRect(in field: FieldSnapshot) -> CGRect? {
        let lastCharacter = selectedRange(of: field.element).flatMap { range -> CFRange? in
            guard range.length > 0 else { return nil }
            return CFRange(location: range.location + range.length - 1, length: 1)
        }
        let rect = lastCharacter.flatMap { bounds(of: $0, in: field.element) } ?? field.caretRect
        return rect.map(CGRect.appKitRect(fromQuartz:))
    }

    /// The mouse pointer as a zero-size rect, the anchor of last resort.
    @MainActor
    static var mouseRect: CGRect {
        CGRect(origin: NSEvent.mouseLocation, size: .zero)
    }

    /// The visible frame of the screen that shows `rect`, or of the main screen.
    @MainActor
    static func visibleFrame(containing rect: CGRect) -> CGRect {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1_440, height: 900)
    }

    // MARK: - AX

    private static func selectedRange(of element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    private static func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        guard let rangeValue = AXValueCreate(.cfRange, &range) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &value
        ) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect) else { return nil }
        // Some apps answer with an empty rect at the origin instead of an error.
        guard rect.width > 0 || rect.height > 0, rect.origin != .zero else { return nil }
        return rect
    }
}
