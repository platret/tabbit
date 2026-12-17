import XCTest
@testable import Tabbit

final class EngineSuggestionRejectionsTests: XCTestCase {
    private func rejections(turningDown text: String, after prefix: String, isWhole: Bool = true) -> SuggestionRejections {
        var rejections = SuggestionRejections()
        rejections.turnDown(text, after: prefix, prefixIsWholeText: isWhole)
        return rejections
    }

    func testTheSameWordsAtTheSameSpot() {
        let memory = rejections(turningDown: "the cat sat", after: "I saw ")
        XCTAssertEqual(memory.verdict(on: "the cat sat", after: "I saw "), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "the cat sat down", after: "I saw "), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "the cat sat.", after: "I saw "), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "The Cat Sat", after: "i saw "), .turnedDown, "letter case does not make it another one")
        XCTAssertEqual(memory.verdict(on: "the", after: "I saw "), .startOfOne, "the first word streams in first: more decides")
        XCTAssertEqual(memory.verdict(on: "the cat", after: "I saw "), .startOfOne)
        XCTAssertEqual(memory.verdict(on: "the dog", after: "I saw "), .free, "another suggestion with the same first word")
        XCTAssertEqual(memory.verdict(on: "the cat sits", after: "I saw "), .free)
        XCTAssertEqual(memory.verdict(on: "the cat satisfied", after: "I saw "), .free, "another word that starts the same")
        XCTAssertEqual(memory.verdict(on: "a dog", after: "I saw "), .free)
        XCTAssertEqual(memory.verdict(on: "them", after: "I saw "), .free)
        XCTAssertEqual(memory.verdict(on: "the cat sat", after: "We saw "), .free, "another spot")
    }

    func testInsideAWordTheWholeEndingAndMoreOfIt() {
        let memory = rejections(turningDown: "eeting tomorrow", after: "Let's move the m")
        XCTAssertEqual(memory.verdict(on: "eeting tomorrow", after: "Let's move the m"), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "eeting", after: "Let's move the m"), .startOfOne)
        XCTAssertEqual(memory.verdict(on: "eeting to", after: "Let's move the m"), .startOfOne)
        XCTAssertEqual(memory.verdict(on: "eeting to Friday", after: "Let's move the m"), .free)
        XCTAssertEqual(memory.verdict(on: "eetings", after: "Let's move the m"), .free)
        XCTAssertEqual(memory.verdict(on: "ing tomorrow", after: "Let's move the meet"), .free, "the user is writing the word")
    }

    func testSpacesAndPunctuationMayBeTypedFirstButNotItsWords() {
        let memory = rejections(turningDown: " the cat", after: "I saw")
        XCTAssertEqual(memory.verdict(on: " the cat", after: "I saw"), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "the cat", after: "I saw "), .turnedDown, "Esc, then a space")
        XCTAssertEqual(memory.verdict(on: "the", after: "I saw "), .startOfOne)
        XCTAssertEqual(memory.verdict(on: "the dog", after: "I saw "), .free)
        XCTAssertEqual(memory.verdict(on: "he cat", after: "I saw t"), .free, "a letter of it typed: the user writes it")
        XCTAssertEqual(memory.verdict(on: "t", after: "I saw the ca"), .free)
        XCTAssertEqual(memory.verdict(on: "cat", after: "I saw the "), .free)
        XCTAssertEqual(memory.verdict(on: "and", after: "I saw the cat "), .free)

        let comma = rejections(turningDown: ", and then", after: "I came")
        XCTAssertEqual(comma.verdict(on: " and then", after: "I came,"), .turnedDown)
        XCTAssertEqual(comma.verdict(on: "and then", after: "I came, "), .turnedDown)
        XCTAssertEqual(comma.verdict(on: "hen", after: "I came, and t"), .free)
    }

    func testATextThatEndsAtAWordEndCoversWhatFollows() {
        let memory = rejections(turningDown: "the ", after: "I saw teh ")
        XCTAssertEqual(memory.verdict(on: "the cat", after: "I saw teh "), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "the", after: "I saw teh "), .startOfOne)
        XCTAssertEqual(memory.verdict(on: "then", after: "I saw teh "), .free)
    }

    func testQuotesAndApostrophesFold() {
        let memory = rejections(turningDown: "it’s fine", after: "Don’t worry, ")
        XCTAssertEqual(memory.verdict(on: "it's fine", after: "Don't worry, "), .turnedDown)
        let apostrophe = rejections(turningDown: "’s fine", after: "Don’t worry, it")
        XCTAssertEqual(apostrophe.verdict(on: "'s fine", after: "Don't worry, it"), .turnedDown)
        XCTAssertEqual(apostrophe.verdict(on: "s fine", after: "Don't worry, it'"), .turnedDown, "the apostrophe typed first")
    }

    func testTheSpotIsTheEndOfTheTextOrAllOfIt() {
        let whole = rejections(turningDown: "there", after: "Hi ")
        XCTAssertEqual(whole.verdict(on: "there", after: "Hi "), .turnedDown)
        XCTAssertEqual(whole.verdict(on: "there", after: "Oh Hi "), .free, "\"Hi \" was all of it")

        let end = rejections(turningDown: "there", after: "Hi ", isWhole: false)
        XCTAssertEqual(end.verdict(on: "there", after: "Oh Hi "), .turnedDown, "only the end of a longer text was known")

        let start = String(repeating: "Lorem ipsum dolor. ", count: 6)
        let long = rejections(turningDown: "the cat", after: start + "And then I saw ")
        XCTAssertEqual(long.verdict(on: "the cat", after: "Other words. " + start + "And then I saw "), .turnedDown,
                       "only the last characters before the caret count")
        XCTAssertEqual(long.verdict(on: "the cat", after: start + "And then we saw "), .free)
    }

    func testTypingOverItOnceIsNoNo() {
        var memory = SuggestionRejections()
        XCTAssertFalse(memory.typedOver("the cat", after: "I saw ", prefixIsWholeText: true))
        XCTAssertEqual(memory.verdict(on: "the cat", after: "I saw "), .free)
        XCTAssertFalse(memory.typedOver("a dog", after: "I saw ", prefixIsWholeText: true), "another suggestion counts on its own")
        XCTAssertFalse(memory.typedOver("he cat", after: "I saw t", prefixIsWholeText: true), "another spot")
        XCTAssertTrue(memory.typedOver("The cat", after: "I saw ", prefixIsWholeText: true),
                      "the same continuation there, typed over a second time")
        XCTAssertEqual(memory.verdict(on: "the cat", after: "I saw "), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "a dog", after: "I saw "), .free)
    }

    func testTypeOversOnlyAddUpForTheSameContinuation() {
        var memory = SuggestionRejections()
        memory.typedOver("the", after: "I saw ", prefixIsWholeText: true)
        XCTAssertTrue(memory.typedOver("the dog", after: "I saw ", prefixIsWholeText: true),
                      "its first word while it streamed, then all of it: the same one")
        XCTAssertEqual(memory.verdict(on: "the dog", after: "I saw "), .turnedDown)
        XCTAssertEqual(memory.verdict(on: "the bird flew", after: "I saw "), .free, "kept whole, not as \"the\"")

        var other = SuggestionRejections()
        other.typedOver("the dog", after: "I saw ", prefixIsWholeText: true)
        XCTAssertFalse(other.typedOver("the bird", after: "I saw ", prefixIsWholeText: true), "only the first word agrees")
        XCTAssertFalse(other.typedOver("the", after: "I saw ", prefixIsWholeText: true), "only the start of one")
        XCTAssertEqual(other.verdict(on: "the bird", after: "I saw "), .free)
        XCTAssertEqual(other.verdict(on: "the", after: "I saw "), .free)
    }

    func testNothingWithoutWords() {
        var memory = SuggestionRejections()
        memory.turnDown(" ...", after: "Well", prefixIsWholeText: true)
        memory.turnDown("", after: "Well", prefixIsWholeText: true)
        memory.typedOver(" ...", after: "Well", prefixIsWholeText: true)
        XCTAssertTrue(memory.isEmpty)
    }

    func testOneOffTypeOversNeverPushOutANo() {
        var memory = SuggestionRejections()
        memory.turnDown("the cat", after: "I saw ", prefixIsWholeText: true)
        let typeOvers = SuggestionRejections.maximumTypeOvers + 1
        for index in 0..<typeOvers {
            memory.typedOver("word\(index) more", after: "Sentence \(index) goes ", prefixIsWholeText: true)
        }
        XCTAssertEqual(memory.verdict(on: "the cat", after: "I saw "), .turnedDown, "type-overs have their own room")
        XCTAssertFalse(memory.typedOver("word0 more", after: "Sentence 0 goes ", prefixIsWholeText: true),
                       "the oldest type-over was forgotten: this one counts from one again")
        XCTAssertTrue(memory.typedOver("word\(typeOvers - 1) more", after: "Sentence \(typeOvers - 1) goes ",
                                       prefixIsWholeText: true))
    }

    func testBounded() {
        var memory = SuggestionRejections()
        for index in 0..<(SuggestionRejections.maximumEntries + 1) {
            memory.turnDown("word\(index)", after: "I saw ", prefixIsWholeText: true)
        }
        XCTAssertEqual(memory.verdict(on: "word0", after: "I saw "), .free, "the oldest is forgotten")
        XCTAssertEqual(memory.verdict(on: "word1", after: "I saw "), .turnedDown)
    }
}

