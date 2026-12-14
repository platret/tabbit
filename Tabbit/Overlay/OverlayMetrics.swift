import AppKit

/// Sizes derived from the field's font and line height. Layout and views both read from here,
/// so the panel frames always match what SwiftUI draws.
struct OverlayMetrics: Equatable {
    let fontSize: CGFloat
    let lineHeight: CGFloat
    /// Metrics of the floating pill (see `pill`): a slimmer, filled Tab keycap.
    let isPill: Bool

    /// - Parameters:
    ///   - fontSize: The field's font size, when Accessibility reports it.
    ///   - caretHeight: Height of the caret rect, used as the line height and to guess the font size.
    init(fontSize: CGFloat?, caretHeight: CGFloat) {
        self.init(fontSize: fontSize, caretHeight: caretHeight, isPill: false)
    }

    private init(fontSize: CGFloat?, caretHeight: CGFloat, isPill: Bool) {
        lineHeight = max(caretHeight, 1)
        let size = fontSize.flatMap { $0 > 0 ? $0 : nil } ?? caretHeight * 0.78
        self.fontSize = min(max(size, 9), 40)
        self.isPill = isPill
    }

    var font: NSFont { NSFont.systemFont(ofSize: fontSize) }

    /// Height of one line of the overlay font, rounded up to whole points.
    var textLineHeight: CGFloat {
        let font = font
        return ceil(font.ascender - font.descender + font.leading)
    }

    // MARK: Mascot badge

    var badgeSize: CGFloat { min(max(lineHeight * 1.15, 16), 26) }
    /// Space between the badge and the first letter of the line.
    var badgeGap: CGFloat { max(4, (fontSize * 0.35).rounded()) }

    // MARK: Tab keycap chip

    var chipHeight: CGFloat { max(12, (fontSize * 0.95).rounded()) }
    /// In the pill the keycap is narrower with a larger glyph, so the glyph outweighs its outline like a real key.
    var chipWidth: CGFloat { max(isPill ? 16 : 18, (fontSize * (isPill ? 1.3 : 1.55)).rounded()) }
    var chipGlyphSize: CGFloat { fontSize * (isPill ? 0.68 : 0.6) }
    var chipCornerRadius: CGFloat { isPill ? 3.5 : 4 }
    /// Nudges the pill's keycap onto the centre of the capital letters (SwiftUI centres it on the line box).
    var chipVerticalOffset: CGFloat { isPill ? 0.5 : 0 }
    /// Space between the suggestion text and the chip.
    var chipGap: CGFloat { max(4, (fontSize * 0.5).rounded()) }

    /// Width of the suggestion text plus the chip that follows it.
    func lineWidth(textWidth: CGFloat) -> CGFloat {
        textWidth + chipGap + chipWidth
    }

    /// Height of a row holding the suggestion text and the chip.
    var rowHeight: CGFloat { max(textLineHeight, chipHeight + 2) }

    // MARK: Bubble (the floating pill)

    /// Font sizes the pill uses: it floats, so it need not match the field's font, only be comfortable to read.
    static let pillFontSizeRange: ClosedRange<CGFloat> = 12...17

    /// The same metrics with the font size brought into `pillFontSizeRange`, for the pill.
    var pill: OverlayMetrics {
        OverlayMetrics(fontSize: min(max(fontSize, Self.pillFontSizeRange.lowerBound), Self.pillFontSizeRange.upperBound),
                       caretHeight: lineHeight, isPill: true)
    }

    var bubbleHorizontalPadding: CGFloat { 11 }
    var bubbleVerticalPadding: CGFloat { 5 }
    /// Gap between the caret line and the pill.
    var bubbleOffset: CGFloat { 5 }
    /// Widest the pill's text gets: wide enough for a phrase, narrow enough not to cover a column of text.
    var bubbleMaxTextWidth: CGFloat { min(340, fontSize * 24) }
    /// Room around the pill inside its panel, so its soft shadow is never clipped: the wide shadow layer
    /// needs 2 x radius 6 + offset 3 = 15 pt.
    var bubbleShadowMargin: CGFloat { 16 }

    /// Size of the pill for text of `textWidth`.
    func bubbleSize(textWidth: CGFloat) -> CGSize {
        CGSize(width: lineWidth(textWidth: textWidth) + 2 * bubbleHorizontalPadding,
               height: rowHeight + 2 * bubbleVerticalPadding)
    }

    /// Narrowest truncated inline text worth showing before switching to the bubble.
    var minInlineTextWidth: CGFloat { fontSize * 3 }
}

/// Measures single-line text in the overlay font.
enum TextMeasurer {
    /// Width rounded up, plus one point so SwiftUI never truncates text that was measured to fit.
    static func width(of text: String, font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let size = (text as NSString).size(withAttributes: [.font: font])
        return ceil(size.width) + 1
    }
}
