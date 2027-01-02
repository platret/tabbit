import SwiftUI

/// Numbered words under the caret or a selected word, one per row; the number takes one.
struct ChoicesList: Equatable {
    var words: [String]
    /// The pill's metrics, so the list looks like the pill.
    var metrics: OverlayMetrics
    var scheme: OverlayScheme

    static let empty = ChoicesList(words: [], metrics: OverlayMetrics(fontSize: 13, caretHeight: 17).pill, scheme: .dark)

    static func key(_ index: Int) -> String { "\(index + 1)" }

    /// Digits of one width, so every key is as wide as the next.
    var keyFont: NSFont { .monospacedDigitSystemFont(ofSize: metrics.fontSize * 0.75, weight: .semibold) }
    var keyWidth: CGFloat { TextMeasurer.width(of: Self.key(0), font: keyFont) + 8 }
    var keyGap: CGFloat { 8 }
    var rowGap: CGFloat { 4 }
    var horizontalPadding: CGFloat { 8 }
    var verticalPadding: CGFloat { 7 }
    var wordWidth: CGFloat { words.map { TextMeasurer.width(of: $0, font: metrics.font) }.max() ?? 0 }

    var size: CGSize {
        CGSize(width: 2 * horizontalPadding + keyWidth + keyGap + wordWidth + 4,
               height: 2 * verticalPadding + CGFloat(words.count) * metrics.rowHeight + CGFloat(max(words.count - 1, 0)) * rowGap)
    }

    /// Under the caret line, and under the pill when the suggestion is in one; above them when there is no room below.
    static func frame(size: CGSize, startX: CGFloat, avoiding occupied: CGRect, screen: CGRect, metrics: OverlayMetrics) -> CGRect {
        var origin = CGPoint(x: startX, y: occupied.minY - metrics.bubbleOffset - size.height)
        if origin.y < screen.minY { origin.y = occupied.maxY + metrics.bubbleOffset }
        return OverlayLayout.clamp(CGRect(origin: origin, size: size), to: screen)
    }
}

struct ChoicesListView: View {
    let list: ChoicesList

    var body: some View {
        let palette = OverlayPalette(list.scheme)
        VStack(alignment: .leading, spacing: list.rowGap) {
            ForEach(Array(list.words.enumerated()), id: \.offset) { index, word in
                HStack(spacing: list.keyGap) {
                    key(ChoicesList.key(index), palette)
                    Text(verbatim: word)
                        .font(Font(list.metrics.font as CTFont))
                        .foregroundStyle(palette.ink)
                }
                .frame(height: list.metrics.rowHeight)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, list.horizontalPadding)
        .frame(width: list.size.width, height: list.size.height, alignment: .leading)
        .modifier(PillBackground(shape: RoundedRectangle(cornerRadius: list.metrics.wrappedBubbleCornerRadius, style: .continuous),
                                 palette: palette))
        .padding(list.metrics.bubbleShadowMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func key(_ label: String, _ palette: OverlayPalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: list.metrics.chipCornerRadius, style: .continuous)
        return Text(verbatim: label)
            .font(Font(list.keyFont as CTFont))
            .foregroundStyle(palette.bubbleGhost)
            .frame(width: list.keyWidth, height: list.metrics.chipHeight + 2)
            .background(shape.fill(palette.bubbleGhost.opacity(0.08)))
            .overlay(shape.strokeBorder(palette.bubbleGhost.opacity(0.6), lineWidth: 1))
    }
}

/// The fill, hairlines and soft shadow the pill and the word choices share.
struct PillBackground: ViewModifier {
    let shape: RoundedRectangle
    let palette: OverlayPalette

    func body(content: Content) -> some View {
        content
            .background(
                shape
                    .fill(palette.bubbleFill)
                    .shadow(color: palette.bubbleContactShadow, radius: 1, x: 0, y: 0.5)
                    .shadow(color: palette.bubbleShadow, radius: 6, x: 0, y: 3)
            )
            .overlay(shape.strokeBorder(palette.bubbleBorder, lineWidth: 0.5))
            .overlay(shape.stroke(palette.bubbleOuterRing, lineWidth: 0.5).padding(-0.25))
    }
}
