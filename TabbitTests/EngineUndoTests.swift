import AppKit
import XCTest
@testable import Tabbit

final class EngineUndoHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)
    private let session = UUID()

    func testWalksBackNewestFirstAndRestartsTheClockOnEachUndo() {
        var history = UndoHistory<Int>(lifetime: 5)
        XCTAssertFalse(history.canUndo(at: start))
        history.record(.completion("me"), snapshot: 1, sessionID: session, at: start)
        history.record(.completion(" is"), snapshot: 2, sessionID: session, at: start.addingTimeInterval(1))
        XCTAssertTrue(history.canUndo(at: start.addingTimeInterval(5.9)))
        XCTAssertFalse(history.canUndo(at: start.addingTimeInterval(6)), "expires after the lifetime")

        let first = history.takeLast(at: start.addingTimeInterval(5))
        XCTAssertEqual(first?.edit, .completion(" is"))
        XCTAssertEqual(first?.snapshot, 2)
        XCTAssertTrue(history.canUndo(at: start.addingTimeInterval(9)), "undoing restarted the clock")
        XCTAssertEqual(history.takeLast(at: start.addingTimeInterval(9))?.edit, .completion("me"))
        XCTAssertFalse(history.canUndo(at: start.addingTimeInterval(9)))
        XCTAssertNil(history.takeLast(at: start.addingTimeInterval(9)))
    }

    func testExpiredHistoryIsForgotten() {
        var history = UndoHistory<Int>(lifetime: 1)
        history.record(.completion("me"), snapshot: 1, sessionID: session, at: start)
        XCTAssertNil(history.takeLast(at: start.addingTimeInterval(2)))
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testAnotherSuggestionOrAnExpiredHistoryStartsOver() {
        var history = UndoHistory<Int>(lifetime: 5)
        history.record(.completion("me"), snapshot: 1, sessionID: session, at: start)
        history.record(.completion("Bye"), snapshot: 2, sessionID: UUID(), at: start)
        XCTAssertEqual(history.entries.map(\.edit), [.completion("Bye")], "undo never reaches into an older suggestion")

        history.record(.completion(" now"), snapshot: 3, sessionID: history.entries[0].sessionID, at: start.addingTimeInterval(60))
        XCTAssertEqual(history.entries.map(\.edit), [.completion(" now")], "an expired accept is final")
    }

    func testClearAndBound() {
        var history = UndoHistory<Int>(lifetime: 5)
        for index in 0..<(UndoHistory<Int>.maximumEntries + 5) {
            history.record(.completion(" w\(index)"), snapshot: index, sessionID: session, at: start)
        }
        XCTAssertEqual(history.entries.count, UndoHistory<Int>.maximumEntries)
        XCTAssertEqual(history.entries.last?.snapshot, UndoHistory<Int>.maximumEntries + 4)
        history.clear()
        XCTAssertFalse(history.canUndo(at: start))
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testAcceptedEditText() {
        let chunk = AcceptedEdit.completion(" is Alex.")
        XCTAssertEqual(chunk.inserted, " is Alex.")
        XCTAssertEqual(chunk.restored, "")
        XCTAssertEqual(chunk.wordCount, 2)
        XCTAssertEqual(chunk.keystrokesSaved, 8, "the same number the accept recorded")
        XCTAssertFalse(chunk.isTypo)

        let typo = AcceptedEdit.typo(TypoFix(original: "teh ", corrected: "the "))
        XCTAssertEqual(typo.inserted, "the ")
        XCTAssertEqual(typo.restored, "teh ")
        XCTAssertTrue(typo.isTypo)
    }

    func testProgressGivesBackTheLastConsumedChunk() {
        var progress = SuggestionProgress(text: "me is Alex.")
        XCTAssertEqual(progress.takeNextChunk(), "me")
        XCTAssertEqual(progress.takeNextChunk(), " is")
        XCTAssertFalse(progress.giveBack("me"), "only the newest chunk can be given back")
        XCTAssertFalse(progress.giveBack(""))
        XCTAssertTrue(progress.giveBack(" is"))
        XCTAssertEqual(progress.remaining, " is Alex.")
        XCTAssertTrue(progress.giveBack("me"))
        XCTAssertEqual(progress.remaining, "me is Alex.")
        XCTAssertFalse(progress.giveBack("me"), "nothing consumed any more")
    }
}

final class EngineUndoKeyPolicyTests: XCTestCase {
    func testUndoKeyOnlyActsWhileAnUndoIsPending() {
        let shown = ShownSuggestion(remaining: " is", isTypo: false)
        XCTAssertEqual(KeyPolicy.plan(for: .escape, showing: shown, undoRequested: true), .undo)
        XCTAssertEqual(KeyPolicy.plan(for: .escape, showing: nil, undoRequested: true), .undo)
        XCTAssertEqual(KeyPlan.undo.decision, .swallow)
        XCTAssertEqual(KeyPolicy.plan(for: .escape, showing: shown, undoRequested: false), .dismiss)
        XCTAssertEqual(KeyPolicy.plan(for: .escape, showing: nil), .dismiss)
        XCTAssertEqual(KeyPolicy.plan(for: .escape, showing: nil).decision, .passThrough, "Esc is never swallowed for nothing")
    }

    func testMatchingTheUndoKeyIgnoresCapsLockButNotOtherModifiers() {
        let escape = KeyStroke(keyCode: 53, characters: "\u{1b}", modifiers: [.capsLock], isRepeat: false)
        XCTAssertTrue(KeyClassifier.matches(escape, .escape))
        let optionEscape = KeyStroke(keyCode: 53, characters: "\u{1b}", modifiers: [.option], isRepeat: false)
        XCTAssertFalse(KeyClassifier.matches(optionEscape, .escape))
        let commandZ = KeyCombo(keyCode: 6, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue)
        XCTAssertTrue(KeyClassifier.matches(KeyStroke(keyCode: 6, characters: "z", modifiers: [.command, .shift], isRepeat: false), commandZ))
    }
}

@MainActor
final class EngineUndoTests: XCTestCase {
    /// Types "My na" and waits until "me is Alex." is fully streamed.
    private func harnessShowingSuggestion(replies: [[String]] = [["me", " is", " Alex."]], undoLifetime: TimeInterval = 5)
        async -> EngineHarness {
        let h = EngineHarness(replies: replies, undoLifetime: undoLifetime)
        h.type("My na")
        await h.waitUntil("the stream finished") { h.stats.shownWords == [3] }
        return h
    }

    func testEscapeUndoesTheAcceptedWordAndDoesNotOfferItAgain() async {
        let h = await harnessShowingSuggestion()
        var undos = 0
        h.engine.onUndo = { undos += 1 }

        XCTAssertFalse(h.engine.canUndo)
        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("accepted") { h.presenter.events.last == .update(" is Alex.") }
        XCTAssertTrue(h.engine.canUndo)

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        XCTAssertEqual(undos, 1)
        await h.waitUntil("the word is taken back") { h.focus.before == "My na" }
        await h.settle()
        XCTAssertEqual(h.inserter.deletedCounts, [2])
        XCTAssertFalse(h.presenter.isVisible, "undo means no: the word is not offered again")
        // "me" alone finishes the word by too little (`ValueFloor`): it shows once " is" comes in.
        XCTAssertEqual(h.presenter.events.filter { if case .show = $0 { return true }; return false }, [.show("me is")])
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 1)])
        XCTAssertEqual(h.stats.undone, [.init(words: 1, keystrokesSaved: 1)], "the accept is taken out of the stats")
        XCTAssertEqual(h.stats.shownWords, [3])

        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "Tab does what Tab does: no undo loop")
        await h.settle()
        XCTAssertEqual(h.inserter.inserted, ["me"])
        XCTAssertEqual(h.backend.requests.count, 2, "only the Tab that passed through asks again")
    }

    func testEachPressWalksBackOneChunk() async {
        let h = await harnessShowingSuggestion()
        h.press(EngineHarness.tab)
        await h.waitUntil("first word") { h.presenter.events.last == .update(" is Alex.") }
        h.press(EngineHarness.tab)
        await h.waitUntil("second word") { h.presenter.events.last == .update(" Alex.") }
        XCTAssertEqual(h.focus.before, "My name is")

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        XCTAssertEqual(h.press(EngineHarness.escape), .swallow, "a quick second press is queued behind the first")
        await h.waitUntil("both undone") { h.focus.before == "My na" && h.stats.undone.count == 2 }
        XCTAssertEqual(h.inserter.deletedCounts, [3, 2])
        XCTAssertFalse(h.presenter.isVisible)

        XCTAssertFalse(h.engine.canUndo)
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough, "nothing left to undo: Esc behaves as always")
        XCTAssertFalse(h.presenter.isVisible)
        await h.settle()
        XCTAssertEqual(h.inserter.deletedCounts, [3, 2])
    }

    func testUndoAfterAcceptingEverythingEvenOnceANewSuggestionShows() async {
        // No sentence end, so the next suggestion follows at once.
        let h = await harnessShowingSuggestion(replies: [["me", " is", " Alex"], [" and"]])
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("the next suggestion shows") { h.presenter.events.last == .show(" and") }
        XCTAssertEqual(h.focus.before, "My name is Alex")

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow, "the last thing that happened was the accept")
        await h.waitUntil("the accepted text is taken back") { h.focus.before == "My na" }
        XCTAssertEqual(h.inserter.deletedCounts, [10])
        XCTAssertEqual(h.stats.undone, [.init(words: 3, keystrokesSaved: 9)])
        XCTAssertEqual(h.presenter.events.last, .hide, "the next suggestion went away with the accept, and nothing is back")
        XCTAssertFalse(h.presenter.isVisible)
    }

    func testUndoingAPartialAcceptOfTheWholeLineTakesBackOnlyThatPart() async {
        let h = await harnessShowingSuggestion()
        h.press(EngineHarness.tab)
        await h.waitUntil("first word") { h.presenter.events.last == .update(" is Alex.") }
        h.press(EngineHarness.grave)
        await h.waitUntil("the rest") { h.focus.before == "My name is Alex." }

        h.press(EngineHarness.escape)
        await h.waitUntil("the rest is taken back") { h.focus.before == "My name" }
        XCTAssertEqual(h.inserter.deletedCounts, [9])
        await h.settle()
        XCTAssertFalse(h.presenter.isVisible)
    }

    func testATakenBackSuggestionDoesNotComeBackThere() async {
        let h = await harnessShowingSuggestion(replies: [["me", " is", " Alex."], [], ["me", " is", " Alex."],
                                                         ["e", " is", " Alex."]])
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "My name" }
        h.press(EngineHarness.escape)
        await h.waitUntil("undone") { h.focus.before == "My na" }

        // Away and back to the same spot: the model says the same thing, and it stays away.
        h.type("x")
        await h.waitUntil("asked after the x") { h.backend.requests.count == 2 }
        h.press(EngineHarness.delete)
        h.focus.before.removeLast()
        await h.waitUntil("asked at the same spot again") { h.backend.requests.count == 3 }
        await h.settle()
        XCTAssertFalse(h.presenter.isVisible, "the same words at the same spot")

        // Typing its first letter is writing it: what follows is a new question.
        h.type("m")
        await h.waitUntil("asked after the m") { h.backend.requests.count == 4 }
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.filter { if case .show = $0 { return true }; return false },
                       [.show("me is"), .show("e is")], "short stubs wait for the next word (`ValueFloor`)")
    }

    func testTypingOrMovingTheCaretMakesTheAcceptFinal() async {
        let h = await harnessShowingSuggestion(replies: [["me", " is", " Alex."], []])
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "My name" }
        h.type(" ")
        XCTAssertFalse(h.engine.canUndo)
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)

        let h2 = await harnessShowingSuggestion()
        h2.press(EngineHarness.tab)
        await h2.waitUntil("accepted") { h2.focus.before == "My name" }
        h2.monitor.onCaretMayHaveMoved?()
        XCTAssertEqual(h2.press(EngineHarness.escape), .passThrough)

        let h3 = await harnessShowingSuggestion()
        h3.press(EngineHarness.tab)
        await h3.waitUntil("accepted") { h3.focus.before == "My name" }
        XCTAssertEqual(h3.press(EngineHarness.commandC), .passThrough)
        XCTAssertEqual(h3.press(EngineHarness.escape), .passThrough)

        await h3.settle()
        for harness in [h, h2, h3] {
            XCTAssertTrue(harness.inserter.deletedCounts.isEmpty)
            XCTAssertTrue(harness.stats.undone.isEmpty)
        }
    }

    func testUndoExpires() async {
        let h = await harnessShowingSuggestion(undoLifetime: 0.05)
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "My name" }
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(h.engine.canUndo)
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)
        XCTAssertFalse(h.presenter.isVisible, "Esc only hides the rest, as it always did")
        await h.settle()
        XCTAssertEqual(h.focus.before, "My name")
    }

    func testTheUndoKeyIsConfigurable() async {
        let h = await harnessShowingSuggestion()
        h.preferences.undoKey = KeyCombo(keyCode: 96, modifiers: 0)
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "My name" }
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted again") { h.focus.before == "My name is" }
        XCTAssertEqual(h.press(EngineHarness.f5), .swallow)
        await h.waitUntil("undone") { h.focus.before == "My name" }

        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough, "Esc is no longer the undo key")
        await h.settle()
        XCTAssertEqual(h.focus.before, "My name")
    }

    func testUndoingATypoFixPutsTheWordBackAndOffersTheFixAgain() async {
        let h = EngineHarness(replies: [[]], guesses: ["teh": ["the"]])
        var undos = 0
        h.engine.onUndo = { undos += 1 }
        h.type("I saw teh ")
        await h.waitUntil("typo shown") { h.presenter.isVisible }
        h.press(EngineHarness.tab)
        await h.waitUntil("fixed") { h.focus.before == "I saw the " }

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        let fix = TypoFix(original: "teh ", corrected: "the ")
        await h.waitUntil("the word is back") { h.focus.before == "I saw teh " && h.presenter.events.last == .typo(fix) }
        XCTAssertEqual(undos, 1)
        XCTAssertEqual(h.inserter.deletedCounts, [4, 4])
        XCTAssertEqual(h.inserter.inserted, ["the ", "teh "])
        XCTAssertEqual(h.stats.typosAccepted, 1)
        XCTAssertEqual(h.stats.typosUndone, 1)
        XCTAssertEqual(h.stats.typosOffered, 1, "showing the fix again is not a new offer")

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow, "Tab applies the fix again")
        await h.waitUntil("fixed again") { h.focus.before == "I saw the " }
    }

    func testNothingIsDeletedWhenTheFieldNoLongerEndsWithTheAcceptedText() async {
        let h = await harnessShowingSuggestion()
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "My name" }
        h.focus.before = "My name, changed by the app"

        h.press(EngineHarness.escape)
        await h.settle()
        XCTAssertTrue(h.inserter.deletedCounts.isEmpty)
        XCTAssertEqual(h.focus.before, "My name, changed by the app")
        XCTAssertFalse(h.engine.canUndo, "a failed undo forgets the rest")
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)
    }

    func testNeverActsInSecureFields() async {
        let h = await harnessShowingSuggestion()
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "My name" }
        h.focus.isSecure = true

        h.press(EngineHarness.escape)
        await h.settle()
        XCTAssertTrue(h.inserter.deletedCounts.isEmpty)
        XCTAssertEqual(h.focus.before, "My name")
        XCTAssertTrue(h.stats.undone.isEmpty)
    }

    func testTypingDuringAnUndoStopsIt() async {
        let h = await harnessShowingSuggestion()
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "My name" }
        // The field lags behind: it does not show the accepted word yet when Esc arrives.
        h.focus.before = "My na"
        h.press(EngineHarness.escape)
        h.type("x")
        // Even once the field shows the accepted word, the dropped undo must not delete it.
        h.focus.before = "My name"
        await h.settle()
        XCTAssertTrue(h.inserter.deletedCounts.isEmpty, "the user moved on: the undo is dropped")
    }
}