@MainActor
final class EngineRejectionTests: XCTestCase {
    private func shows(_ h: EngineHarness) -> [String] {
        h.presenter.events.compactMap { if case .show(let text) = $0 { return text }; return nil }
    }

    /// Types `character` and waits for the request it starts.
    private func type(_ character: Character, in h: EngineHarness, request: Int, file: StaticString = #filePath,
                      line: UInt = #line) async {
        h.type(String(character))
        await waitFor(request: request, in: h, file: file, line: line)
    }

    /// Deletes the character before the caret and waits for the request that starts.
    private func delete(in h: EngineHarness, request: Int, file: StaticString = #filePath, line: UInt = #line) async {
        h.press(EngineHarness.delete)
        h.focus.before.removeLast()
        await waitFor(request: request, in: h, file: file, line: line)
    }

    private func waitFor(request: Int, in h: EngineHarness, file: StaticString, line: UInt) async {
        await h.waitUntil("request \(request)", file: file, line: line) { h.backend.requests.count == request }
        await h.settle()
    }

    func testEscapeTurnsItDownAtThatSpot() async {
        let h = EngineHarness(replies: [["the", " cat"], [], ["the", " cat"], [], ["a", " dog"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough, "Esc still reaches the app")
        XCTAssertFalse(h.presenter.isVisible)

        await type("x", in: h, request: 2)
        await delete(in: h, request: 3)
        XCTAssertEqual(h.focus.before, "I saw ")
        XCTAssertFalse(h.presenter.isVisible, "back at the spot, the model says the same and it stays away")

        await type("y", in: h, request: 4)
        await delete(in: h, request: 5)
        XCTAssertEqual(shows(h), ["the", "a"], "another suggestion at that spot still shows")
    }

    func testAnotherSuggestionWithTheSameFirstWordStillShows() async {
        let h = EngineHarness(replies: [["the", " cat"], [], ["the", " dog"], [], ["the"], [], ["the", " cat", " sat"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        await type("x", in: h, request: 2)
        await delete(in: h, request: 3)
        XCTAssertEqual(shows(h), ["the", "the dog"], "\"the\" waited for the rest of the stream: another suggestion")
        XCTAssertEqual(h.stats.shownWords, [2, 2])

        await type("y", in: h, request: 4)
        await delete(in: h, request: 5)
        XCTAssertEqual(shows(h), ["the", "the dog", "the"], "the stream ended on its first word only")

        await type("z", in: h, request: 6)
        await delete(in: h, request: 7)
        XCTAssertEqual(shows(h), ["the", "the dog", "the"], "all of it and more: still the same no")
    }

    func testInsideAWordAnotherContinuationOfTheSameEndingShows() async {
        let h = EngineHarness(replies: [["eeting", " tomorrow"], [], ["eeting", " to", " Friday"]],
                              knownWords: ["let's", "move", "the", "meeting"])
        h.type("Let's move the m")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        await type("x", in: h, request: 2)
        await delete(in: h, request: 3)
        XCTAssertEqual(shows(h), ["eeting", "eeting to Friday"])
    }

    func testEscapeThenASpaceIsTheSameNo() async {
        let h = EngineHarness(replies: [[" the", " cat"], ["the", " cat"], ["he", " cat"]])
        h.type("I saw")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        await type(" ", in: h, request: 2)
        XCTAssertEqual(shows(h), [" the"], "not after the space either")
        await type("t", in: h, request: 3)
        XCTAssertEqual(shows(h), [" the", "he cat"],
                       "a letter of it typed: the user writes it, and asks anew (\"he\" alone waits for the next word)")
    }

    func testTypingOverItTwiceTurnsItDownButASlipDoesNot() async {
        let h = EngineHarness(replies: [["the", " cat"], [], ["the", " cat"], [], [], [], ["the", " cat"],
                                        [], [], [], ["the", " cat"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }

        // A slip: typed over, then deleted at once.
        await type("x", in: h, request: 2)
        await delete(in: h, request: 3)
        XCTAssertEqual(shows(h), ["the", "the"])

        // Typed over and kept: once is no "no".
        await type("a", in: h, request: 4)
        await type(" ", in: h, request: 5)
        await delete(in: h, request: 6)
        await delete(in: h, request: 7)
        XCTAssertEqual(h.focus.before, "I saw ")
        XCTAssertEqual(shows(h), ["the", "the", "the"])

        // Typed over and kept a second time: now it is.
        await type("b", in: h, request: 8)
        await type("c", in: h, request: 9)
        await delete(in: h, request: 10)
        await delete(in: h, request: 11)
        XCTAssertEqual(h.focus.before, "I saw ")
        XCTAssertEqual(shows(h), ["the", "the", "the"])
    }

    func testASlipDoesNotCountEvenAsAShortcutOrAWordDelete() async {
        let h = EngineHarness(replies: [["the", " cat"], [], [], ["the", " cat"], [], ["the", " cat"], [], [], [],
                                        ["the", " cat"]])
        let commandZ = KeyStroke(keyCode: 6, characters: "z", modifiers: [.command], isRepeat: false)
        let optionDelete = KeyStroke(keyCode: 51, characters: nil, modifiers: [.option], isRepeat: false)
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }

        // Typed over, then taken back with ⌘Z.
        await type("x", in: h, request: 2)
        h.press(commandZ)
        h.focus.before.removeLast()
        await type("y", in: h, request: 3)
        await delete(in: h, request: 4)
        XCTAssertEqual(shows(h), ["the", "the"])

        // Typed over, then taken back with ⌥Delete.
        await type("x", in: h, request: 5)
        h.press(optionDelete)
        h.focus.before.removeLast()
        await waitFor(request: 6, in: h, file: #filePath, line: #line)
        XCTAssertEqual(shows(h), ["the", "the", "the"])

        // Typed over and kept, once: had either slip counted, this would be the second "no".
        await type("z", in: h, request: 7)
        await type(" ", in: h, request: 8)
        await delete(in: h, request: 9)
        await delete(in: h, request: 10)
        XCTAssertEqual(h.focus.before, "I saw ")
        XCTAssertEqual(shows(h), ["the", "the", "the", "the"])
    }

    func testEscapeOnATypoFixTurnsDownNoCompletion() async {
        let h = EngineHarness(replies: [[], ["the", " cat"]], guesses: ["teh": ["the"]])
        h.type("I saw teh ")
        await h.waitUntil("typo shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)

        await type("x", in: h, request: 1)
        await delete(in: h, request: 2)
        XCTAssertEqual(h.focus.before, "I saw teh ")
        XCTAssertEqual(shows(h), ["the"], "the fix's \"the \" was no completion the user turned down")
    }

    func testAnotherFieldInTheSameAppStartsOver() async {
        let h = EngineHarness(replies: [["the", " cat"], ["the", " cat"], ["the", " cat"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        h.monitor.onCaretMayHaveMoved?()
        h.focus.element = AXUIElementCreateApplication(9999)
        h.focus.before = "I saw"
        await type(" ", in: h, request: 2)
        XCTAssertEqual(shows(h), ["the", "the"], "turned down in the other field of this app only")

        h.monitor.onCaretMayHaveMoved?()
        h.focus.element = nil
        h.focus.before = "I saw"
        await type(" ", in: h, request: 3)
        XCTAssertEqual(shows(h), ["the", "the", "the"], "forgotten when the user left that field")
    }

    func testPausingOrStoppingForgetsWhatWasTurnedDown() async {
        let h = EngineHarness(replies: [["the", " cat"], ["the", " cat"], ["the", " cat"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        h.preferences.pausedUntil = Date().addingTimeInterval(60)
        h.engine.dismissSuggestion()
        h.preferences.pausedUntil = nil
        h.focus.before = "I saw"
        await type(" ", in: h, request: 2)
        XCTAssertEqual(shows(h), ["the", "the"], "paused: nothing of the field is kept")

        h.press(EngineHarness.escape)
        h.engine.stop()
        h.engine.start()
        h.focus.before = "I saw"
        await type(" ", in: h, request: 3)
        XCTAssertEqual(shows(h), ["the", "the", "the"], "stopped: nothing of the field is kept")
    }

    func testAnotherAppForgetsWhatWasTurnedDown() async {
        let h = EngineHarness(replies: [["the", " cat"], ["the", " cat"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        // Away to another app and back, without typing there.
        h.focus.bundleID = "com.apple.Notes"
        h.monitor.onCaretMayHaveMoved?()
        h.focus.bundleID = "com.apple.TextEdit"
        h.monitor.onCaretMayHaveMoved?()
        h.focus.before = "I saw"
        await type(" ", in: h, request: 2)
        XCTAssertEqual(shows(h), ["the", "the"])
    }

    func testAnotherFieldStartsOver() async {
        let h = EngineHarness(replies: [["the", " cat"], ["the", " cat"], ["the", " cat"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        h.monitor.onCaretMayHaveMoved?()
        h.focus.pid = 4343
        h.focus.before = "I saw"
        await type(" ", in: h, request: 2)
        XCTAssertEqual(shows(h), ["the", "the"], "turned down in the other field only")

        // What was turned down dies with its field: nothing is kept for when the user comes back.
        h.monitor.onCaretMayHaveMoved?()
        h.focus.pid = 4242
        h.focus.before = "I saw"
        await type(" ", in: h, request: 3)
        XCTAssertEqual(shows(h), ["the", "the", "the"])
    }

    func testTypingThroughWithASmallLetterOrAnotherQuoteKeepsTheSuggestion() async {
        let h = EngineHarness(replies: [["I’ll", " be", " there"]])
        h.type("yes and ")
        await h.waitUntil("shown") { h.stats.shownWords == [3] }

        XCTAssertEqual(h.press(KeyStroke(keyCode: 0, characters: "i", modifiers: [], isRepeat: false)), .passThrough)
        await h.waitUntil("the rest follows the caret") { h.presenter.events.last == .update("’ll be there") }
        h.type("'")
        await h.waitUntil("through the apostrophe") { h.presenter.events.last == .update("ll be there") }
        XCTAssertTrue(h.presenter.isVisible)
        XCTAssertEqual(h.backend.requests.count, 1, "typing through asks nothing")

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("accepted") { h.focus.before == "yes and i'll" }
        XCTAssertEqual(h.inserter.inserted, ["ll"])
    }

    func testACapitalOverASmallLetterAsksAgain() async {
        let h = EngineHarness(replies: [["it", " was", " late"], [" think"]])
        h.type("And then ")
        await h.waitUntil("shown") { h.stats.shownWords == [3] }

        h.type("I")
        await h.waitUntil("asked again") { h.backend.requests.count == 2 }
        await h.waitUntil("the new one shows") { h.presenter.events.last == .show(" think") }
        XCTAssertEqual(h.focus.before, "And then I", "\"I\" is the word, not the start of \"it\"")
    }
}
