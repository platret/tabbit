import AppKit
import XCTest
@testable import Tabbit

final class InputScreenshotTests: XCTestCase {
    private var time = Date(timeIntervalSinceReferenceDate: 0)
    private lazy var watch = ScreenshotWatch(now: { [unowned self] in time })

    private func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], _ characters: String? = nil) -> KeyStroke {
        KeyStroke(keyCode: code, characters: characters, modifiers: modifiers, isRepeat: false)
    }

    private var picture: KeyStroke { key(20, [.command, .shift]) }
    private var area: KeyStroke { key(21, [.command, .shift]) }
    private var toolbar: KeyStroke { key(23, [.command, .shift]) }
    private var space: KeyStroke { key(49, [], " ") }
    private var escape: KeyStroke { key(53) }
    private var enter: KeyStroke { key(36, [], "\r") }

    private func mouseDown() -> Bool {
        let taken = watch.takesCaretMove()
        XCTAssertEqual(watch.takesClick(), taken, "both halves of a click get the same answer")
        return taken
    }

    func testTheShortcutsWithAndWithoutControl() {
        for code: UInt16 in [20, 21, 23, 22] {
            XCTAssertEqual(watch.role(of: key(code, [.command, .shift])), .shortcut)
            XCTAssertEqual(watch.role(of: key(code, [.command, .shift, .control, .capsLock])), .shortcut)
            XCTAssertEqual(watch.role(of: key(code, [.command])), .ordinary)
            XCTAssertEqual(watch.role(of: key(code, [.shift])), .ordinary)
            XCTAssertEqual(watch.role(of: key(code, [.control])), .ordinary, "⌃1 to ⌃5 pick from a list")
        }
        XCTAssertEqual(watch.role(of: key(19, [.command, .shift])), .ordinary)
    }

    func testNothingIsHeldBackWithoutAScreenshot() {
        XCTAssertFalse(mouseDown())
        XCTAssertFalse(watch.takesMouseUp())
        XCTAssertEqual(watch.role(of: space), .ordinary)
        XCTAssertEqual(watch.role(of: escape), .ordinary)
        XCTAssertFalse(watch.missedInput)
    }

    func testAnAreaEndsWithItsDrag() {
        _ = watch.role(of: area)
        time += 5
        XCTAssertTrue(mouseDown())
        XCTAssertEqual(watch.role(of: space), .followUp, "Space moves the area")
        time += 5
        XCTAssertTrue(watch.takesMouseUp())
        XCTAssertTrue(watch.takesCaretMove(), "the picture may still be taken")
        time += ScreenshotWatch.finish
        XCTAssertFalse(mouseDown(), "the next click is an ordinary one")
    }

    func testItHoldsUntilTheFieldWasLookedAt() {
        XCTAssertFalse(watch.isHolding)
        _ = watch.role(of: area)
        XCTAssertTrue(watch.isHolding)
        XCTAssertTrue(mouseDown())
        time += ScreenshotWatch.patience + 1
        XCTAssertTrue(watch.isHolding, "a click was held back")
        watch.settle()
        XCTAssertFalse(watch.isHolding)
    }

    func testItWaitsOnlyWhileTheCrosshairIsUp() {
        XCTAssertFalse(watch.isWaiting)
        _ = watch.role(of: area)
        XCTAssertTrue(watch.isWaiting)
        _ = watch.role(of: escape)
        XCTAssertFalse(watch.isWaiting)
        _ = watch.role(of: toolbar)
        time += ScreenshotWatch.patience
        XCTAssertFalse(watch.isWaiting)
    }

    func testAWindowIsPickedWithSpaceAndAClick() {
        _ = watch.role(of: area)
        XCTAssertEqual(watch.role(of: space), .followUp)
        XCTAssertTrue(mouseDown())
        XCTAssertTrue(watch.takesMouseUp())
        XCTAssertEqual(watch.role(of: space), .ordinary, "typing on")
    }

    func testAMouseUpFromBeforeTheShortcutDoesNotEndTheArea() {
        _ = watch.role(of: area)
        XCTAssertTrue(watch.takesMouseUp())
        time += 5
        XCTAssertTrue(mouseDown())
    }

    func testEscCancelsOnce() {
        for shortcut in [area, toolbar] {
            watch.end()
            _ = watch.role(of: shortcut)
            XCTAssertEqual(watch.role(of: escape), .followUp)
            XCTAssertEqual(watch.role(of: escape), .ordinary)
        }
    }

    func testTheToolbarTakesManyClicksUntilReturn() {
        _ = watch.role(of: toolbar)
        for _ in 0..<3 {
            time += 20
            XCTAssertTrue(mouseDown())
            XCTAssertTrue(watch.takesMouseUp())
        }
        XCTAssertEqual(watch.role(of: enter), .followUp)
        XCTAssertEqual(watch.role(of: enter), .ordinary)
    }

    func testReturnIsTypingWithTheCrosshairUp() {
        _ = watch.role(of: area)
        XCTAssertEqual(watch.role(of: enter), .ordinary)
        XCTAssertFalse(mouseDown())
    }

    func testAPictureOfTheWholeScreenIsOverAtOnce() {
        _ = watch.role(of: picture)
        XCTAssertTrue(watch.takesCaretMove())
        XCTAssertEqual(watch.role(of: space), .ordinary)
        _ = watch.role(of: picture)
        time += ScreenshotWatch.finish
        XCTAssertFalse(mouseDown())
    }

    func testTypingEndsItAndTellsWhatWasMissed() {
        _ = watch.role(of: area)
        XCTAssertEqual(watch.role(of: key(0, [], "a")), .ordinary)
        XCTAssertFalse(watch.missedInput)
        XCTAssertFalse(mouseDown())

        _ = watch.role(of: area)
        XCTAssertTrue(mouseDown())
        XCTAssertEqual(watch.role(of: key(0, [], "a")), .ordinary)
        XCTAssertTrue(watch.missedInput)
        XCTAssertTrue(watch.missedClick)
        watch.settle()
        XCTAssertFalse(watch.missedInput)
        XCTAssertFalse(watch.missedClick)
    }

    func testAnotherShortcutEndsIt() {
        _ = watch.role(of: area)
        XCTAssertEqual(watch.role(of: key(49, [.command], " ")), .ordinary)
        XCTAssertFalse(mouseDown())
    }

    func testAScreenshotThatNeverStartedRunsOut() {
        for shortcut in [area, toolbar] {
            _ = watch.role(of: shortcut)
            time += ScreenshotWatch.patience
            XCTAssertFalse(mouseDown())
            XCTAssertEqual(watch.role(of: space), .ordinary)
        }
    }

    // MARK: The field afterwards

    private func field(_ before: String = "Dear ", selected: String = "", x: CGFloat? = 100, pid: pid_t = 4242) -> FieldSnapshot {
        FieldSnapshot(appBundleID: "com.apple.TextEdit", appName: "TextEdit", pid: pid, element: AXUIElementCreateApplication(pid),
                      textBeforeCaret: before, textAfterCaret: "", selectedText: selected,
                      caretRect: x.map { CGRect(x: $0, y: 100, width: 1, height: 16) }, isSecure: false)
    }

    func testTheFieldIsComparedWithTheOneBefore() {
        XCTAssertTrue(ScreenshotWatch.isUnchanged(field(), since: field()))
        XCTAssertTrue(ScreenshotWatch.isUnchanged(field(), since: field(x: nil)), "a caret that was not found says nothing")
        XCTAssertFalse(ScreenshotWatch.isUnchanged(field(x: nil), since: field()), "scrolled out of view")
        XCTAssertFalse(ScreenshotWatch.isUnchanged(field("Dear Tom"), since: field()))
        XCTAssertFalse(ScreenshotWatch.isUnchanged(field(selected: "good"), since: field()))
        XCTAssertFalse(ScreenshotWatch.isUnchanged(field(x: 140), since: field()), "scrolled away")
        XCTAssertFalse(ScreenshotWatch.isUnchanged(field(pid: 4243), since: field()))
    }
}
