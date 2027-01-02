import XCTest
@testable import Tabbit

final class InputGeometryTests: XCTestCase {
    // MARK: Text window

    func testSmallFieldIsReadWhole() {
        let window = TextWindow(length: 100, selection: 40..<40)
        XCTAssertEqual(window.before, 0..<40)
        XCTAssertEqual(window.after, 40..<100)
        XCTAssertEqual(window.caret, 40)
        XCTAssertFalse(window.isTruncatedBefore)
        XCTAssertFalse(window.isTruncatedAfter)
    }

    func testBigFieldIsTruncatedAroundTheCaret() {
        let window = TextWindow(length: 50_000, selection: 20_000..<20_010)
        XCTAssertEqual(window.before, 15_872..<20_000)
        XCTAssertEqual(window.selection, 20_000..<20_010)
        XCTAssertEqual(window.after, 20_010..<21_010)
        XCTAssertTrue(window.isTruncatedBefore)
        XCTAssertTrue(window.isTruncatedAfter)
    }

    /// Typing in a long text must not move the start of what the model reads on every word: it would have to read all
    /// of it again. Counted over 1,200 keys, across the point where the field gets too long to be read whole.
    func testTypingInALongTextKeepsTheStartOfTheModelsTextStill() {
        let text = String(repeating: "The meeting about the new office moved to Thursday afternoon. ", count: 120) as NSString
        for builder in [PromptBuilder(), .forDownloadedModel(id: "gemma-4-e2b-base")] {
            var starts: [Int] = []
            for caret in 3_600..<4_800 {
                let before = TextWindow.slice(text, TextWindow(length: text.length, selection: caret..<caret).before)
                XCTAssertGreaterThanOrEqual(before.count, min(caret, TextWindow.defaultMaxBefore))
                let seen = PromptBuilder.visibleWindow(of: before, maxCharacters: builder.maxPrefixCharacters, stride: builder.windowStride)
                starts.append(caret - seen.utf16.count)
            }
            let moves = zip(starts, starts.dropFirst()).filter { $0 != $1 }.count
            XCTAssertLessThanOrEqual(moves, 1_200 / builder.windowStride + 1, "\(builder.maxPrefixCharacters) characters")
        }
    }

    func testSelectionIsClampedToTheField() {
        let window = TextWindow(length: 10, selection: 8..<30)
        XCTAssertEqual(window.selection, 8..<10)
        XCTAssertEqual(window.after, 10..<10)
        let stale = TextWindow(length: 5, selection: 9..<9)
        XCTAssertEqual(stale.selection, 5..<5)
        XCTAssertEqual(stale.before, 0..<5)
    }

    func testHugeSelectionIsReadOnlyInPart() {
        let window = TextWindow(length: 100_000, selection: 0..<90_000, maxSelected: 20_000)
        XCTAssertEqual(window.readableSelection, 0..<20_000)
        XCTAssertEqual(window.after, 90_000..<91_000)
    }

    func testSliceNeverSplitsSurrogatePairs() {
        let text = "ab😀cd" as NSString  // 😀 is two UTF-16 units at 2..<4
        XCTAssertEqual(TextWindow.slice(text, 3..<6), "cd")
        XCTAssertEqual(TextWindow.slice(text, 0..<3), "ab")
        XCTAssertEqual(TextWindow.slice(text, 2..<4), "😀")
        XCTAssertEqual(TextWindow.slice(text, 0..<99), "ab😀cd")
    }

    func testTrimmingSplitSurrogatesOnlyAtCutEdges() {
        let emoji = "😀" as NSString
        let lone = String(utf16CodeUnits: [emoji.character(at: 1), 0x61], count: 2)  // trail surrogate + "a"
        XCTAssertEqual(TextWindow.trimmingSplitSurrogates(lone, cutAtStart: true, cutAtEnd: false), "a")
        XCTAssertEqual(TextWindow.trimmingSplitSurrogates("a😀", cutAtStart: true, cutAtEnd: true), "a😀")
        let leadAtEnd = String(utf16CodeUnits: [0x61, emoji.character(at: 0)], count: 2)
        XCTAssertEqual(TextWindow.trimmingSplitSurrogates(leadAtEnd, cutAtStart: false, cutAtEnd: true), "a")
    }

    // MARK: Caret rect

    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let field = CGRect(x: 100, y: 200, width: 600, height: 40)

    func testEmptyRangeRectIsUsedWhenPlausible() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        let rect = resolver.resolve(caret: 5, length: 10, previousCharacterIsNewline: false) { range in
            range.isEmpty ? CGRect(x: 150, y: 210, width: 0, height: 18) : nil
        }
        XCTAssertEqual(rect, CGRect(x: 150, y: 210, width: 1, height: 18))
    }

    func testFallsBackToRightEdgeOfPreviousCharacter() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        var probes: [Range<Int>] = []
        let rect = resolver.resolve(caret: 5, length: 10, previousCharacterIsNewline: false) { range in
            probes.append(range)
            if range.isEmpty { return .zero }
            return range == 4..<5 ? CGRect(x: 140, y: 210, width: 8, height: 18) : nil
        }
        XCTAssertEqual(probes, [5..<5, 4..<5])
        XCTAssertEqual(rect, CGRect(x: 148, y: 210, width: 1, height: 18))
    }

    func testSkipsPreviousCharacterAfterNewlineAndUsesNextCharacter() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        var probes: [Range<Int>] = []
        let rect = resolver.resolve(caret: 5, length: 10, previousCharacterIsNewline: true) { range in
            probes.append(range)
            return range == 5..<6 ? CGRect(x: 102, y: 220, width: 7, height: 16) : nil
        }
        XCTAssertEqual(probes, [5..<5, 5..<6])
        XCTAssertEqual(rect, CGRect(x: 102, y: 220, width: 1, height: 16))
    }

    func testNoProbeOutsideTheText() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        var probes: [Range<Int>] = []
        let rect = resolver.resolve(caret: 0, length: 0, previousCharacterIsNewline: false) { range in
            probes.append(range)
            return nil
        }
        XCTAssertNil(rect)
        XCTAssertEqual(probes, [0..<0])
    }

    func testImplausibleRectsAreRejected() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        XCTAssertFalse(resolver.isPlausible(.zero))
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 150, y: 210, width: 1, height: 3)))     // too short
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 150, y: 210, width: 1, height: 600)))   // whole document
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 5000, y: 210, width: 1, height: 18)))   // off screen
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 150, y: 700, width: 1, height: 18)))    // far from field
        XCTAssertFalse(resolver.isPlausible(CGRect(x: CGFloat.nan, y: 210, width: 1, height: 18)))
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 705, y: 210, width: 0, height: 18)))     // just past the edge
    }

    func testWithoutFieldFrameOnlyTheScreenMatters() {
        let resolver = CaretRectResolver(screens: [screen, CGRect(x: 1512, y: -200, width: 1920, height: 1080)],
                                         fieldFrame: nil)
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 2000, y: -100, width: 1, height: 20)))
        XCTAssertFalse(resolver.isPlausible(CGRect(x: -900, y: 100, width: 1, height: 20)))
    }
}
