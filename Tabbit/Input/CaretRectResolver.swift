import CoreGraphics

/// A caret rect and how it was found. Quartz global coordinates.
struct CaretAnchor: Equatable {
    var rect: CGRect
    var source: CaretSource

    /// A 1 pt wide caret at `x` on `line`.
    init(atX x: CGFloat, line: CGRect, source: CaretSource) {
        rect = CGRect(x: x, y: line.minY, width: 1, height: line.height)
        self.source = source
    }

    init(rect: CGRect, source: CaretSource) {
        self.rect = rect
        self.source = source
    }
}

/// Finds the caret rect from Accessibility answers and rejects the garbage some apps return
/// (zero rects, whole-document or whole-line rects, rects in the wrong coordinate space).
/// All rects are Quartz global coordinates.
struct CaretRectResolver {
    static let lineHeightRange: ClosedRange<CGFloat> = 6...200
    /// How far outside the field frame a caret may sit (padding, scrolled views, rounding).
    static let fieldSlack: CGFloat = 24
    /// An "empty range" box wider than this is a line or paragraph box, not a caret.
    static let maxCaretWidth: CGFloat = 10
    /// A single character wider than this many line heights is a merged or whole-line box.
    static let maxCharacterWidthPerHeight: CGFloat = 2
    /// A line box taller than this many single-line heights (a caret seen earlier in the same field) spans
    /// several lines.
    static let maxLineHeightPerReference: CGFloat = 1.8
    /// Without a seen caret, a line box taller than this many font sizes spans several lines. Generous on
    /// purpose: the font size is the document's, unzoomed, while the box is in screen points, so 12 pt text at
    /// 200% zoom with 1.5 line spacing is a 36 pt line (3x). Only checked for fonts of 8 pt and up, since a few
    /// apps report tiny bogus sizes.
    static let maxLineHeightPerFontSize: CGFloat = 4
    /// With neither a seen caret nor a font size, a line box taller than this (about two default 13 pt lines)
    /// is taken for a paragraph.
    static let maxUnknownFontLineHeight: CGFloat = 34
    /// How far boxes that touch may be apart (rounding).
    static let shiftTolerance: CGFloat = 1.5
    /// A field at most this many lines tall is small enough to anchor a suggestion to its frame.
    static let maxElementFrameLines: CGFloat = 3

    /// What a probed rect is supposed to be, which decides how wide it may be.
    enum Shape {
        /// The empty range at the caret: a thin caret.
        case caret
        /// One character.
        case character
        /// A tab character: as wide as the distance to the next tab stop, so any width.
        case tab
        /// A whole line: any width, and its height is checked against one line's (see `maxLineHeightPerReference`).
        case line
    }

    /// Frames of all screens, Quartz global coordinates.
    var screens: [CGRect]
    var fieldFrame: CGRect?
    /// The field's font size, when known; catches line boxes that span several lines. Never applied to carets
    /// or characters: the size is unzoomed while rects are in screen points, so it would reject zoomed text.
    var fontSize: CGFloat?
    /// Height of one line in this field, from a caret seen earlier (zoom included); the best check for line boxes.
    var referenceLineHeight: CGFloat?
    /// Skip the empty-range probe (apps that merge it with the previous character).
    var skipsEmptyRange = false

    init(
        screens: [CGRect],
        fieldFrame: CGRect?,
        fontSize: CGFloat? = nil,
        referenceLineHeight: CGFloat? = nil,
        skipsEmptyRange: Bool = false
    ) {
        self.screens = screens
        self.fieldFrame = fieldFrame
        self.fontSize = fontSize
        self.referenceLineHeight = referenceLineHeight
        self.skipsEmptyRange = skipsEmptyRange
    }

