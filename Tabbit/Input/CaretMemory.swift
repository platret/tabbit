import ApplicationServices
import CoreGraphics
import Foundation

/// Remembers the last exact caret of a field, so that when a later read gets no caret geometry, the caret
/// can be estimated by moving it the width of what was typed (or deleted) since.
///
/// The estimate holds only while nothing else could have moved the caret: same element, same field frame,
/// the same text after the caret, at most `maxTypedCharacters` typed or deleted, no line break in them, and the
/// estimate still inside the field (typing past its right edge means the text soft-wrapped onto a new line).
/// Clicks, scrolls and app switches call `forget()`.
struct CaretMemory {
    static let maxTypedCharacters = 40
    /// How much text around the caret is kept to check that only typing happened (never logged or stored elsewhere).
    static let contextLength = 64

    struct Anchor {
        var element: AXUIElement
        /// The exact caret, Quartz coordinates.
        var rect: CGRect
        /// UTF-16 offset of the caret in the field.
        var caret: Int
        var textBeforeTail: String
        var textAfterHead: String
        var fieldFrame: CGRect?
    }

    private(set) var anchor: Anchor?

    mutating func remember(
        element: AXUIElement,
        rect: CGRect,
        caret: Int,
        textBeforeCaret: String,
        textAfterCaret: String,
        fieldFrame: CGRect?
    ) {
        anchor = Anchor(
            element: element, rect: rect, caret: caret,
            textBeforeTail: String(textBeforeCaret.suffix(Self.contextLength)),
            textAfterHead: String(textAfterCaret.prefix(Self.contextLength)),
            fieldFrame: fieldFrame)
    }

    mutating func forget() {
        anchor = nil
    }

    /// Height of one line in `element`, from the last exact caret there (zoom included), or nil.
    func lineHeight(in element: AXUIElement) -> CGFloat? {
        guard let anchor, CFEqual(anchor.element, element) else { return nil }
        return anchor.rect.height
    }

    /// The remembered caret moved by what was typed since, or nil when that cannot be trusted.
    ///
    /// - Parameter measure: Width of a piece of text in the field's font.
    func estimate(
        element: AXUIElement,
        caret: Int,
        textBeforeCaret: String,
        textAfterCaret: String,
        fieldFrame: CGRect?,
        measure: (String) -> CGFloat
    ) -> CGRect? {
        guard let anchor, CFEqual(anchor.element, element),
              Self.sameFrame(anchor.fieldFrame, fieldFrame),
              String(textAfterCaret.prefix(Self.contextLength)) == anchor.textAfterHead
        else { return nil }

        let delta = caret - anchor.caret
        guard abs(delta) <= Self.maxTypedCharacters else { return nil }
        let x: CGFloat
        if delta >= 0 {
            guard let typed = Self.suffix(of: textBeforeCaret, utf16Count: delta),
                  !typed.contains(where: \.isNewline),
                  let kept = Self.dropSuffix(of: textBeforeCaret, utf16Count: delta),
                  kept.hasSuffix(anchor.textBeforeTail)
            else { return nil }
            x = anchor.rect.minX + (typed.isEmpty ? 0 : measure(typed))
        } else {
            guard let deleted = Self.suffix(of: anchor.textBeforeTail, utf16Count: -delta),
                  !deleted.contains(where: \.isNewline),
                  let kept = Self.dropSuffix(of: anchor.textBeforeTail, utf16Count: -delta),
                  textBeforeCaret.hasSuffix(kept)
            else { return nil }
            x = anchor.rect.minX - measure(deleted)
        }
        // Past the field's edge the text has wrapped onto the next line (or scrolled): the estimate is lost.
        if let fieldFrame, fieldFrame.width > 0, x > fieldFrame.maxX || x < fieldFrame.minX { return nil }
        return CGRect(x: x, y: anchor.rect.minY, width: 1, height: anchor.rect.height)
    }

    // MARK: Helpers

    /// The last `utf16Count` UTF-16 units of `text`, or nil when out of range or splitting a character.
    static func suffix(of text: String, utf16Count: Int) -> String? {
        let units = text.utf16
        guard utf16Count >= 0, utf16Count <= units.count else { return nil }
        return String(units.suffix(utf16Count))
    }

    /// `text` without its last `utf16Count` UTF-16 units, or nil when out of range or splitting a character.
    static func dropSuffix(of text: String, utf16Count: Int) -> String? {
        let units = text.utf16
        guard utf16Count >= 0, utf16Count <= units.count else { return nil }
        return String(units.dropLast(utf16Count))
    }

    private static func sameFrame(_ a: CGRect?, _ b: CGRect?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?):
            return abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1
                && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
        default: return false
        }
    }
}

/// Which slow caret probes recently failed in the focused element, so they are not repeated on every
/// keystroke (each can wait out the Accessibility timeout on the main thread). A failed probe is tried again
/// after `retryInterval`, or at once in another element. A probe that has answered in this element is always
/// tried: one miss there is a hiccup (an editor still settling after a keystroke), not a missing feature.
struct CaretProbeHistory {
    enum Probe: Hashable, CaseIterable {
        case textMarker
        case line
    }

    static let retryInterval: TimeInterval = 3

    private var element: AXUIElement?
    private var failedAt: [Probe: TimeInterval] = [:]
    private var answered: Set<Probe> = []

    /// - Parameter now: Seconds on a monotonic clock (`ProcessInfo.systemUptime`).
    mutating func shouldTry(_ probe: Probe, in element: AXUIElement, now: TimeInterval) -> Bool {
        focus(element)
        guard !answered.contains(probe), let failed = failedAt[probe] else { return true }
        return now - failed >= Self.retryInterval
    }

    mutating func record(_ probe: Probe, succeeded: Bool, in element: AXUIElement, now: TimeInterval) {
        focus(element)
        if succeeded {
            answered.insert(probe)
            failedAt[probe] = nil
        } else {
            failedAt[probe] = now
        }
    }

    private mutating func focus(_ element: AXUIElement) {
        if let current = self.element, CFEqual(current, element) { return }
        self.element = element
        failedAt = [:]
        answered = []
    }
}
