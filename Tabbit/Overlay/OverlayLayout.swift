import CoreGraphics

/// Where the suggestion goes: on the caret line, or in a bubble under it.
struct OverlayPlacement: Equatable {
    enum Style: Equatable {
        /// Drawn on the caret line, text starting at the caret.
        case inline
        /// Drawn in a floating pill under (or above) the caret line, so it covers no existing text.
        case bubble
    }

    var style: Style
    /// Frame of the inline line or of the pill, AppKit global coordinates (bottom-left origin).
    /// The pill's panel is larger by `OverlayMetrics.bubbleShadowMargin` on every side.
    var frame: CGRect
    /// Width available to the suggestion text; less than its natural width when it is truncated.
    var textWidth: CGFloat
}

/// Pure geometry for the overlay. Every rect is in AppKit global coordinates (bottom-left origin, y up).
enum OverlayLayout {
    /// Keeps the overlay this far from the field's right edge.
    static let edgeInset: CGFloat = 4

    /// The screen that shows `point`, or the nearest one when the point is between screens.
    static func screenFrame(for point: CGPoint, in screens: [CGRect]) -> CGRect? {
        if let containing = screens.first(where: { $0.contains(point) }) {
            return containing
        }
        return screens.min { distance(from: point, to: $0) < distance(from: point, to: $1) }
    }

