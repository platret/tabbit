import ApplicationServices
import XCTest
@testable import Tabbit

@MainActor
final class OverlayControllerTests: XCTestCase {
    private var controller: OverlayController!

    override func setUp() async throws {
        controller = OverlayController(suggestionStyle: { .automatic }, animatesAppearance: false)
    }

    override func tearDown() async throws {
        controller.hide()
        controller = nil
    }

    // MARK: Text helpers

    func testDisplayTextKeepsFirstLineAndLeadingSpace() {
        XCTAssertEqual(OverlayController.displayText(" is Alex.  "), " is Alex.")
        XCTAssertEqual(OverlayController.displayText("first\nsecond"), "first")
        XCTAssertEqual(OverlayController.displayText("   "), "")
        XCTAssertEqual(OverlayController.displayText("\nnext line"), "")
    }

    func testCurrentLineIsTextAfterTheLastNewline() {
        XCTAssertEqual(OverlayController.currentLine(before: "Hi there,\n\nMy na"), "My na")
        XCTAssertEqual(OverlayController.currentLine(before: "single"), "single")
        XCTAssertEqual(OverlayController.currentLine(before: "ends with newline\n"), "")
        XCTAssertEqual(OverlayController.currentLine(before: String(repeating: "a", count: 1000)).count, 400)
    }

    // MARK: Panels

    func testPanelsNeverTakeFocusOrClicks() {
        for panel in [controller.contentPanel as NSPanel, controller.badgePanel as NSPanel] {
            XCTAssertFalse(panel.canBecomeKey)
            XCTAssertFalse(panel.canBecomeMain)
            XCTAssertTrue(panel.ignoresMouseEvents)
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            XCTAssertFalse(panel.styleMask.contains(.titled))
            XCTAssertFalse(panel.isOpaque)
            XCTAssertFalse(panel.hidesOnDeactivate)
            XCTAssertGreaterThanOrEqual(panel.level, .statusBar)
            XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
            XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        }
    }

    func testShowPlacesGhostTextAtCaretAndBadgeLeftOfLine() throws {
        let field = try makeField(textBeforeCaret: "My na")
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: field)

