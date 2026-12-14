import XCTest
@testable import Tabbit

final class OverlayLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let metrics = OverlayMetrics(fontSize: 13, caretHeight: 17)
    /// Caret at the end of "My na" in a field running from x 50 to 450.
    private let caret = CGRect(x: 100, y: 500, width: 1, height: 17)
    private let field = CGRect(x: 50, y: 490, width: 400, height: 37)

    // MARK: Metrics

    func testMetricsUseReportedFontSize() {
        XCTAssertEqual(metrics.fontSize, 13)
        XCTAssertEqual(metrics.lineHeight, 17)
        XCTAssertEqual(metrics.badgeSize, 17 * 1.15, accuracy: 0.001)
    }

    func testMetricsGuessFontSizeFromCaretAndClamp() {
        XCTAssertEqual(OverlayMetrics(fontSize: nil, caretHeight: 20).fontSize, 15.6, accuracy: 0.001)
        XCTAssertEqual(OverlayMetrics(fontSize: 0, caretHeight: 20).fontSize, 15.6, accuracy: 0.001)
        XCTAssertEqual(OverlayMetrics(fontSize: 2, caretHeight: 4).fontSize, 9)
        XCTAssertEqual(OverlayMetrics(fontSize: 90, caretHeight: 100).fontSize, 40)
    }

    func testBadgeSizeIsClamped() {
        XCTAssertEqual(OverlayMetrics(fontSize: 9, caretHeight: 8).badgeSize, 16)
        XCTAssertEqual(OverlayMetrics(fontSize: 30, caretHeight: 40).badgeSize, 26)
    }

    // MARK: Screens

    func testScreenFrameContainingPoint() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(OverlayLayout.screenFrame(for: CGPoint(x: -10, y: 10), in: [screen, left]), left)
        XCTAssertEqual(OverlayLayout.screenFrame(for: CGPoint(x: 10, y: 10), in: [screen, left]), screen)
    }

    func testScreenFrameFallsBackToNearest() {
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(OverlayLayout.screenFrame(for: CGPoint(x: 3000, y: 1100), in: [screen, right]), right)
        XCTAssertNil(OverlayLayout.screenFrame(for: .zero, in: []))
    }

    func testClampKeepsInsideRectsAndShiftsOutsideOnes() {
        let inside = CGRect(x: 10, y: 10, width: 50, height: 20)
        XCTAssertEqual(OverlayLayout.clamp(inside, to: screen), inside)
        XCTAssertEqual(OverlayLayout.clamp(CGRect(x: 1420, y: -5, width: 50, height: 20), to: screen),
                       CGRect(x: 1390, y: 0, width: 50, height: 20))
        XCTAssertEqual(OverlayLayout.clamp(CGRect(x: -30, y: 895, width: 50, height: 20), to: screen),
                       CGRect(x: 0, y: 880, width: 50, height: 20))
        XCTAssertEqual(OverlayLayout.clamp(CGRect(x: 100, y: 0, width: 2000, height: 20), to: screen).minX, 0)
    }

    // MARK: Inline

    func testInlineStartsAtCaretAndCentresOnLine() {
        let placement = layout(textWidth: 120)
        XCTAssertEqual(placement.style, .inline)
        XCTAssertEqual(placement.textWidth, 120)
        XCTAssertEqual(placement.frame.minX, caret.minX)
        XCTAssertEqual(placement.frame.midY, caret.midY, accuracy: 0.001)
        XCTAssertEqual(placement.frame.width, 120 + metrics.chipGap + metrics.chipWidth)
        XCTAssertGreaterThanOrEqual(placement.frame.height, caret.height)
    }

    func testInlineTextIsClippedToFieldEdge() {
        let placement = layout(textWidth: 600)
        XCTAssertEqual(placement.style, .inline)
        XCTAssertEqual(placement.frame.maxX, field.maxX - OverlayLayout.edgeInset, accuracy: 0.001)
        XCTAssertEqual(placement.textWidth, field.maxX - OverlayLayout.edgeInset - caret.minX
                       - metrics.chipGap - metrics.chipWidth, accuracy: 0.001)
    }

    func testInlineWithoutFieldIsClippedToScreen() {
        let nearRight = CGRect(x: 1300, y: 500, width: 1, height: 17)
        let placement = OverlayLayout.placement(caret: nearRight, field: nil, screen: screen, textWidth: 90,
                                                caretAtLineEnd: true, metrics: metrics)
        XCTAssertEqual(placement.style, .inline)
        XCTAssertLessThanOrEqual(placement.frame.maxX, screen.maxX - OverlayLayout.edgeInset + 0.001)
    }

    func testTooLittleRoomMovesToBubble() {
        let narrowField = CGRect(x: 50, y: 490, width: 80, height: 37)
        let placement = OverlayLayout.placement(caret: caret, field: narrowField, screen: screen, textWidth: 200,
                                                caretAtLineEnd: true, metrics: metrics)
        XCTAssertEqual(placement.style, .bubble)
        XCTAssertEqual(placement.textWidth, 200)
    }

    func testShortTextThatFitsStaysInlineInTightSpace() {
        let tightField = CGRect(x: 50, y: 490, width: 95, height: 37)
        let placement = OverlayLayout.placement(caret: caret, field: tightField, screen: screen, textWidth: 10,
                                                caretAtLineEnd: true, metrics: metrics)
        XCTAssertEqual(placement.style, .inline)
        XCTAssertEqual(placement.textWidth, 10)
    }

    // MARK: Bubble

    func testMidLineUsesBubbleUnderTheLine() {
        let placement = layout(textWidth: 120, caretAtLineEnd: false)
        XCTAssertEqual(placement.style, .bubble)
        XCTAssertEqual(placement.frame.maxY, caret.minY - metrics.bubbleOffset, accuracy: 0.001)
        XCTAssertEqual(placement.frame.minX, caret.minX - metrics.bubbleHorizontalPadding, accuracy: 0.001)
        XCTAssertEqual(placement.frame.width,
                       120 + metrics.chipGap + metrics.chipWidth + 2 * metrics.bubbleHorizontalPadding, accuracy: 0.001)
        XCTAssertEqual(placement.frame.height, metrics.rowHeight + 2 * metrics.bubbleVerticalPadding, accuracy: 0.001)
    }

    func testBubbleFlipsAboveNearScreenBottom() {
        let lowCaret = CGRect(x: 100, y: 6, width: 1, height: 17)
        let placement = OverlayLayout.placement(caret: lowCaret, field: nil, screen: screen, textWidth: 80,
                                                caretAtLineEnd: false, metrics: metrics)
        XCTAssertEqual(placement.frame.minY, lowCaret.maxY + metrics.bubbleOffset, accuracy: 0.001)
    }

    func testBubbleWidthIsCappedAndStaysOnScreen() {
        let rightCaret = CGRect(x: 1400, y: 500, width: 1, height: 17)
        let placement = OverlayLayout.placement(caret: rightCaret, field: nil, screen: screen, textWidth: 2000,
                                                caretAtLineEnd: false, metrics: metrics)
        XCTAssertEqual(placement.textWidth, metrics.bubbleMaxTextWidth)
        XCTAssertTrue(screen.contains(placement.frame))
    }

    // MARK: Badge

    func testBadgeSitsLeftOfLineStartCentredOnCaret() {
        let frame = OverlayLayout.badgeFrame(caret: caret, field: field, lineWidthBeforeCaret: 30,
                                             screen: screen, metrics: metrics)
        XCTAssertEqual(frame.maxX, caret.minX - 30 - metrics.badgeGap, accuracy: 0.001)
        XCTAssertEqual(frame.midY, caret.midY, accuracy: 0.001)
        XCTAssertEqual(frame.width, metrics.badgeSize)
        XCTAssertEqual(frame.height, metrics.badgeSize)
    }

    func testBadgeNeverMovesLeftOfTheField() {
        let frame = OverlayLayout.badgeFrame(caret: caret, field: field, lineWidthBeforeCaret: 900,
                                             screen: screen, metrics: metrics)
        XCTAssertEqual(frame.maxX, field.minX - metrics.badgeGap, accuracy: 0.001)
    }

    func testBadgeWithoutFieldUsesMeasuredLine() {
        let frame = OverlayLayout.badgeFrame(caret: caret, field: nil, lineWidthBeforeCaret: 40,
                                             screen: screen, metrics: metrics)
        XCTAssertEqual(frame.maxX, caret.minX - 40 - metrics.badgeGap, accuracy: 0.001)
    }

    func testBadgeIsClampedToScreen() {
        let edgeCaret = CGRect(x: 3, y: 500, width: 1, height: 17)
        let frame = OverlayLayout.badgeFrame(caret: edgeCaret, field: nil, lineWidthBeforeCaret: 0,
                                             screen: screen, metrics: metrics)
        XCTAssertEqual(frame.minX, screen.minX)
    }

    // MARK: Helpers

    private func layout(textWidth: CGFloat, caretAtLineEnd: Bool = true) -> OverlayPlacement {
        OverlayLayout.placement(caret: caret, field: field, screen: screen, textWidth: textWidth,
                                caretAtLineEnd: caretAtLineEnd, metrics: metrics)
    }
}
