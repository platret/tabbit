import AppKit
import XCTest
@testable import Tabbit

/// → and ⌥→ through the whole engine: they accept only while a suggestion shows at the end of a line, and otherwise
/// move the caret exactly as before.
@MainActor
final class EngineArrowAcceptTests: XCTestCase {
    /// "My na" typed, with the model's two sentences streamed in full.
    private func harnessShowingTwoSentences(after: String = "", replies extra: [[String]] = []) async -> EngineHarness {
        let h = EngineHarness(replies: [["me is Alex.", " Nice to meet you."]] + extra)
        h.focus.after = after
        h.type("My na")
        await h.waitUntil("the stream finished") { h.stats.shownWords == [7] }
        return h
    }

    /// "My na" typed, with "me is Alex." showing.
    private func harnessShowing(after: String = "", replies: [[String]] = [["me", " is", " Alex."], []]) async -> EngineHarness {
        let h = EngineHarness(replies: replies)
        h.focus.after = after
        h.type("My na")
        await h.waitUntil("the stream finished") { h.stats.shownWords == [3] }
        return h
    }

    func testRightArrowAtTheEndOfALineTakesTheRestOfTheSentence() async {
        let h = await harnessShowingTwoSentences()
        XCTAssertEqual(h.presenter.events, [.show("me is Alex."), .update("me is Alex. Nice to meet you.")])

        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("the rest follows the caret") { h.presenter.events.last == .update(" Nice to meet you.") }
        XCTAssertEqual(h.focus.before, "My name is Alex.")
        XCTAssertEqual(h.inserter.inserted, ["me is Alex."])
        XCTAssertEqual(h.stats.accepted, [.init(words: 3, keystrokesSaved: 10)])

        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow, "the next → takes the next sentence")
        await h.waitUntil("all in") { h.focus.before == "My name is Alex. Nice to meet you." }
        XCTAssertEqual(h.inserter.inserted, ["me is Alex.", " Nice to meet you."])
        XCTAssertFalse(h.presenter.isVisible)