    /// The caret rect from the range probes, or nil. See `anchor(caret:length:previousCharacterIsNewline:bounds:)`.
    func resolve(
        caret: Int,
        length: Int,
        previousCharacterIsNewline: Bool,
        bounds: (Range<Int>) -> CGRect?
    ) -> CGRect? {
        anchor(caret: caret, length: length, previousCharacterIsNewline: previousCharacterIsNewline, bounds: bounds)?.rect
    }

    /// Probes in order: the empty range at the caret (moved down when the app reports it one box too high, see
    /// `isShiftedUp`), the character before it (right edge),
    /// then the character after it (left edge). Returns a 1 pt wide caret, or nil.
    ///
    /// - Parameters:
    ///   - previousCharacterIsTab, nextCharacterIsTab: A tab is as wide as the gap to the next tab stop, so its
    ///     box is not held to a single character's width.
    func anchor(
        caret: Int,
        length: Int,
        previousCharacterIsNewline: Bool,
        previousCharacterIsTab: Bool = false,
        nextCharacterIsTab: Bool = false,
        bounds: (Range<Int>) -> CGRect?
    ) -> CaretAnchor? {
        if !skipsEmptyRange, let rect = bounds(caret..<caret), isPlausible(rect, shape: .caret) {
            let isShifted = isShiftedUp(
                rect, caret: caret, length: length, previousCharacterIsNewline: previousCharacterIsNewline, bounds: bounds)
            let line = isShifted ? rect.offsetBy(dx: 0, dy: rect.height) : rect
            return CaretAnchor(atX: line.minX, line: line, source: .exact)
        }
        if caret > 0, !previousCharacterIsNewline, let rect = bounds((caret - 1)..<caret),
           isPlausible(rect, shape: previousCharacterIsTab ? .tab : .character) {
            return CaretAnchor(atX: rect.maxX, line: rect, source: .previousCharacter)
        }
        if caret < length, let rect = bounds(caret..<(caret + 1)), isPlausible(rect, shape: nextCharacterIsTab ? .tab : .character) {
            return CaretAnchor(atX: rect.minX, line: rect, source: .nextCharacter)
        }
        return nil
    }

    /// A caret from the bounds of its whole line.
    ///
    /// - Parameters:
    ///   - widthBeforeCaret: Measured width of the line's text before the caret, when known. The caret is
    ///     put that far from the line start, never past the line's end (lines can be reported container-wide,
    ///     and the measuring font is not the app's).
    ///   - caretAtLineEnd: Without a measurement, the caret goes to the end of the line when true, else its start.
    func lineAnchor(lineRect: CGRect, widthBeforeCaret: CGFloat?, caretAtLineEnd: Bool) -> CaretAnchor? {
        guard isPlausible(lineRect, shape: .line) else { return nil }
        let x: CGFloat
        if let widthBeforeCaret, widthBeforeCaret.isFinite {
            x = min(lineRect.minX + max(widthBeforeCaret, 0), lineRect.maxX)
        } else {
            x = caretAtLineEnd ? lineRect.maxX : lineRect.minX
        }
        return CaretAnchor(atX: x, line: lineRect, source: .line)
    }

    /// The whole frame of a small field (at most `maxElementFrameLines` lines of `lineHeight`), as the anchor
    /// of last resort. nil for large canvases: anchoring to a page corner would put the suggestion far from the text.
    func elementAnchor(lineHeight: CGFloat) -> CaretAnchor? {
        guard let field = fieldFrame, Self.isFinite(field), field.width > 0,
              field.height >= Self.lineHeightRange.lowerBound,
              field.height <= max(lineHeight, 1) * Self.maxElementFrameLines,
              field.origin != .zero,
              isOnScreen(field)
        else { return nil }
        return CaretAnchor(rect: CGRect(x: field.minX, y: field.minY, width: 1, height: field.height), source: .elementFrame)
    }