    /// Moves `rect` the least amount needed to lie inside `bounds`; a rect larger than `bounds`
    /// is pinned to its leading / bottom edge.
    static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        var result = rect
        result.origin.x = max(bounds.minX, min(rect.minX, bounds.maxX - rect.width))
        result.origin.y = max(bounds.minY, min(rect.minY, bounds.maxY - rect.height))
        return result
    }

    /// Frame for the suggestion text and Tab chip, for an exact caret.
    ///
    /// At the end of a line the text starts exactly at the caret and is clipped to the field's right edge.
    /// It moves into a bubble when the caret is mid-line, or when too little room is left to show a useful part.
    static func placement(
        caret: CGRect,
        field: CGRect?,
        screen: CGRect,
        textWidth: CGFloat,
        caretAtLineEnd: Bool,
        metrics: OverlayMetrics
    ) -> OverlayPlacement {
        if caretAtLineEnd, let inline = inlinePlacement(caret: caret, field: field, screen: screen,
                                                         textWidth: textWidth, metrics: metrics) {
            return inline
        }
        return bubblePlacement(anchor: caret, textStartX: caret.minX, screen: screen, textWidth: textWidth, metrics: metrics)
    }

    // MARK: Style rules

    /// Grey text may be drawn on the caret line only when the caret is known exactly, the user has not asked
    /// for the bubble everywhere, and the app does not draw its own text canvas. (It also needs the caret at the
    /// end of a line with room left; `placement` checks that.)
    ///
    /// - Parameter previousStyle: The style already on screen in the same field, if any. It is kept: a pill
    ///   stays a pill, and inline text stays inline at a last-known estimate (one keystroke whose exact caret
    ///   the app missed), so the overlay does not flicker between the two.
    /// - Parameter fieldIsEmpty: Nothing before or after the caret (an About me offer in an empty form field).
    ///   Always the pill: the field draws its own placeholder exactly where inline grey text would go.
    static func allowsInline(
        source: CaretSource,
        bundleID: String,
        style: SuggestionStyle,
        previousStyle: OverlayPlacement.Style? = nil,
        fieldIsEmpty: Bool = false
    ) -> Bool {
        guard style == .automatic, !fieldIsEmpty, !AppCatalog.prefersFloatingSuggestions(bundleID) else { return false }
        switch previousStyle {
        case .bubble?: return false
        case .inline?: return source.isPrecise || source == .lastKnown
        case nil: return source.isPrecise
        }
    }

    /// The mascot sits at the start of the caret line next to inline text. The pill explains itself with its
    /// Tab keycap, and a second floating object would only compete with it.
    static func showsBadge(style: OverlayPlacement.Style) -> Bool {
        style == .inline
    }

    /// Where the pill's text starts: under the start of the word being typed (the pill repeats that word),
    /// never left of the field. A field-frame anchor has no caret, so the text starts at the field's edge.
    ///
    /// - Parameter wordWidth: Width of the word's typed part before the caret, measured in the field's font.
    static func bubbleTextStartX(caret: CGRect, source: CaretSource, wordWidth: CGFloat, field: CGRect?) -> CGFloat {
        guard source != .elementFrame else { return caret.minX }
        let start = caret.minX - max(wordWidth, 0)
        guard let field else { return start }
        return min(max(start, field.minX), caret.minX)
    }

    /// The floating pill for any anchor, its text starting under the word being typed (see `bubbleTextStartX`).
    ///
    /// - Parameters:
    ///   - alignedWidth: Width, in the field's font, of the text before the caret the pill's text starts under.
    ///   - textWidth: Natural width of the pill's text (typed prefix and suggestion) in the pill's font.
    static func pillPlacement(
        anchor: CGRect,
        source: CaretSource,
        field: CGRect?,
        screen: CGRect,
        alignedWidth: CGFloat,
        textWidth: CGFloat,
        metrics: OverlayMetrics
    ) -> OverlayPlacement {
        let textStartX = bubbleTextStartX(caret: anchor, source: source, wordWidth: alignedWidth, field: field)
        return bubblePlacement(anchor: anchor, textStartX: textStartX, screen: screen, textWidth: textWidth, metrics: metrics)
    }

    /// The pill's panel: the pill plus room for its shadow on every side.
    static func pillPanelFrame(_ pill: CGRect, metrics: OverlayMetrics) -> CGRect {
        pill.insetBy(dx: -metrics.bubbleShadowMargin, dy: -metrics.bubbleShadowMargin)
    }

    /// Frame of the mascot badge: just left of where the caret line's text begins, vertically centred on
    /// the caret, so it sits over the field's own leading icon.
    ///
    /// - Parameter lineWidthBeforeCaret: Measured width of the current line's text before the caret.
    ///   The line start is estimated from it and never placed left of the field (soft-wrapped lines
    ///   measure wider than they are drawn).
    static func badgeFrame(
        caret: CGRect,
        field: CGRect?,
        lineWidthBeforeCaret: CGFloat,
        screen: CGRect,
        metrics: OverlayMetrics
    ) -> CGRect {
        var textStart = caret.minX - max(lineWidthBeforeCaret, 0)
        if let field {
            textStart = max(textStart, field.minX)
        }
        textStart = min(textStart, caret.minX)

        let size = metrics.badgeSize
        let frame = CGRect(x: textStart - metrics.badgeGap - size, y: caret.midY - size / 2, width: size, height: size)
        return clamp(frame, to: screen)
    }

    // MARK: Placements

    /// The line drawn at the caret, or nil when too little room is left before the field's (or screen's) right edge.
    static func inlinePlacement(
        caret: CGRect,
        field: CGRect?,
        screen: CGRect,
        textWidth: CGFloat,
        metrics: OverlayMetrics
    ) -> OverlayPlacement? {
        let rightLimit = min(field?.maxX ?? screen.maxX, screen.maxX) - edgeInset
        let available = rightLimit - caret.minX
        let fittedTextWidth = min(textWidth, available - metrics.chipGap - metrics.chipWidth)
        guard fittedTextWidth >= min(textWidth, metrics.minInlineTextWidth) else { return nil }

        let height = max(caret.height, metrics.rowHeight)
        let frame = CGRect(
            x: caret.minX,
            y: caret.midY - height / 2,
            width: metrics.lineWidth(textWidth: fittedTextWidth),
            height: height
        )
        return OverlayPlacement(style: .inline, frame: clamp(frame, to: screen), textWidth: fittedTextWidth)
    }

    /// The floating pill: just under the anchor's line, its text starting at `textStartX`; above the line
    /// when there is no room below; always inside the screen.
    static func bubblePlacement(
        anchor: CGRect,
        textStartX: CGFloat,
        screen: CGRect,
        textWidth: CGFloat,
        metrics: OverlayMetrics
    ) -> OverlayPlacement {
        let padding = metrics.bubbleHorizontalPadding
        let maxTextWidth = bubbleMaxTextWidth(screen: screen, metrics: metrics)
        let fittedTextWidth = max(0, min(textWidth, maxTextWidth))
        let size = metrics.bubbleSize(textWidth: fittedTextWidth)

        var origin = CGPoint(x: textStartX - padding, y: anchor.minY - metrics.bubbleOffset - size.height)
        if origin.y < screen.minY {
            origin.y = anchor.maxY + metrics.bubbleOffset
        }
        let frame = clamp(CGRect(origin: origin, size: size), to: screen)
        return OverlayPlacement(style: .bubble, frame: frame, textWidth: fittedTextWidth)
    }

    /// Widest the pill's text may be on `screen`.
    static func bubbleMaxTextWidth(screen: CGRect, metrics: OverlayMetrics) -> CGFloat {
        min(metrics.bubbleMaxTextWidth,
            screen.width - 2 * metrics.bubbleHorizontalPadding - metrics.chipGap - metrics.chipWidth)
    }

    // MARK: Private

    private static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}
