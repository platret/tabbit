import ApplicationServices
import Foundation

/// The slower caret probes, used only when `AXBoundsForRange` around the caret gave nothing usable.
extension AXElement {
    /// The caret's line: its character range and bounds, from `AXInsertionPointLineNumber`
    /// (or `AXLineForIndex`), then `AXRangeForLine` and `AXBoundsForRange`. Two to four IPC calls.
    /// Classic Cocoa text engines (including the ones that draw their own canvas) answer this even when
    /// they give no rect for the empty range at the caret.
    ///
    /// A line that does not hold the caret (a stale `AXInsertionPointLineNumber` right after Return) is
    /// retried once with `AXLineForIndex`, then dropped.
    func caretLine(caret: Int, previousCharacterIsNewline: Bool) -> (range: Range<Int>, bounds: CGRect)? {
        func range(ofLine line: Int?) -> Range<Int>? {
            guard let line, line >= 0,
                  let range = AXCast.range(parameterized(kAXRangeForLineParameterizedAttribute, parameter: line as CFNumber)),
                  Self.line(range, holdsCaret: caret, previousCharacterIsNewline: previousCharacterIsNewline)
            else { return nil }
            return range
        }
        func lineForIndex() -> Int? {
            AXCast.int(parameterized(kAXLineForIndexParameterizedAttribute, parameter: caret as CFNumber))
        }
        let insertionLine = AXCast.int(value(kAXInsertionPointLineNumberAttribute))
        let found = insertionLine != nil
            ? range(ofLine: insertionLine) ?? range(ofLine: lineForIndex())
            : range(ofLine: lineForIndex())
        guard let found, let bounds = bounds(for: found) else { return nil }
        return (found, bounds)
    }

    /// True when the caret is on the line of `range`: inside it or at its end, but not just past a line break
    /// that ends it (the caret is then at the start of the next line).
    static func line(_ range: Range<Int>, holdsCaret caret: Int, previousCharacterIsNewline: Bool) -> Bool {
        guard range.lowerBound <= caret, caret <= range.upperBound else { return false }
        return !(caret == range.upperBound && caret > range.lowerBound && previousCharacterIsNewline)
    }

    /// The caret from text markers, a zero-width rect at the caret, or nil.
    ///
    /// WebKit, Chromium and Electron editors answer this where `AXBoundsForRange` returns zero rects.
    /// The marker lives on the editor or one of its parents, so up to `maxDepth` elements are tried,
    /// stopping at the web area. Native fields have no markers: pass `maxDepth: 1` there, one failing call.
    ///
    /// - Parameters:
    ///   - accept: Validates a candidate rect; `isCaret` is true for the empty caret range and
    ///     false for the character before it.
    ///   - hasTimeLeft: Checked before each parent, so a slow app cannot stall typing for the whole walk.
    func textMarkerCaret(
        maxDepth: Int,
        hasTimeLeft: () -> Bool = { true },
        accept: (_ rect: CGRect, _ isCaret: Bool) -> Bool
    ) -> CGRect? {
        var current: AXElement? = self
        for depth in 0..<max(maxDepth, 1) {
            guard let element = current, depth == 0 || hasTimeLeft() else { return nil }
            let attributes = element.values([AXExtraAttribute.selectedTextMarkerRange, kAXRoleAttribute, kAXParentAttribute])
            if let raw = attributes[AXExtraAttribute.selectedTextMarkerRange],
               CFGetTypeID(raw) == AXTextMarkerRangeGetTypeID() {
                return element.caret(inMarkerRange: unsafeDowncast(raw, to: AXTextMarkerRange.self), accept: accept)
            }
            if AXCast.string(attributes[kAXRoleAttribute]) == AXExtraAttribute.webAreaRole { return nil }
            current = AXCast.element(attributes[kAXParentAttribute])
        }
        return nil
    }

    private func caret(inMarkerRange range: AXTextMarkerRange, accept: (CGRect, Bool) -> Bool) -> CGRect? {
        // A real selection has no single caret.
        if let length = AXCast.int(parameterized(AXExtraAttribute.lengthForTextMarkerRange, parameter: range)), length != 0 {
            return nil
        }
        if let rect = AXCast.rect(parameterized(AXExtraAttribute.boundsForTextMarkerRange, parameter: range)),
           accept(rect, true) {
            return CGRect(x: rect.minX, y: rect.minY, width: 1, height: rect.height)
        }
        // The empty range gave a line box or nothing: use the right edge of the character before the caret.
        let caret = AXTextMarkerRangeCopyEndMarker(range)
        guard let previous = parameterized(AXExtraAttribute.previousTextMarker, parameter: caret),
              let pair = parameterized(AXExtraAttribute.textMarkerRangeForUnorderedMarkers,
                                       parameter: [previous, caret] as CFArray),
              let character = AXCast.string(parameterized(AXExtraAttribute.stringForTextMarkerRange, parameter: pair)),
              character.last?.isNewline == false,
              let rect = AXCast.rect(parameterized(AXExtraAttribute.boundsForTextMarkerRange, parameter: pair)),
              accept(rect, false)
        else { return nil }
        return CGRect(x: rect.maxX, y: rect.minY, width: 1, height: rect.height)
    }
}
