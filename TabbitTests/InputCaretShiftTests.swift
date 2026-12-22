import CoreGraphics
import XCTest
@testable import Tabbit

/// On macOS 27.3 the standard AppKit text fields report the empty range at the caret one box height too high.
/// The boxes here were measured in TextEdit, `NSTextView` and `NSTextField` on 27.3 (26C62); the healthy ones are the
/// same layouts with the empty range where it belongs.
final class InputCaretShiftTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    private let textView = CGRect(x: 224, y: 146, width: 656, height: 384)

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    private func anchor(
        caret: Int, length: Int, afterNewline: Bool = false, field: CGRect? = nil, _ boxes: [Range<Int>: CGRect]
    ) -> CaretAnchor? {
        CaretRectResolver(screens: [screen], fieldFrame: field ?? textView)
            .anchor(caret: caret, length: length, previousCharacterIsNewline: afterNewline) { boxes[$0] }
    }

    private func exact(_ x: CGFloat, _ y: CGFloat, _ height: CGFloat) -> CaretAnchor {
        CaretAnchor(rect: box(x, y, 1, height), source: .exact)
    }

    // MARK: Shifted boxes are moved back

    func testCaretAtTheEndOfTheText() {
        let found = anchor(caret: 235, length: 235, [235..<235: box(830, 211, 0, 13), 234..<235: box(823.4, 224, 6.6, 13)])
        XCTAssertEqual(found, exact(830, 224, 13))
    }

    func testCaretInTheFirstLineIsNotLeftAboveTheField() {
        let found = anchor(caret: 0, length: 14, [0..<0: box(234, 133, 0, 13), 0..<1: box(234, 146, 6.6, 13)])
        XCTAssertEqual(found, exact(234, 146, 13))
    }

    func testCaretAtTheStartOfAWrappedLine() {
        // The shifted box looks as if it were on the previous character's line.
        let found = anchor(caret: 145, length: 235, [
            145..<145: box(234, 211, 0, 13), 144..<145: box(863.1, 211, 6.6, 13), 145..<146: box(234, 224, 6.6, 13),
        ])
        XCTAssertEqual(found, exact(234, 224, 13))
    }

    func testCaretAtTheEndOfAWrappedLine() {
        let field = box(60, 782, 310, 274)
        let found = anchor(caret: 72, length: 101, field: field, [
            72..<72: box(339.9, 810, 0, 14), 71..<72: box(336.5, 824, 3.3, 14), 72..<73: box(65, 838, 8.7, 14),
        ])
        XCTAssertEqual(found, exact(339.9, 824, 14))
    }

    func testCaretOnTheEmptyLastLine() {
        let field = box(282, 204, 656, 384)
        let found = anchor(caret: 3, length: 3, afterNewline: true, field: field, [
            3..<3: box(292, 204, 0, 13), 2..<2: box(305.2, 191, 0, 13), 2..<3: box(305.2, 204, 622.8, 13),
        ])
        XCTAssertEqual(found, exact(292, 217, 13))
    }

    func testCaretAfterALineOfAnotherSize() {
        let field = box(311, 301, 610, 754)
        let found = anchor(caret: 12, length: 142, afterNewline: true, field: field, [
            12..<12: box(316, 286, 0, 29), 11..<11: box(368.7, 287, 0, 14), 11..<12: box(368.7, 301, 547.3, 14),
            12..<13: box(316, 315, 16, 29),
        ])
        XCTAssertEqual(found, exact(316, 315, 29))
    }

    func testEmptyFields() {
        let area = anchor(caret: 0, length: 0, field: box(1050, 452, 310, 274), [0..<0: box(1055, 438, 0, 14)])
        XCTAssertEqual(area, exact(1055, 452, 14))
        let line = anchor(caret: 0, length: 0, field: box(79, 257, 252, 26), [0..<0: box(86, 246, 0, 16)])
        XCTAssertEqual(line, exact(86, 262, 16))
    }

    // MARK: Healthy boxes stay

    func testHealthyCaretsStay() {
        let end = anchor(caret: 235, length: 235, [235..<235: box(830, 224, 0, 13), 234..<235: box(823.4, 224, 6.6, 13)])
        XCTAssertEqual(end, exact(830, 224, 13))
        let start = anchor(caret: 0, length: 14, [0..<0: box(234, 146, 0, 13), 0..<1: box(234, 146, 6.6, 13)])
        XCTAssertEqual(start, exact(234, 146, 13))
        let lastLine = anchor(caret: 3, length: 3, afterNewline: true, [
            3..<3: box(292, 217, 0, 13), 2..<2: box(305.2, 204, 0, 13), 2..<3: box(305.2, 204, 622.8, 13),
        ])
        XCTAssertEqual(lastLine, exact(292, 217, 13))
    }

    func testHealthyCaretsAroundALineWrapStay() {
        let previous = box(863.1, 211, 6.6, 13), next = box(234, 224, 6.6, 13)
        // Drawn at the end of the upper line: right above the next character, but not at its edge.
        let upper = anchor(caret: 145, length: 235, [145..<145: box(869.7, 211, 0, 13), 144..<145: previous, 145..<146: next])
        XCTAssertEqual(upper, exact(869.7, 211, 13))
        let lower = anchor(caret: 145, length: 235, [145..<145: box(234, 224, 0, 13), 144..<145: previous, 145..<146: next])
        XCTAssertEqual(lower, exact(234, 224, 13))
    }

    func testHealthyEmptyFieldsStay() {
        let area = anchor(caret: 0, length: 0, field: box(1050, 452, 310, 274), [0..<0: box(1055, 452, 0, 14)])
        XCTAssertEqual(area, exact(1055, 452, 14))
        // A caret a little taller than its field sticks out at the top and has no room further down.
        let tight = anchor(caret: 0, length: 0, field: box(79, 257, 252, 14), [0..<0: box(86, 254, 0, 20)])
        XCTAssertEqual(tight, exact(86, 254, 20))
    }

    /// Reading a field happens on every keystroke, so a healthy caret inside a line costs one extra call only.
    func testHealthyCaretCostsOneExtraProbe() {
        var probes: [Range<Int>] = []
        _ = CaretRectResolver(screens: [screen], fieldFrame: textView)
            .anchor(caret: 5, length: 14, previousCharacterIsNewline: false) { range in
                probes.append(range)
                return range.isEmpty ? CGRect(x: 267, y: 146, width: 0, height: 13) : CGRect(x: 260.4, y: 146, width: 6.6, height: 13)
            }
        XCTAssertEqual(probes, [5..<5, 4..<5])
    }
}
