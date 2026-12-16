import AppKit
import ApplicationServices
import XCTest
@testable import Tabbit

/// Rect validation and the caret fallbacks used when an app reports no exact caret.
final class InputCaretFallbackTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let field = CGRect(x: 100, y: 200, width: 600, height: 40)

    // MARK: Validation

    func testEmptyRangeLineBoxIsRejectedForTheCharacterBefore() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        let anchor = resolver.anchor(caret: 5, length: 10, previousCharacterIsNewline: false) { range in
            // A whole-line box for the empty range: minX would be the line start, not the caret.
            if range.isEmpty { return CGRect(x: 104, y: 210, width: 300, height: 18) }
            return range == 4..<5 ? CGRect(x: 140, y: 210, width: 8, height: 18) : nil
        }
        XCTAssertEqual(anchor, CaretAnchor(rect: CGRect(x: 148, y: 210, width: 1, height: 18), source: .previousCharacter))
    }

    func testSourcesAreRecordedPerProbe() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        let exact = resolver.anchor(caret: 5, length: 10, previousCharacterIsNewline: false) { _ in
            CGRect(x: 150, y: 210, width: 0, height: 18)
        }
        XCTAssertEqual(exact?.source, .exact)
        let next = resolver.anchor(caret: 5, length: 10, previousCharacterIsNewline: true) { range in
            range == 5..<6 ? CGRect(x: 102, y: 220, width: 7, height: 16) : nil
        }
        XCTAssertEqual(next?.source, .nextCharacter)
        XCTAssertEqual(next?.rect.minX, 102)
    }

    func testWideCharacterBoxIsRejected() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        // Wider than two line heights: a merged or whole-line box, not one character.
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 120, y: 210, width: 40, height: 18), shape: .character))
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 120, y: 210, width: 30, height: 18), shape: .character))
        // A thin caret may be at most 10 pt wide; a line may be any width.
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 120, y: 210, width: 11, height: 18), shape: .caret))
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 120, y: 210, width: 500, height: 18), shape: .line))
    }

    func testElementsOwnFrameIsNotACaretOrLine() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        XCTAssertFalse(resolver.isPlausible(field, shape: .line))
        XCTAssertFalse(resolver.isPlausible(field.insetBy(dx: 0.2, dy: 0.2), shape: .line))
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 100, y: 200, width: 600, height: 18), shape: .line))
    }

    func testOriginZeroAndNegativeSizesAreRejected() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: nil)
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 0, y: 0, width: 1, height: 18)))
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 10, y: 10, width: -1, height: 18)))
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 10, y: 10, width: 1, height: 0)))
        XCTAssertFalse(resolver.isPlausible(CGRect(x: 10, y: CGFloat.infinity, width: 1, height: 18)))
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 0, y: 10, width: 1, height: 18)))
    }

    func testZoomedCaretsAreAcceptedWhateverTheFontSize() {
        // 12 pt text at 200% zoom with 1.5 line spacing: a 36 pt caret. The font size is the document's,
        // unzoomed, so it must not reject carets or characters.
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field, fontSize: 12)
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 150, y: 205, width: 1, height: 36), shape: .caret))
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 150, y: 205, width: 14, height: 36), shape: .character))
        XCTAssertTrue(resolver.isPlausible(CGRect(x: 120, y: 205, width: 400, height: 36), shape: .line))
        let anchor = resolver.anchor(caret: 5, length: 10, previousCharacterIsNewline: false) { _ in
            CGRect(x: 150, y: 205, width: 0, height: 36)
        }
        XCTAssertEqual(anchor?.source, .exact)
    }

    func testLineBoxesSpanningSeveralLinesAreRejected() {
        // Best: against a caret seen earlier in the field (zoom included).
        let seen = CaretRectResolver(screens: [screen], fieldFrame: field, fontSize: 12, referenceLineHeight: 18)
        XCTAssertTrue(seen.isPlausible(CGRect(x: 120, y: 205, width: 400, height: 30), shape: .line))
        XCTAssertFalse(seen.isPlausible(CGRect(x: 120, y: 205, width: 400, height: 40), shape: .line))
        // Else against the font size, with room for zoom.
        let font = CaretRectResolver(screens: [screen], fieldFrame: field, fontSize: 12)
        XCTAssertFalse(font.isPlausible(CGRect(x: 120, y: 205, width: 400, height: 60), shape: .line))
        // Else a fixed limit of about two lines.
        let unknown = CaretRectResolver(screens: [screen], fieldFrame: field)
        XCTAssertTrue(unknown.isPlausible(CGRect(x: 120, y: 205, width: 400, height: 20), shape: .line))
        XCTAssertFalse(unknown.isPlausible(CGRect(x: 120, y: 205, width: 400, height: 50), shape: .line))
        // Tiny reported fonts are not trusted.
        let tiny = CaretRectResolver(screens: [screen], fieldFrame: field, fontSize: 5)
        XCTAssertEqual(tiny.maxLineHeight, CaretRectResolver.maxUnknownFontLineHeight)
    }

    func testTabBeforeTheCaretKeepsAnExactCaret() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        // A tab reaching a 36 pt tab stop on a 17 pt line: wider than a character may be.
        let bounds: (Range<Int>) -> CGRect? = { range in
            range == 4..<5 ? CGRect(x: 120, y: 210, width: 36, height: 17) : nil
        }
        XCTAssertNil(resolver.anchor(caret: 5, length: 5, previousCharacterIsNewline: false, bounds: bounds))
        let anchor = resolver.anchor(caret: 5, length: 5, previousCharacterIsNewline: false,
                                     previousCharacterIsTab: true, bounds: bounds)
        XCTAssertEqual(anchor, CaretAnchor(rect: CGRect(x: 156, y: 210, width: 1, height: 17), source: .previousCharacter))
    }

    func testAppsThatMergeTheEmptyRangeSkipIt() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field, skipsEmptyRange: true)
        var probes: [Range<Int>] = []
        let anchor = resolver.anchor(caret: 5, length: 10, previousCharacterIsNewline: false) { range in
            probes.append(range)
            return CGRect(x: 140, y: 210, width: 8, height: 18)
        }
        XCTAssertEqual(probes, [4..<5])
        XCTAssertEqual(anchor?.source, .previousCharacter)
        XCTAssertTrue(AppCatalog.mergesEmptyRangeBounds("com.jetbrains.intellij"))
        XCTAssertFalse(AppCatalog.mergesEmptyRangeBounds("com.apple.TextEdit"))
    }

    // MARK: Line anchor

    func testLineAnchorUsesMeasuredWidthFromLineStart() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        let line = CGRect(x: 110, y: 210, width: 400, height: 18)
        let anchor = resolver.lineAnchor(lineRect: line, widthBeforeCaret: 60, caretAtLineEnd: false)
        XCTAssertEqual(anchor, CaretAnchor(rect: CGRect(x: 170, y: 210, width: 1, height: 18), source: .line))
        // Never past the line's end (the measuring font is not the app's).
        XCTAssertEqual(resolver.lineAnchor(lineRect: line, widthBeforeCaret: 900, caretAtLineEnd: false)?.rect.minX, 510)
    }

    func testLineAnchorWithoutMeasurementUsesLineEndOrStart() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        let line = CGRect(x: 110, y: 210, width: 200, height: 18)
        XCTAssertEqual(resolver.lineAnchor(lineRect: line, widthBeforeCaret: nil, caretAtLineEnd: true)?.rect.minX, 310)
        XCTAssertEqual(resolver.lineAnchor(lineRect: line, widthBeforeCaret: nil, caretAtLineEnd: false)?.rect.minX, 110)
    }

    func testLineMustHoldTheCaret() {
        XCTAssertTrue(AXElement.line(10..<20, holdsCaret: 15, previousCharacterIsNewline: false))
        XCTAssertTrue(AXElement.line(10..<20, holdsCaret: 20, previousCharacterIsNewline: false), "at the line's end")
        XCTAssertFalse(AXElement.line(10..<20, holdsCaret: 20, previousCharacterIsNewline: true), "past its line break")
        XCTAssertTrue(AXElement.line(20..<20, holdsCaret: 20, previousCharacterIsNewline: true), "an empty line")
        XCTAssertFalse(AXElement.line(10..<20, holdsCaret: 25, previousCharacterIsNewline: false), "a stale line above")
        XCTAssertFalse(AXElement.line(10..<20, holdsCaret: 5, previousCharacterIsNewline: false))
    }

    func testLineMeasurementCancelsTheFontDifference() {
        let measure: (String) -> CGFloat = { CGFloat($0.count) * 7 }
        // A tight box 50 pt wide around text Tabbit measures at 56 pt: the app's font is narrower.
        let tight = AXFocusReader.measureLine(before: "abcd", after: "efgh", lineWidth: 50, measure: measure)
        XCTAssertEqual(try XCTUnwrap(tight.widthBeforeCaret), 25, accuracy: 0.001)
        XCTAssertFalse(tight.spansSeveralLines)
        // A container-wide box: the measurement is used as is.
        XCTAssertEqual(AXFocusReader.measureLine(before: "abcd", after: "efgh", lineWidth: 400, measure: measure).widthBeforeCaret, 28)
        // The rest of the line unknown: as is.
        XCTAssertEqual(AXFocusReader.measureLine(before: "abcd", after: nil, lineWidth: 50, measure: measure).widthBeforeCaret, 28)
        // Text far wider than its box: a wrapped paragraph, not one line.
        XCTAssertTrue(AXFocusReader.measureLine(before: "abcd", after: "efgh", lineWidth: 20, measure: measure).spansSeveralLines)
        XCTAssertNil(AXFocusReader.measureLine(before: nil, after: "efgh", lineWidth: 50, measure: measure).widthBeforeCaret)
    }

    func testLineTextAfterTheCaret() {
        XCTAssertEqual(AXFocusReader.lineText(after: "def\nxyz", caret: 3, lineEnd: 7), "def")
        XCTAssertEqual(AXFocusReader.lineText(after: "def ghi", caret: 3, lineEnd: 6), "def")
        XCTAssertEqual(AXFocusReader.lineText(after: "de\nf", caret: 3, lineEnd: 50), "de", "ends at a line break")
        XCTAssertNil(AXFocusReader.lineText(after: "def", caret: 3, lineEnd: 50), "runs past the text read")
        XCTAssertNil(AXFocusReader.lineText(after: "def", caret: 3, lineEnd: 2))
    }

    func testFontNameIsReadFromTheAttributedString() {
        let key = NSAttributedString.Key(kAXFontTextAttribute.takeUnretainedValue() as String)
        let font: [String: Any] = [
            kAXFontNameKey.takeUnretainedValue() as String: "Calibri",
            kAXFontSizeKey.takeUnretainedValue() as String: NSNumber(value: 11),
        ]
        let attributed = NSAttributedString(string: "a", attributes: [key: font])
        XCTAssertEqual(AXFocusReader.fontName(in: attributed), "Calibri")
        XCTAssertEqual(AXFocusReader.fontSize(in: attributed), 11)
        XCTAssertNil(AXFocusReader.fontName(in: NSAttributedString(string: "a")))
    }

    func testImplausibleLinesGiveNoAnchor() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        XCTAssertNil(resolver.lineAnchor(lineRect: CGRect(x: 110, y: 210, width: 200, height: 3), widthBeforeCaret: 10, caretAtLineEnd: true))
        XCTAssertNil(resolver.lineAnchor(lineRect: field, widthBeforeCaret: 10, caretAtLineEnd: true))
        XCTAssertNil(resolver.lineAnchor(lineRect: CGRect(x: 110, y: 800, width: 200, height: 18), widthBeforeCaret: 10, caretAtLineEnd: true))
    }

    // MARK: Element frame anchor

    func testSmallFieldFrameIsAnAnchor() {
        let resolver = CaretRectResolver(screens: [screen], fieldFrame: field)
        let anchor = resolver.elementAnchor(lineHeight: 17)
        XCTAssertEqual(anchor, CaretAnchor(rect: CGRect(x: 100, y: 200, width: 1, height: 40), source: .elementFrame))
    }

    func testFieldFrameStandsInOnlyInAppsThatDrawTheirOwnText() {
        XCTAssertTrue(AppCatalog.allowsFieldFrameAnchor("com.microsoft.onenote.mac"))
        // Elsewhere a field without caret geometry keeps "no caret", so Tab stays the app's.
        XCTAssertFalse(AppCatalog.allowsFieldFrameAnchor("com.example.launcher"))
        XCTAssertFalse(AppCatalog.allowsFieldFrameAnchor("com.apple.TextEdit"))
    }

    func testEmptyFieldsMayUseTheFieldFrame() {
        // An empty form field in a browser often reports no caret: its frame is where an About me detail goes.
        XCTAssertTrue(AXFocusReader.allowsFieldFrameAnchor(bundleID: "com.google.Chrome", fieldLength: 0))
        XCTAssertFalse(AXFocusReader.allowsFieldFrameAnchor(bundleID: "com.google.Chrome", fieldLength: 5),
                       "a field with text keeps \"no caret\"")
        XCTAssertTrue(AXFocusReader.allowsFieldFrameAnchor(bundleID: "com.microsoft.onenote.mac", fieldLength: 5))
        XCTAssertFalse(AXFocusReader.allowsFieldFrameAnchor(bundleID: "com.google.Chrome", fieldLength: 0, isReadable: false),
                       "a field whose text could not be read is not known to be empty")
    }

    func testLargeCanvasGetsNoElementAnchor() {
        let page = CGRect(x: 100, y: 100, width: 900, height: 700)
        XCTAssertNil(CaretRectResolver(screens: [screen], fieldFrame: page).elementAnchor(lineHeight: 17))
        XCTAssertNil(CaretRectResolver(screens: [screen], fieldFrame: nil).elementAnchor(lineHeight: 17))
        let offScreen = CGRect(x: 5000, y: 200, width: 300, height: 20)
        XCTAssertNil(CaretRectResolver(screens: [screen], fieldFrame: offScreen).elementAnchor(lineHeight: 17))
        let atZero = CGRect(x: 0, y: 0, width: 300, height: 20)
        XCTAssertNil(CaretRectResolver(screens: [screen], fieldFrame: atZero).elementAnchor(lineHeight: 17))
    }

    // MARK: Line text

    func testLineTextIsTheCaretLineBeforeTheCaret() {
        XCTAssertEqual(AXFocusReader.lineText(before: "abc\ndef gh", lineStart: 4, caret: 10), "def gh")
        // A paragraph reported as one line: measured from its last line break.
        XCTAssertEqual(AXFocusReader.lineText(before: "abc\ndef gh", lineStart: 0, caret: 10), "def gh")
        XCTAssertEqual(AXFocusReader.lineText(before: "abc", lineStart: 3, caret: 3), "")
        XCTAssertNil(AXFocusReader.lineText(before: "abc", lineStart: 0, caret: 50), "line starts before the text read")
        XCTAssertNil(AXFocusReader.lineText(before: "abc", lineStart: 5, caret: 3))
    }

    // MARK: Last known caret

    private let element = AXUIElementCreateApplication(getpid())
    private let caretRect = CGRect(x: 300, y: 210, width: 1, height: 18)
    private let measure: (String) -> CGFloat = { CGFloat($0.count) * 7 }

    private func memory() -> CaretMemory {
        var memory = CaretMemory()
        memory.remember(element: element, rect: caretRect, caret: 5, textBeforeCaret: "Hello",
                        textAfterCaret: "", fieldFrame: field)
        return memory
    }

    func testEstimateMovesByWhatWasTyped() {
        let estimate = memory().estimate(element: element, caret: 8, textBeforeCaret: "Hello wo", textAfterCaret: "",
                                         fieldFrame: field, measure: measure)
        XCTAssertEqual(estimate, CGRect(x: 321, y: 210, width: 1, height: 18))
    }

    func testEstimateMovesBackByWhatWasDeleted() {
        let estimate = memory().estimate(element: element, caret: 3, textBeforeCaret: "Hel", textAfterCaret: "",
                                         fieldFrame: field, measure: measure)
        XCTAssertEqual(estimate?.minX, 286)
    }

    func testEstimateIsDroppedWhenAnythingElseChanged() {
        let memory = memory()
        let other = AXUIElementCreateApplication(1)
        XCTAssertNil(memory.estimate(element: other, caret: 6, textBeforeCaret: "Hello!", textAfterCaret: "",
                                     fieldFrame: field, measure: measure), "another element")
        XCTAssertNil(memory.estimate(element: element, caret: 7, textBeforeCaret: "Hello\na", textAfterCaret: "",
                                     fieldFrame: field, measure: measure), "a new line")
        XCTAssertNil(memory.estimate(element: element, caret: 6, textBeforeCaret: "Hello!", textAfterCaret: "",
                                     fieldFrame: field.offsetBy(dx: 0, dy: 30), measure: measure), "the field scrolled or moved")
        XCTAssertNil(memory.estimate(element: element, caret: 6, textBeforeCaret: "Hello!", textAfterCaret: "x",
                                     fieldFrame: field, measure: measure), "text after the caret changed")
        XCTAssertNil(memory.estimate(element: element, caret: 6, textBeforeCaret: "Jello!", textAfterCaret: "",
                                     fieldFrame: field, measure: measure), "text before the caret changed")
        let long = "Hello" + String(repeating: "a", count: CaretMemory.maxTypedCharacters + 1)
        XCTAssertNil(memory.estimate(element: element, caret: long.utf16.count, textBeforeCaret: long, textAfterCaret: "",
                                     fieldFrame: field, measure: measure), "typed too much")
    }

    func testEstimatePastTheFieldsEdgeIsDropped() {
        var memory = CaretMemory()
        memory.remember(element: element, rect: CGRect(x: 690, y: 210, width: 1, height: 18), caret: 5,
                        textBeforeCaret: "Hello", textAfterCaret: "", fieldFrame: field)
        // 700 is the field's right edge: typing on has soft-wrapped onto the next line.
        XCTAssertNotNil(memory.estimate(element: element, caret: 6, textBeforeCaret: "Hello ", textAfterCaret: "",
                                        fieldFrame: field, measure: measure))
        XCTAssertNil(memory.estimate(element: element, caret: 7, textBeforeCaret: "Hello w", textAfterCaret: "",
                                     fieldFrame: field, measure: measure))
    }

    func testMemoryKnowsTheLineHeightOfItsElement() {
        XCTAssertEqual(memory().lineHeight(in: element), 18)
        XCTAssertNil(memory().lineHeight(in: AXUIElementCreateApplication(1)))
        XCTAssertNil(CaretMemory().lineHeight(in: element))
    }

    // MARK: Probe history

    func testFailedProbesAreSkippedForAWhile() {
        var history = CaretProbeHistory()
        XCTAssertTrue(history.shouldTry(.line, in: element, now: 100))
        history.record(.line, succeeded: false, in: element, now: 100)
        XCTAssertFalse(history.shouldTry(.line, in: element, now: 101))
        XCTAssertTrue(history.shouldTry(.textMarker, in: element, now: 101), "per probe")
        XCTAssertTrue(history.shouldTry(.line, in: element, now: 100 + CaretProbeHistory.retryInterval), "retried later")
    }

    func testProbeHistoryStartsOverInAnotherElementAndAfterSuccess() {
        var history = CaretProbeHistory()
        history.record(.textMarker, succeeded: false, in: element, now: 100)
        let other = AXUIElementCreateApplication(1)
        XCTAssertTrue(history.shouldTry(.textMarker, in: other, now: 101))
        XCTAssertTrue(history.shouldTry(.textMarker, in: element, now: 101), "focus moved, so the failure was forgotten")
        history.record(.line, succeeded: false, in: element, now: 102)
        history.record(.line, succeeded: true, in: element, now: 102)
        XCTAssertTrue(history.shouldTry(.line, in: element, now: 102))
        // Once a probe has answered in this element, a single miss does not get it skipped.
        history.record(.line, succeeded: false, in: element, now: 103)
        XCTAssertTrue(history.shouldTry(.line, in: element, now: 103.5))
    }

    func testForgetDropsTheEstimate() {
        var memory = memory()
        memory.forget()
        XCTAssertNil(memory.estimate(element: element, caret: 6, textBeforeCaret: "Hello!", textAfterCaret: "",
                                     fieldFrame: field, measure: measure))
    }

    // MARK: Sources

    func testOnlyExactSourcesArePrecise() {
        XCTAssertEqual(CaretSource.allCases.filter(\.isPrecise), [.exact, .textMarker, .previousCharacter])
        XCTAssertFalse(CaretSource.elementFrame.hasLineHeight)
        XCTAssertTrue(CaretSource.line.hasLineHeight)
    }

    func testDiagnosticsNameTheSource() {
        var snapshot = FieldSnapshot(
            appBundleID: "app.tabbit.tests", appName: "Tests", pid: getpid(), element: element,
            textBeforeCaret: "Hi", textAfterCaret: "", selectedText: "",
            caretRect: caretRect, caretSource: .line, fieldFrame: field, fontSize: 13,
            isSecure: false, browserHost: nil, windowTitle: nil)
        XCTAssertTrue(InputDiagnostics.describe(snapshot).contains("source=line"))
        snapshot.caretRect = nil
        XCTAssertTrue(InputDiagnostics.describe(snapshot).contains("source=none"))
    }
}