    /// True when `rect` can be a caret, character or line of the field.
    func isPlausible(_ rect: CGRect, shape: Shape = .line) -> Bool {
        // `size`, not `width`/`height`: those are standardized and would hide a negative size.
        guard Self.isFinite(rect), rect.size.width >= 0, rect.size.height >= 0,
              Self.lineHeightRange.contains(rect.height)
        else { return false }
        // (0, 0) is what several apps answer when they have no answer.
        guard rect.origin != .zero else { return false }
        switch shape {
        case .caret:
            guard rect.width <= Self.maxCaretWidth else { return false }
        case .character:
            guard rect.width <= max(rect.height * Self.maxCharacterWidthPerHeight, Self.maxCaretWidth) else { return false }
        case .tab:
            break
        case .line:
            guard rect.height <= maxLineHeight else { return false }
        }
        guard isOnScreen(rect) else { return false }
        if let fieldFrame, fieldFrame.width > 0, fieldFrame.height > 0 {
            // The element answering with its own frame is not a caret or a line.
            if Self.isSameRect(rect, fieldFrame) { return false }
            let probe = CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 1), height: rect.height)
            return fieldFrame.insetBy(dx: -Self.fieldSlack, dy: -Self.fieldSlack).intersects(probe)
        }
        return true
    }

    /// The tallest box accepted as one line: from a caret seen in this field when there is one (zoom included),
    /// else from the font size, else a fixed limit.
    var maxLineHeight: CGFloat {
        if let referenceLineHeight, referenceLineHeight.isFinite, referenceLineHeight > 0 {
            return referenceLineHeight * Self.maxLineHeightPerReference
        }
        if let fontSize, fontSize >= 8 {
            return fontSize * Self.maxLineHeightPerFontSize
        }
        return Self.maxUnknownFontLineHeight
    }

    // MARK: Private

    /// True when the app reports the empty range at the caret exactly one box height above its line, as the standard
    /// AppKit text fields do on macOS 27.3 (x and height are right, and so are the boxes of characters).
    /// Told from the answers, not from the macOS version: the box then ends where a character on the caret's line
    /// begins. One extra probe for a healthy caret inside a line.
    private func isShiftedUp(
        _ rect: CGRect,
        caret: Int,
        length: Int,
        previousCharacterIsNewline: Bool,
        bounds: (Range<Int>) -> CGRect?
    ) -> Bool {
        func isRightAbove(_ character: CGRect, _ caretRect: CGRect) -> Bool {
            abs(caretRect.maxY - character.minY) <= Self.shiftTolerance
        }
        guard length > 0 else {
            // No character to compare with: a caret sticking out at the field's top that fits one box further down.
            guard let fieldFrame, fieldFrame.height > 0 else { return false }
            return rect.minY < fieldFrame.minY - Self.shiftTolerance
                && rect.maxY + rect.height <= fieldFrame.maxY + Self.shiftTolerance
        }
        if caret > 0, previousCharacterIsNewline {
            // The line break is on the line above, so ask about the caret in front of it instead.
            guard let newline = bounds((caret - 1)..<caret), let before = bounds((caret - 1)..<(caret - 1)) else { return false }
            return isRightAbove(newline, before)
        }
        if caret > 0, let previous = bounds((caret - 1)..<caret) {
            if isRightAbove(previous, rect) { return true }
            // At the character's edge and on its line: healthy.
            if abs(rect.minX - previous.maxX) <= Self.shiftTolerance { return false }
        }
        // At the start of a wrapped line only the next character is on the caret's line. A healthy caret at the end of
        // the line above is right above that character too, but not at its edge.
        guard caret < length, let next = bounds(caret..<(caret + 1)), isRightAbove(next, rect) else { return false }
        return min(abs(rect.minX - next.minX), abs(rect.minX - next.maxX)) <= Self.shiftTolerance
    }

    private func isOnScreen(_ rect: CGRect) -> Bool {
        // Zero-width rects never "intersect" anything, so test a 1 pt wide version.
        let probe = CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 1), height: rect.height)
        return screens.contains { $0.intersects(probe) }
    }

    private static func isFinite(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite
    }

    private static func isSameRect(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5
            && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }
}