        XCTAssertTrue(controller.isVisible)
        XCTAssertTrue(controller.contentPanel.isVisible)
        XCTAssertTrue(controller.badgePanel.isVisible)
        XCTAssertFalse(controller.contentPanel.hasShadow)

        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        XCTAssertEqual(controller.contentPanel.frame.minX, caret.minX, accuracy: 1)
        XCTAssertEqual(controller.contentPanel.frame.midY, caret.midY, accuracy: 1)
        XCTAssertLessThan(controller.badgePanel.frame.maxX, caret.minX)
        XCTAssertEqual(controller.badgePanel.frame.midY, caret.midY, accuracy: 1)
        XCTAssertFalse(controller.contentPanel.isKeyWindow)
    }

    func testUpdateShrinksAndFollowsTheCaret() throws {
        let field = try makeField(textBeforeCaret: "My na")
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: field)
        let before = controller.contentPanel.frame

        let moved = try makeField(textBeforeCaret: "My nam", caretX: 312)
        controller.update(remainingText: "e is Alex.", for: moved)

        let after = controller.contentPanel.frame
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(after.minX, 312, accuracy: 1)
        XCTAssertLessThan(after.width, before.width)
    }

    func testUpdateWithNothingLeftHides() throws {
        let field = try makeField(textBeforeCaret: "Done")
        controller.show(Suggestion(kind: .completion, text: "."), for: field)
        controller.update(remainingText: "", for: field)
        XCTAssertFalse(controller.isVisible)
        XCTAssertFalse(controller.contentPanel.isVisible)
        XCTAssertFalse(controller.badgePanel.isVisible)
    }

    func testMidLineSuggestionUsesBubble() throws {
        let field = try makeField(textBeforeCaret: "Thanks ", textAfterCaret: "reply")
        controller.show(Suggestion(kind: .completion, text: "for the quick "), for: field)
        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        let pill = try XCTUnwrap(controller.placement)
        XCTAssertEqual(pill.style, .bubble)
        XCTAssertLessThanOrEqual(pill.frame.maxY, caret.minY)
        XCTAssertTrue(controller.contentPanel.frame.contains(pill.frame))
    }

    func testTypoShowsDiffAtCaret() throws {
        let field = try makeField(textBeforeCaret: "I will recieve")
        let fix = TypoFix(original: "recieve", corrected: "receive")
        controller.show(Suggestion(kind: .typo(fix), text: fix.corrected), for: field)
        XCTAssertTrue(controller.isVisible)
        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        let gap = OverlayMetrics(fontSize: field.fontSize, caretHeight: caret.height).chipGap
        XCTAssertEqual(controller.contentPanel.frame.minX, caret.minX + gap, accuracy: 1)
        XCTAssertEqual(controller.contentPanel.frame.midY, caret.midY, accuracy: 1)
    }

    func testTypoWithoutChangesIsNotShown() throws {
        let field = try makeField(textBeforeCaret: "fine")
        let fix = TypoFix(original: "fine", corrected: "fine")
        controller.show(Suggestion(kind: .typo(fix), text: "fine"), for: field)
        XCTAssertFalse(controller.isVisible)
    }

    func testSecureFieldsAreNeverShown() throws {
        var field = try makeField(textBeforeCaret: "hunter")
        field.isSecure = true
        controller.show(Suggestion(kind: .completion, text: "2"), for: field)
        XCTAssertFalse(controller.isVisible)
    }

    func testMissingCaretHides() throws {
        var field = try makeField(textBeforeCaret: "Hello")
        controller.show(Suggestion(kind: .completion, text: " world"), for: field)
        field.caretRect = nil
        controller.update(remainingText: "world", for: field)
        XCTAssertFalse(controller.isVisible)
    }

    func testHideIsImmediate() throws {
        controller.show(Suggestion(kind: .completion, text: " world"), for: try makeField(textBeforeCaret: "Hello"))
        controller.hide()
        XCTAssertFalse(controller.isVisible)
        XCTAssertFalse(controller.contentPanel.isVisible)
        XCTAssertFalse(controller.badgePanel.isVisible)
    }

    func testShowAndUpdateStayUnderFiveMilliseconds() throws {
        let suggestion = Suggestion(kind: .completion, text: "me is Alex and I write a lot of email.")
        controller.show(suggestion, for: try makeField(textBeforeCaret: "My na"))
        let fields = try (0..<60).map { try makeField(textBeforeCaret: "My na", caretX: 300 + CGFloat($0)) }

        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for (index, field) in fields.enumerated() {
                if index.isMultiple(of: 10) {
                    controller.show(suggestion, for: field)
                } else {
                    controller.update(remainingText: String(suggestion.text.dropFirst(index % 10)), for: field)
                }
            }
        }
        let perCall = elapsed / fields.count
        XCTAssertTrue(controller.isVisible)
        XCTAssertLessThan(perCall, .milliseconds(5), "average \(perCall) per show/update")
    }

    // MARK: Helpers

    /// A field on the main screen, 600 pt wide, with the caret at `caretX` (Quartz coordinates).
    private func makeField(textBeforeCaret: String, textAfterCaret: String = "", caretX: CGFloat = 300) throws -> FieldSnapshot {
        let screen = try XCTUnwrap(NSScreen.screens.first, "the overlay needs a display")
        let top = screen.frame.height / 2
        return FieldSnapshot(
            appBundleID: "app.tabbit.tests",
            appName: "Tests",
            pid: getpid(),
            element: AXUIElementCreateApplication(getpid()),
            textBeforeCaret: textBeforeCaret,
            textAfterCaret: textAfterCaret,
            selectedText: "",
            caretRect: CGRect(x: caretX, y: top, width: 1, height: 17),
            fieldFrame: CGRect(x: 250, y: top - 10, width: 600, height: 37),
            fontSize: 13,
            isSecure: false,
            browserHost: nil,
            windowTitle: nil
        )
    }
}
