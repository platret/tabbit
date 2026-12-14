import CoreGraphics

/// Positions a floating window next to an anchor rect (the selection or caret), kept on screen.
/// AppKit coordinates (y grows up). Pure, so it is unit-tested.
enum RewritePlacement {
    enum Side: Equatable { case below, above }

    static let screenMargin: CGFloat = 8

    /// Below the anchor when the tallest expected window fits there or there is more room below than above.
    static func side(forHeight expectedHeight: CGFloat, anchor: CGRect, visible: CGRect, gap: CGFloat) -> Side {
        let roomBelow = anchor.minY - gap - visible.minY
        let roomAbove = visible.maxY - (anchor.maxY + gap)
        return roomBelow >= expectedHeight || roomBelow >= roomAbove ? .below : .above
    }

    /// The window frame for `size` on `side` of `anchor`. The edge facing the anchor stays put as the
    /// window grows, and the frame is clamped into `visible`.
    static func frame(size: CGSize, anchor: CGRect, side: Side, visible: CGRect, gap: CGFloat, leadingInset: CGFloat = 0) -> CGRect {
        let x = clamp(anchor.minX - leadingInset, min: visible.minX + screenMargin, max: visible.maxX - screenMargin - size.width)
        let y: CGFloat
        switch side {
        case .below: y = anchor.minY - gap - size.height
        case .above: y = anchor.maxY + gap
        }
        let clampedY = clamp(y, min: visible.minY + screenMargin, max: visible.maxY - screenMargin - size.height)
        return CGRect(origin: CGPoint(x: x, y: clampedY), size: size)
    }

    /// A small window centred horizontally on `anchor`, just above it (or below when there is no room above).
    static func centeredFrame(size: CGSize, anchor: CGRect, preferred: Side, visible: CGRect, gap: CGFloat) -> CGRect {
        var side = preferred
        if side == .above, anchor.maxY + gap + size.height > visible.maxY - screenMargin { side = .below }
        if side == .below, anchor.minY - gap - size.height < visible.minY + screenMargin { side = .above }
        let centered = CGRect(x: anchor.midX - size.width / 2, y: anchor.minY, width: 0, height: anchor.height)
        return frame(size: size, anchor: centered, side: side, visible: visible, gap: gap)
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        guard upper >= lower else { return lower }
        return Swift.min(Swift.max(value, lower), upper)
    }
}