        await h.settle()
        XCTAssertEqual(h.backend.requests.count, 1, "it ended a sentence: the next suggestion waits for a key")
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .passThrough, "nothing left: → moves the caret again")
    }

    func testOptionRightArrowTakesOneWordLikeTab() async {
        let h = await harnessShowing()
        XCTAssertEqual(h.press(EngineHarness.optionRightArrow), .swallow)
        await h.waitUntil("one word in") { h.presenter.events.last == .update(" is Alex.") }
        XCTAssertEqual(h.inserter.inserted, ["me"])
        XCTAssertEqual(h.focus.before, "My name")
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 1)])

        XCTAssertEqual(h.press(EngineHarness.optionRightArrow), .swallow)
        await h.waitUntil("the next word") { h.presenter.events.last == .update(" Alex.") }
        XCTAssertEqual(h.inserter.inserted, ["me", " is"])
    }

    func testLaterLinesStillCountAsTheEndOfALine() async {
        let lines = await harnessShowingTwoSentences(after: "\nSecond line")
        XCTAssertEqual(lines.press(EngineHarness.rightArrow), .swallow)
        await lines.waitUntil("accepted") { lines.inserter.inserted == ["me is Alex."] }

        let word = await harnessShowing(after: "\nSecond line")
        XCTAssertEqual(word.press(EngineHarness.optionRightArrow), .swallow)
        await word.waitUntil("accepted") { word.inserter.inserted == ["me"] }
    }

    /// Spaces after the caret: the overlay draws the mid-line pill there, so the arrows keep moving the caret.
    func testTrailingSpacesShowThePillAndTheArrowsPassThrough() async {
        for (after, arrow) in [("   ", EngineHarness.rightArrow), (" \t\n", EngineHarness.optionRightArrow)] {
            let h = await harnessShowing(after: after)
            XCTAssertFalse(h.focus.snapshot()?.isCaretAtLineEnd ?? true, "the overlay draws the pill")
            XCTAssertEqual(h.press(arrow), .passThrough)
            XCTAssertFalse(h.presenter.isVisible)
            XCTAssertTrue(h.inserter.inserted.isEmpty)
        }
    }

    /// Typed through part of the suggestion: until the field is read again, what follows the caret is not known (an
    /// app may just have paired the bracket), so → moves the caret instead of accepting into the middle of a line.
    func testArrowsWaitForTheFieldAfterTypingThrough() async {
        let paired = EngineHarness(replies: [["me (Alex) here."], []])
        paired.type("My na")
        await paired.waitUntil("shown") { paired.stats.shownWords == [3] }
        paired.type("me (")
        paired.focus.after = ")"
        XCTAssertEqual(paired.press(EngineHarness.rightArrow), .passThrough, "the field was not read since the typing")
        XCTAssertTrue(paired.inserter.inserted.isEmpty)
        XCTAssertEqual(paired.focus.before, "My name (")

        let plain = EngineHarness(replies: [["me is Alex."]])
        plain.type("My na")
        await plain.waitUntil("shown") { plain.stats.shownWords == [3] }
        plain.type("me ")
        await plain.waitUntil("the field is read again") { plain.presenter.events.last == .update("is Alex.") }
        XCTAssertEqual(plain.press(EngineHarness.rightArrow), .swallow, "read again and still at the end of the line")
        await plain.waitUntil("accepted") { plain.focus.before == "My name is Alex." }
        XCTAssertEqual(plain.inserter.inserted, ["is Alex."])
    }

    func testArrowsPassThroughMidLine() async {
        for arrow in [EngineHarness.rightArrow, EngineHarness.optionRightArrow] {
            let h = await harnessShowing(after: " world")
            XCTAssertTrue(h.presenter.isVisible)
            XCTAssertEqual(h.press(arrow), .passThrough, "mid-line the arrow moves the caret")
            XCTAssertFalse(h.presenter.isVisible)
            await h.waitUntil("asked again, as after any arrow") { h.backend.requests.count == 2 }
            XCTAssertTrue(h.inserter.inserted.isEmpty)
            XCTAssertTrue(h.stats.accepted.isEmpty)
        }
    }

    func testShiftCommandAndControlArrowsAreNeverTaken() async {
        let shift = await harnessShowing()
        XCTAssertEqual(shift.press(EngineHarness.shiftRightArrow), .passThrough, "⇧→ selects")
        XCTAssertFalse(shift.presenter.isVisible)
        await shift.waitUntil("asked again") { shift.backend.requests.count == 2 }

        for arrow in [EngineHarness.commandRightArrow, EngineHarness.controlRightArrow] {
            let h = await harnessShowing()
            XCTAssertEqual(h.press(arrow), .passThrough, "⌘→ and ⌃→ move to the line end or switch spaces")
            XCTAssertFalse(h.presenter.isVisible)
            await h.settle()
            XCTAssertEqual(h.backend.requests.count, 1, "a shortcut never asks again")
            XCTAssertTrue(h.inserter.inserted.isEmpty)
        }
        XCTAssertTrue(shift.inserter.inserted.isEmpty)
    }

    func testNoSuggestionMeansArrowsPassThrough() async {
        let h = EngineHarness(replies: [])
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .passThrough)
        XCTAssertEqual(h.press(EngineHarness.optionRightArrow), .passThrough)

        let waiting = EngineHarness(replies: [["me is Alex."]])
        waiting.backend.delayBeforeEachPiece = .milliseconds(200)
        waiting.type("My na")
        XCTAssertEqual(waiting.press(EngineHarness.rightArrow), .passThrough, "nothing shows yet")
        XCTAssertTrue(waiting.inserter.inserted.isEmpty)
    }

    func testTheSwitchTurnsArrowAcceptsOff() async {
        let h = await harnessShowing(replies: [["me", " is", " Alex."], ["me", " is", " Alex."], []])
        h.preferences.acceptWithArrowKeys = false
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)
        await h.waitUntil("asked again and shown") { h.backend.requests.count == 2 && h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.optionRightArrow), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)
        XCTAssertTrue(h.inserter.inserted.isEmpty)
    }

    func testEscapeUndoesAnArrowAccept() async {
        let h = await harnessShowingTwoSentences()
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("accepted") { h.presenter.events.last == .update(" Nice to meet you.") }
        XCTAssertTrue(h.engine.canUndo)

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("the sentence is back as ghost text") {
            h.presenter.events.last == .show("me is Alex. Nice to meet you.")
        }
        XCTAssertEqual(h.focus.before, "My na")
        XCTAssertEqual(h.inserter.deletedCounts, ["me is Alex.".count])
        XCTAssertEqual(h.stats.undone, [.init(words: 3, keystrokesSaved: 10)])

        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow, "→ takes it again")
        await h.waitUntil("re-accepted") { h.focus.before == "My name is Alex." }
    }

    func testARemappedAcceptKeyKeepsItsMeaning() async {
        let h = EngineHarness(replies: [["me", " is", " Alex."]])
        h.preferences.acceptWordKey = KeyCombo(keyCode: 124, modifiers: 0)
        h.focus.after = " world"
        h.type("My na")
        await h.waitUntil("the stream finished") { h.stats.shownWords == [3] }
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow, "→ is the accept-word key now, even mid-line")
        await h.waitUntil("one word in") { h.inserter.inserted == ["me"] }
        XCTAssertEqual(h.focus.before, "My name")
    }

    func testAnArrowThatIsTheUndoKeyIsNotAnArrowAccept() async {
        let h = EngineHarness(replies: [["me", " is", " Alex."], []])
        h.preferences.undoKey = KeyCombo(keyCode: 124, modifiers: 0)
        h.type("My na")
        await h.waitUntil("the stream finished") { h.stats.shownWords == [3] }
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .passThrough, "nothing to undo: → keeps its normal meaning")
        XCTAssertTrue(h.inserter.inserted.isEmpty)
        XCTAssertFalse(h.presenter.isVisible)
    }

    func testRightArrowAppliesATypoFixAtTheEndOfALine() async {
        let h = EngineHarness(replies: [[]], guesses: ["teh": ["the"]])
        h.type("I saw teh ")
        await h.waitUntil("typo shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("fixed") { h.focus.before == "I saw the " }
        XCTAssertEqual(h.inserter.deletedCounts, [4])
        XCTAssertEqual(h.inserter.inserted, ["the "])
        XCTAssertEqual(h.stats.typosAccepted, 1)
    }
}
