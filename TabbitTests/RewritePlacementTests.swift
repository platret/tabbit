import XCTest
@testable import Tabbit

final class RewritePlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1_440, height: 900)
    private let size = CGSize(width: 392, height: 200)

    func testPrefersBelowWhenThereIsRoom() {
        let anchor = CGRect(x: 300, y: 700, width: 120, height: 18)
        XCTAssertEqual(RewritePlacement.side(forHeight: 440, anchor: anchor, visible: screen, gap: 8), .below)
        let frame = RewritePlacement.frame(size: size, anchor: anchor, side: .below, visible: screen, gap: 8, leadingInset: 14)
        XCTAssertEqual(frame.maxY, anchor.minY - 8)
        XCTAssertEqual(frame.minX, anchor.minX - 14)
    }

    func testGoesAboveNearTheBottomOfTheScreen() {
        let anchor = CGRect(x: 300, y: 60, width: 120, height: 18)
        XCTAssertEqual(RewritePlacement.side(forHeight: 440, anchor: anchor, visible: screen, gap: 8), .above)
        let frame = RewritePlacement.frame(size: size, anchor: anchor, side: .above, visible: screen, gap: 8)
        XCTAssertEqual(frame.minY, anchor.maxY + 8)
    }

    func testGrowingKeepsTheEdgeNextToTheSelection() {
        let anchor = CGRect(x: 300, y: 700, width: 120, height: 18)
        let small = RewritePlacement.frame(size: size, anchor: anchor, side: .below, visible: screen, gap: 8)
        let tall = RewritePlacement.frame(size: CGSize(width: 392, height: 380), anchor: anchor, side: .below, visible: screen, gap: 8)
        XCTAssertEqual(small.maxY, tall.maxY)
    }

    func testClampsIntoTheVisibleFrame() {
        let nearRightEdge = CGRect(x: 1_420, y: 500, width: 10, height: 18)
        let frame = RewritePlacement.frame(size: size, anchor: nearRightEdge, side: .below, visible: screen, gap: 8)
        XCTAssertEqual(frame.maxX, screen.maxX - RewritePlacement.screenMargin)

        let tooLowAndLeft = CGRect(x: 2, y: 20, width: 10, height: 18)
        let clamped = RewritePlacement.frame(size: size, anchor: tooLowAndLeft, side: .below, visible: screen, gap: 8)
        XCTAssertEqual(clamped.minY, screen.minY + RewritePlacement.screenMargin)
        XCTAssertEqual(clamped.minX, screen.minX + RewritePlacement.screenMargin)
    }

    func testWorksOnASecondaryScreenWithAnOffsetOrigin() {
        let secondary = CGRect(x: -1_920, y: 200, width: 1_920, height: 1_080)
        let anchor = CGRect(x: -1_000, y: 900, width: 50, height: 18)
        let frame = RewritePlacement.frame(size: size, anchor: anchor, side: .below, visible: secondary, gap: 8)
        XCTAssertTrue(secondary.contains(frame))
    }

    func testCenteredFrameSitsAboveAndFlipsBelowAtTheTop() {
        let small = CGSize(width: 28, height: 28)
        let anchor = CGRect(x: 500, y: 400, width: 0, height: 16)
        let above = RewritePlacement.centeredFrame(size: small, anchor: anchor, preferred: .above, visible: screen, gap: 4)
        XCTAssertEqual(above.midX, anchor.midX)
        XCTAssertEqual(above.minY, anchor.maxY + 4)

        let atTop = CGRect(x: 500, y: 880, width: 0, height: 16)
        let flipped = RewritePlacement.centeredFrame(size: small, anchor: atTop, preferred: .above, visible: screen, gap: 4)
        XCTAssertEqual(flipped.maxY, atTop.minY - 4)
    }
}
