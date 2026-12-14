import CoreGraphics
import XCTest
@testable import Tabbit

final class ContextScreenLayoutTests: XCTestCase {
    private func line(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat = 200, height: CGFloat = 16) -> RecognizedLine {
        RecognizedLine(text: text, frame: CGRect(x: x, y: y, width: width, height: height))
    }

    func testReadingOrderIsTopToBottomThenLeftToRightWithinARow() {
        let lines = [
            line("third", x: 10, y: 140),
            line("second", x: 300, y: 102),
            line("first", x: 10, y: 100),
        ]

        XCTAssertEqual(ScreenTextLayout.readingOrder(lines).map(\.text), ["first", "second", "third"])
    }

    func testDropsTheUsersOwnTextAndSplitsAtTheCaret() {
        let field = CGRect(x: 0, y: 400, width: 600, height: 100)
        let caret = CGRect(x: 120, y: 420, width: 2, height: 16)
        let lines = [
            line("Can we move the call to Thursday?", x: 10, y: 300),
            line("Sure, Thursday works", x: 10, y: 420),  // inside the field: the draft
            line("Send", x: 10, y: 520),
            line("•", x: 10, y: 320),
        ]

        let text = ScreenTextLayout.visibleText(from: lines, fieldFrame: field, caretRect: caret)

        XCTAssertEqual(text.above, ["Can we move the call to Thursday?"])
        XCTAssertEqual(text.below, ["Send"])
    }

    func testWithoutAFieldEverythingCountsAsAbove() {
        let text = ScreenTextLayout.visibleText(from: [line("b", x: 0, y: 50), line("a", x: 0, y: 10)], fieldFrame: nil, caretRect: nil)

        XCTAssertEqual(text, VisibleText(above: ["a", "b"]))
    }

    func testCapKeepsTheLinesNearestAboveTheCaret() {
        let field = CGRect(x: 0, y: 2000, width: 600, height: 40)
        let lines = (0..<100).map { line("Message line number \($0)", x: 10, y: CGFloat($0) * 20) }

        let text = ScreenTextLayout.visibleText(from: lines, fieldFrame: field, caretRect: nil, limit: 120)

        XCTAssertEqual(text.above.last, "Message line number 99")
        XCTAssertLessThanOrEqual(text.characterCount, 120)
        XCTAssertFalse(text.above.contains("Message line number 0"))
    }

    func testPrefersTheFieldsColumnWhenItHasEnoughText() {
        let field = CGRect(x: 400, y: 900, width: 500, height: 60)
        let conversation = (0..<20).map { line("Conversation message \($0) with some detail", x: 420, y: CGFloat($0) * 30, width: 400) }
        let sidebar = (0..<20).map { line("Channel \($0)", x: 10, y: CGFloat($0) * 30 + 2, width: 150) }

        let text = ScreenTextLayout.visibleText(from: conversation + sidebar, fieldFrame: field, caretRect: nil, limit: 600)

        XCTAssertFalse(text.lines.contains { $0.hasPrefix("Channel") })
        XCTAssertEqual(text.above.last, "Conversation message 19 with some detail")
    }

    func testKeepsOtherColumnsWhenTheFieldsColumnIsSparse() {
        let field = CGRect(x: 400, y: 900, width: 500, height: 60)
        let lines = [line("Only line in column", x: 420, y: 100), line("Sidebar item", x: 10, y: 200, width: 150)]

        let text = ScreenTextLayout.visibleText(from: lines, fieldFrame: field, caretRect: nil)

        XCTAssertEqual(text.above, ["Only line in column", "Sidebar item"])
    }

    func testMapsVisionBoxesToGlobalTopLeftCoordinates() {
        let window = CGRect(x: 100, y: 50, width: 1000, height: 500)
        let box = CGRect(x: 0.1, y: 0.8, width: 0.5, height: 0.1)  // near the top of the window

        let rect = ScreenTextLayout.screenRect(forNormalized: box, in: window)

        XCTAssertEqual(rect.minX, 200, accuracy: 0.001)
        XCTAssertEqual(rect.minY, 100, accuracy: 0.001)
        XCTAssertEqual(rect.width, 500, accuracy: 0.001)
        XCTAssertEqual(rect.height, 50, accuracy: 0.001)
    }

    func testPicksTheAppWindowUnderTheField() {
        let candidates = [
            WindowCandidate(id: 1, pid: 42, layer: 0, frame: CGRect(x: 0, y: 0, width: 400, height: 400), title: "Notes"),
            WindowCandidate(id: 2, pid: 42, layer: 0, frame: CGRect(x: 500, y: 0, width: 400, height: 400), title: "Compose"),
            WindowCandidate(id: 3, pid: 42, layer: 25, frame: CGRect(x: 500, y: 0, width: 400, height: 400), title: nil),
            WindowCandidate(id: 4, pid: 7, layer: 0, frame: CGRect(x: 500, y: 0, width: 400, height: 400), title: "Compose"),
        ]
        let field = CGRect(x: 600, y: 300, width: 200, height: 40)

        XCTAssertEqual(WindowMatcher.focusedWindowID(among: candidates, pid: 42, title: nil, fieldFrame: field), 2)
        XCTAssertEqual(WindowMatcher.focusedWindowID(among: candidates, pid: 42, title: "Notes", fieldFrame: nil), 1)
        XCTAssertNil(WindowMatcher.focusedWindowID(among: candidates, pid: 42, title: nil, fieldFrame: nil), "ambiguous")
        XCTAssertNil(WindowMatcher.focusedWindowID(among: candidates, pid: 99, title: "Compose", fieldFrame: field))
    }

    func testTitleBreaksTiesBetweenStackedWindows() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let candidates = [
            WindowCandidate(id: 1, pid: 42, layer: 0, frame: frame, title: "Inbox"),
            WindowCandidate(id: 2, pid: 42, layer: 0, frame: frame, title: "Re: Launch"),
        ]
        let field = CGRect(x: 100, y: 100, width: 300, height: 40)

        XCTAssertEqual(WindowMatcher.focusedWindowID(among: candidates, pid: 42, title: "Re: Launch", fieldFrame: field), 2)
    }
}
