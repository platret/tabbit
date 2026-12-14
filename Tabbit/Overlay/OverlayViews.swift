import SwiftUI

/// Everything the suggestion panel draws. Value type, so re-rendering is a cheap `rootView` swap.
struct OverlayContent: Equatable {
    enum Line: Equatable {
        /// Completion text to show after the caret.
        case ghost(String)
        /// Letter-by-letter correction of the word before the caret.
        case typo([DiffSegment])

        var isTypo: Bool {
            if case .typo = self { return true }
            return false
        }
    }

    var line: Line
    var textWidth: CGFloat
    var metrics: OverlayMetrics
    var scheme: OverlayScheme
    var style: OverlayPlacement.Style
    /// In the pill: the part of the current word already typed, drawn in ink before a completion.
    var typedPrefix: String = ""

    static let empty = OverlayContent(
        line: .ghost(""),
        textWidth: 0,
        metrics: OverlayMetrics(fontSize: 13, caretHeight: 17),
        scheme: .dark,
        style: .inline
    )
}

/// Root view of the suggestion panel: the inline line, or the floating pill.
struct OverlayContentView: View {
    let content: OverlayContent

    var body: some View {
        let palette = palette
        let metrics = content.metrics
        switch content.style {
        case .inline:
            row(palette)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        case .bubble:
            let size = metrics.bubbleSize(textWidth: content.textWidth)
            row(palette)
                .padding(.horizontal, metrics.bubbleHorizontalPadding)
                .frame(width: size.width, height: size.height, alignment: .leading)
                .background(
                    Capsule(style: .continuous)
                        .fill(palette.bubbleFill)
                        .shadow(color: palette.bubbleContactShadow, radius: 1, x: 0, y: 0.5)
                        .shadow(color: palette.bubbleShadow, radius: 6, x: 0, y: 3)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(palette.bubbleBorder, lineWidth: 0.5)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(palette.bubbleOuterRing, lineWidth: 0.5)
                        .padding(-0.25)
                )
                // The panel is larger than the pill so the shadow has room.
                .padding(metrics.bubbleShadowMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The scheme's colours; inside the pill the grey text is a little darker, as the pill's fill backs it.
    private var palette: OverlayPalette {
        var palette = OverlayPalette(content.scheme)
        if content.style == .bubble {
            palette.ghost = palette.bubbleGhost
        }
        return palette
    }

    private func row(_ palette: OverlayPalette) -> some View {
        HStack(spacing: content.metrics.chipGap) {
            lineText(palette)
                .font(Font(content.metrics.font as CTFont))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: content.textWidth, alignment: .leading)
            TabKeycap(metrics: content.metrics, color: palette.ghost)
                .offset(y: content.metrics.chipVerticalOffset)
        }
    }

    private func lineText(_ palette: OverlayPalette) -> Text {
        switch content.line {
        case .ghost(let text):
            guard !content.typedPrefix.isEmpty else {
                return Text(verbatim: text).foregroundStyle(palette.ghost)
            }
            var typed = AttributedString(content.typedPrefix)
            typed.foregroundColor = palette.ink
            var rest = AttributedString(text)
            rest.foregroundColor = palette.ghost
            return Text(typed + rest)
        case .typo(let segments):
            return Text(TypoDiffText.attributed(segments, palette: palette, inPill: content.style == .bubble))
        }
    }
}

/// Styles a typo diff: removed letters struck through, added letters in green, the rest in ghost grey.
///
/// In the pill the corrected word reads as the answer: unchanged letters in ink and added ones in green,
/// underlined so the change does not rest on colour alone (the pill leaves removed letters out).
enum TypoDiffText {
    static func attributed(_ segments: [DiffSegment], palette: OverlayPalette, inPill: Bool = false) -> AttributedString {
        var result = AttributedString()
        for segment in segments {
            var run = AttributedString(segment.text)
            switch segment.kind {
            case .unchanged:
                run.foregroundColor = inPill ? palette.ink : palette.ghost
            case .removed:
                run.foregroundColor = palette.removed
                run[AttributeScopes.SwiftUIAttributes.StrikethroughStyleAttribute.self] =
                    Text.LineStyle(pattern: .solid, color: palette.removed)
            case .added:
                run.foregroundColor = palette.added
                if inPill {
                    run[AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] =
                        Text.LineStyle(pattern: .solid, color: palette.added)
                }
            }
            result += run
        }
        return result
    }
}

/// The ⇥ keycap that tells the user Tab accepts.
struct TabKeycap: View {
    let metrics: OverlayMetrics
    let color: Color

    var body: some View {
        let key = RoundedRectangle(cornerRadius: metrics.chipCornerRadius, style: .continuous)
        Image(systemName: "arrow.right.to.line")
            .font(.system(size: metrics.chipGlyphSize, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: metrics.chipWidth, height: metrics.chipHeight)
            // In the pill: a lightly filled key with a softer outline, so the glyph reads first.
            .background(key.fill(metrics.isPill ? color.opacity(0.08) : .clear))
            .overlay(key.strokeBorder(metrics.isPill ? color.opacity(0.6) : color, lineWidth: 1))
            .accessibilityLabel("Tab")
    }
}

/// The mascot shown at the start of the caret line while a suggestion is up.
struct OverlayMascotBadge: View {
    let size: CGFloat
    /// False while the panel is hidden: a still drawing instead of a live bunny, so nothing ticks off screen.
    var isLive = true

    var body: some View {
        if isLive {
            ClappingMascot(size: size)
        } else {
            BunnyPoseView(pose: .rest, size: size, style: .standing)
        }
    }
}

// MARK: - Previews

private struct OverlayPreviewField: View {
    let scheme: OverlayScheme
    let typed: String
    let content: OverlayContent

    var body: some View {
        let metrics = content.metrics
        HStack(spacing: metrics.badgeGap) {
            OverlayMascotBadge(size: metrics.badgeSize)
            HStack(spacing: 0) {
                Text(verbatim: typed)
                    .font(Font(metrics.font as CTFont))
                    .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                OverlayContentView(content: content)
                    .fixedSize()
            }
        }
        .padding(16)
        .frame(width: 420, alignment: .leading)
        .background(scheme == .dark ? Color(white: 0.19) : Color(white: 0.97))
    }
}

private func previewContent(_ line: OverlayContent.Line, scheme: OverlayScheme, style: OverlayPlacement.Style,
                            typedPrefix: String = "") -> OverlayContent {
    let metrics = OverlayMetrics(fontSize: 15, caretHeight: 19)
    let text: String
    switch line {
    case .ghost(let ghost): text = typedPrefix + ghost
    case .typo(let segments): text = segments.map(\.text).joined()
    }
    return OverlayContent(
        line: line,
        textWidth: TextMeasurer.width(of: text, font: metrics.font),
        metrics: metrics,
        scheme: scheme,
        style: style,
        typedPrefix: typedPrefix
    )
}

#Preview("Ghost line – dark") {
    OverlayPreviewField(scheme: .dark, typed: "My na",
                        content: previewContent(.ghost("me is Alex."), scheme: .dark, style: .inline))
}

#Preview("Ghost line – light") {
    OverlayPreviewField(scheme: .light, typed: "My na",
                        content: previewContent(.ghost("me is Alex."), scheme: .light, style: .inline))
}

#Preview("Bubble – dark") {
    OverlayContentView(content: previewContent(.ghost(" for the late reply"), scheme: .dark, style: .bubble,
                                               typedPrefix: "Sorry"))
        .fixedSize()
        .background(Color(white: 0.19))
}

#Preview("Bubble – light") {
    OverlayContentView(content: previewContent(.ghost(" for the late reply"), scheme: .light, style: .bubble,
                                               typedPrefix: "Sorry"))
        .fixedSize()
        .background(Color(white: 0.97))
}

#Preview("Typo diff – dark") {
    OverlayPreviewField(scheme: .dark, typed: "I will recieve ",
                        content: previewContent(.typo(CharacterDiff.segments(from: "recieve", to: "receive")),
                                                scheme: .dark, style: .inline))
}

#Preview("Typo diff – light") {
    OverlayPreviewField(scheme: .light, typed: "I will recieve ",
                        content: previewContent(.typo(CharacterDiff.segments(from: "recieve", to: "receive")),
                                                scheme: .light, style: .inline))
}
