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
        XCTAssertTrue(memory.isTurnedDown("the cat sat", after: "I saw "))
        XCTAssertTrue(memory.isTurnedDown("the", after: "I saw "), "the first word streams in first")
        XCTAssertTrue(memory.isTurnedDown("the cat sat down", after: "I saw "))
        XCTAssertTrue(memory.isTurnedDown("The Cat", after: "i saw "), "letter case does not make it another one")
        XCTAssertFalse(memory.isTurnedDown("a dog", after: "I saw "), "something else there still shows")
        XCTAssertFalse(memory.isTurnedDown("them", after: "I saw "), "another word that starts the same")
        XCTAssertFalse(memory.isTurnedDown("the cat sat", after: "We saw "), "another spot")
    }

    func testFurtherAlongTheSameContinuation() {
        let memory = rejections(turningDown: " the cat", after: "I saw")
        XCTAssertTrue(memory.isTurnedDown("the cat", after: "I saw "), "Esc, then a space")
        XCTAssertTrue(memory.isTurnedDown("he cat", after: "I saw t"))
        XCTAssertTrue(memory.isTurnedDown("he", after: "I saw T"))
        XCTAssertTrue(memory.isTurnedDown("cat", after: "I saw the "))
        XCTAssertFalse(memory.isTurnedDown("dog", after: "I saw the "))
        XCTAssertFalse(memory.isTurnedDown("he cat", after: "I saw x"))
        XCTAssertFalse(memory.isTurnedDown("and", after: "I saw the cat "), "past its end")
    }

    func testQuotesAndApostrophesFold() {
        let memory = rejections(turningDown: "it’s fine", after: "Don’t worry, ")
        XCTAssertTrue(memory.isTurnedDown("it's fine", after: "Don't worry, "))
        XCTAssertTrue(memory.isTurnedDown("s fine", after: "Don't worry, it'"))
    }

    func testTheSpotIsTheEndOfTheTextOrAllOfIt() {
        let whole = rejections(turningDown: "there", after: "Hi ")
        XCTAssertTrue(whole.isTurnedDown("there", after: "Hi "))
        XCTAssertFalse(whole.isTurnedDown("there", after: "Oh Hi "), "\"Hi \" was all of it")

        let end = rejections(turningDown: "there", after: "Hi ", isWhole: false)
        XCTAssertTrue(end.isTurnedDown("there", after: "Oh Hi "), "only the end of a longer text was known")

        let start = String(repeating: "Lorem ipsum dolor. ", count: 6)
        let long = rejections(turningDown: "the cat", after: start + "And then I saw ")
        XCTAssertTrue(long.isTurnedDown("the cat", after: "Other words. " + start + "And then I saw "),
                      "only the last characters before the caret count")
        XCTAssertFalse(long.isTurnedDown("the cat", after: start + "And then we saw "))
    }

    func testTypingOverItOnceIsNoNo() {
        var memory = SuggestionRejections()
        XCTAssertFalse(memory.typedOver("the cat", after: "I saw ", prefixIsWholeText: true))
        XCTAssertFalse(memory.isTurnedDown("the cat", after: "I saw "))
        XCTAssertFalse(memory.typedOver("a dog", after: "I saw ", prefixIsWholeText: true), "another suggestion counts on its own")
        XCTAssertTrue(memory.typedOver("he cat", after: "I saw t", prefixIsWholeText: true),
                      "the same continuation, typed over a second time")
        XCTAssertTrue(memory.isTurnedDown("the cat", after: "I saw "))
        XCTAssertFalse(memory.isTurnedDown("a dog", after: "I saw "))
    }

    func testNothingWithoutWords() {
        var memory = SuggestionRejections()
        memory.turnDown(" ...", after: "Well", prefixIsWholeText: true)
        memory.turnDown("", after: "Well", prefixIsWholeText: true)
        XCTAssertTrue(memory.isEmpty)
    }

    func testBounded() {
        var memory = SuggestionRejections()
        for index in 0..<(SuggestionRejections.maximumEntries + 1) {
            memory.turnDown("word\(index)", after: "I saw ", prefixIsWholeText: true)
        }
        XCTAssertFalse(memory.isTurnedDown("word0", after: "I saw "), "the oldest is forgotten")
        XCTAssertTrue(memory.isTurnedDown("word1", after: "I saw "))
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

    func testEscapeThenASpaceIsTheSameNo() async {
        let h = EngineHarness(replies: [[" the", " cat"], ["the", " cat"], ["he", " cat"]])
        h.type("I saw")
        await h.waitUntil("shown") { h.stats.shownWords == [2] }
        h.press(EngineHarness.escape)

        await type(" ", in: h, request: 2)
        await type("t", in: h, request: 3)
        XCTAssertEqual(shows(h), [" the"], "neither after the space nor after its first letter")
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

    func testTypingThroughWithAnotherCaseOrQuoteKeepsTheSuggestion() async {
        let h = EngineHarness(replies: [["the", " team’s", " plan"]])
        h.type("I saw ")
        await h.waitUntil("shown") { h.stats.shownWords == [3] }

        XCTAssertEqual(h.press(KeyStroke(keyCode: 0, characters: "T", modifiers: [], isRepeat: false)), .passThrough)
        await h.waitUntil("the rest follows the caret") { h.presenter.events.last == .update("he team’s plan") }
        h.type("he team'")
        await h.waitUntil("through the apostrophe") { h.presenter.events.last == .update("s plan") }
        XCTAssertTrue(h.presenter.isVisible)
        XCTAssertEqual(h.backend.requests.count, 1, "typing through asks nothing")

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("accepted") { h.focus.before == "I saw The team's" }
        XCTAssertEqual(h.inserter.inserted, ["s"])
    }
}
