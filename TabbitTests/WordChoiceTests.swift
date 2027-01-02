import AppKit
import XCTest
@testable import Tabbit

final class WordChoiceSearchTests: XCTestCase {
    private typealias Model = [[Int32]: [(token: Int32, text: String, probability: Float)]]

    private func words(_ model: Model, healing: String = "", maxSteps: Int = 16) -> [String] {
        var search = WordChoiceSearch()
        search.maxSteps = maxSteps
        return search.words(healing: healing) { path, _ in
            (model[path] ?? []).map {
                WordChoiceSearch.Next(token: $0.token, bytes: Array($0.text.utf8), probability: $0.probability, endsText: $0.text.isEmpty)
            }
        }
    }

    func testWordsOfSeveralTokensAreRankedByTheWholeWord() {
        let model: Model = [
            []: [(1, " some", 0.5), (2, " you", 0.4), (3, ".", 0.1)],
            [1]: [(4, "thing", 0.7), (5, " of", 0.3)],
            [1, 4]: [(6, " is", 1)],
            [2]: [(7, " can", 0.9), (8, "", 0.1)],
        ]
        XCTAssertEqual(words(model), [" you", " something", " some"])
    }

    func testTheTypedWordIsLeftOut() {
        let model: Model = [
            []: [(1, " some", 0.6), (2, " so", 0.4)],
            [1]: [(3, "thing", 0.9), (4, " day", 0.1)],
            [1, 3]: [(5, ".", 1)],
            [2]: [(6, " we", 1)],
        ]
        XCTAssertEqual(words(model, healing: " s"), ["omething", "o", "ome"])
    }

    func testNumbersMarksAndUnlikelyWordsAreNotListed() {
        let model: Model = [
            []: [(1, " we", 0.8), (2, " 42", 0.1), (3, "!", 0.05), (4, " zebra", 0.001)],
            [1]: [(5, " go", 1)],
            [4]: [(5, " go", 1)],
        ]
        XCTAssertEqual(words(model), [" we"])
    }

    func testNothingIsListedWhenANumberIsLikely() {
        func words(_ next: [(String, Float)], healing: String = "", after space: [(String, Float)] = []) -> [String] {
            WordChoiceSearch(maxNumberChance: 0.3).words(healing: healing) { path, _ in
                let tokens = path.isEmpty ? next : path == [1] && !space.isEmpty ? space : [(".", 1)]
                return tokens.enumerated().map {
                    WordChoiceSearch.Next(token: Int32($0.offset + 1), bytes: Array($0.element.0.utf8), probability: $0.element.1)
                }
            }
        }
        XCTAssertEqual(words([(" noon", 0.5), (" 7", 0.1), (" 8", 0.1)]), [" noon"])
        XCTAssertEqual(words([(" noon", 0.5), (" 7", 0.2), (" 8", 0.2)]), [], "digits count together")
        XCTAssertEqual(words([(" ", 0.4), (" noon", 0.6)], after: [("1", 0.5), ("7", 0.4)]), [], "the space is a token of its own")
        XCTAssertEqual(words([(" ", 0.4), (" noon", 0.6)], healing: " ", after: [("1", 0.5), ("7", 0.4)]), [], "the space is typed")
        XCTAssertEqual(words([("10", 0.4), ("1st", 0.6)], healing: "1"), [], "the number goes on")
        XCTAssertEqual(words([(" ten", 0.2), (" five", 0.2), (" the", 0.5)]), [], "numbers in words count too")
        let full = ["a", "b", "c", "d", "e"].map { (" " + $0, Float(0.13)) }
        XCTAssertEqual(words([(" ", 0.35)] + full, after: [("1", 0.95)]), [], "seen before the list is full")
    }

    func testNothingIsListedWhenTheWordsAreUnlikelyTogether() {
        let next = [(" we", Float(0.2)), (" you", 0.1)].enumerated().map {
            WordChoiceSearch.Next(token: Int32($0.offset + 1), bytes: Array($0.element.0.utf8), probability: $0.element.1)
        }
        func words(_ minChance: Float) -> [String] {
            WordChoiceSearch(minChance: minChance).words(healing: "") { path, _ in
                path.isEmpty ? next : [WordChoiceSearch.Next(token: 9, bytes: Array(" go".utf8), probability: 1)]
            }
        }
        XCTAssertEqual(words(0.25), [" we", " you"])
        XCTAssertEqual(words(0.35), [])
    }

    func testTheWorkIsBounded() {
        var calls = 0
        let found = WordChoiceSearch(maxSteps: 4).words(healing: "") { _, _ in
            calls += 1
            return [WordChoiceSearch.Next(token: 1, bytes: Array("a".utf8), probability: 1)]
        }
        XCTAssertEqual(found, [])
        XCTAssertEqual(calls, 4)
    }
}

@MainActor
final class EngineWordChoiceTests: XCTestCase {
    private static let digits: [UInt16] = [18, 19, 20, 21, 23]

    private func control(_ number: Int) -> KeyStroke {
        KeyStroke(keyCode: Self.digits[number - 1], characters: String(number), modifiers: [.control], isRepeat: false)
    }

    private func plain(_ number: Int, modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> KeyStroke {
        KeyStroke(keyCode: Self.digits[number - 1], characters: String(number), modifiers: modifiers, isRepeat: isRepeat)
    }

    private func harnessShowingChoices(grace: TimeInterval = 0, typing typed: String = "My na", holding held: String? = nil,
                                       then rest: String = "") async -> EngineHarness {
        let h = EngineHarness(replies: [["me is Alex."], [" is big"]], knownWords: ["my", "name", "nation", "navy", "is", "alex", "big"],
                              choiceNumberGrace: grace)
        // On by default on Swiss Macs, where a word in an unknown language may be dialect and is not checked.
        h.preferences.swissSpelling = false
        h.backend.choices = ["me", "tion", "vy", "qq"]
        h.type(typed)
        if let held { _ = h.press(KeyStroke(keyCode: 0, characters: held, modifiers: [], isRepeat: true)) }
        h.type(rest)
        await h.waitUntil("the choices are listed") { !h.presenter.choices.isEmpty }
        return h
    }

    func testAPauseListsWholeWordsWithTheSuggestedOneFirst() async {
        let h = await harnessShowingChoices()
        XCTAssertEqual(h.presenter.choices, ["name", "nation", "navy"], "no doubles, no made-up words")
        XCTAssertEqual(h.backend.choiceRequests.map(\.prefix), ["My na"])
    }

    func testControlTwoTakesTheSecondWordAndEscTakesItBack() async {
        let h = await harnessShowingChoices()
        XCTAssertEqual(h.press(control(2)), .swallow)
        await h.waitUntil("the word is in") { h.focus.before == "My nation" }
        XCTAssertTrue(h.presenter.choices.isEmpty)
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 3)])
        await h.waitUntil("the next suggestion follows the new word") { h.backend.requests.last?.prefix == "My nation" }

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("taken back") { h.focus.before == "My na" }
    }

    func testControlOneKeepsTheRestOfTheSuggestion() async {
        let h = await harnessShowingChoices()
        XCTAssertEqual(h.press(control(1)), .swallow)
        await h.waitUntil("the rest stays") { h.presenter.events.last == .update(" is Alex.") }
        XCTAssertEqual(h.focus.before, "My name")
        XCTAssertEqual(h.backend.requests.count, 1)
    }

    func testAPlainNumberTakesItsWordAndEscTakesItBack() async {
        // The top row, a French keyboard's Shift with the digit, the keypad.
        for key in [plain(2), plain(2, modifiers: .shift),
                    KeyStroke(keyCode: 84, characters: "2", modifiers: .numericPad, isRepeat: false)] {
            let h = await harnessShowingChoices()
            XCTAssertEqual(h.press(key), .swallow)
            await h.waitUntil("the word is in") { h.focus.before == "My nation" }
            XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
            await h.waitUntil("taken back") { h.focus.before == "My na" }
        }
    }

    private func assertTypes(_ key: KeyStroke, _ h: EngineHarness, line: UInt = #line) async {
        let before = h.focus.before
        XCTAssertEqual(h.press(key), .passThrough, line: line)
        XCTAssertTrue(h.presenter.choices.isEmpty, line: line)
        await h.waitUntil("asked again with the number", line: line) { h.backend.requests.last?.prefix == before + key.characters! }
        XCTAssertTrue(h.inserter.inserted.isEmpty, line: line)
    }

    func testANumberThatIsNotListedOrComesTooSoonTypes() async {
        await assertTypes(plain(4), await harnessShowingChoices())
        await assertTypes(plain(2), await harnessShowingChoices(grace: 60))
        await assertTypes(plain(2), await harnessShowingBareChoices(grace: 60))
        await assertTypes(plain(2, isRepeat: true), await harnessShowingChoices())
        await assertTypes(plain(2, modifiers: .option), await harnessShowingChoices())
    }

    func testControlAndANumberNeedsNoGrace() async {
        let h = await harnessShowingChoices(grace: 60)
        XCTAssertEqual(h.press(control(2)), .swallow)
    }

    func testAfterEscANumberTypes() async {
        for h in [await harnessShowingChoices(), await harnessShowingBareChoices()] {
            XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)
            await assertTypes(plain(2), h)
        }
    }

    func testASuggestedNumberListsNothing() async {
        let h = EngineHarness(replies: [["10 with Anna."]], knownWords: ["we", "meet", "at", "noon", "lunch"])
        h.preferences.swissSpelling = false
        h.backend.choices = ["noon", "lunch"]
        h.type("We meet at ")
        await h.waitUntil("the choices are in") { !h.backend.choiceRequests.isEmpty }
        await h.settle()
        XCTAssertTrue(h.presenter.isVisible)
        XCTAssertTrue(h.presenter.choices.isEmpty)
    }

    func testNoWordsFromTheModelListNothing() async {
        let h = EngineHarness(replies: [["noon with Anna."]], knownWords: ["we", "meet", "at", "noon"])
        h.type("We meet at ")
        await h.waitUntil("the model was asked") { !h.backend.choiceRequests.isEmpty }
        await h.settle()
        XCTAssertTrue(h.presenter.isVisible)
        XCTAssertTrue(h.presenter.choices.isEmpty, "not the suggested word alone")
    }

    func testAHalfTypedNumberListsNothing() async {
        for typed in ["We meet at 1", "We meet at 10:"] {
            let h = EngineHarness(replies: [[" noon with Anna."]], knownWords: ["we", "meet", "at", "noon", "lunch", "with"])
            h.preferences.swissSpelling = false
            h.backend.choices = [" noon", " lunch"]
            h.type(typed)
            await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
            await h.settle()
            XCTAssertTrue(h.presenter.choices.isEmpty, typed)
        }
    }

    func testAHeldNumberTakesOneWordAndTypesNothing() async {
        let h = await harnessShowingChoices()
        XCTAssertEqual(h.press(plain(2)), .swallow)
        XCTAssertEqual(h.press(plain(2, isRepeat: true)), .swallow)
        await h.waitUntil("the word is in") { h.focus.before == "My nation" }
        XCTAssertEqual(h.press(plain(2, isRepeat: true)), .swallow)
        XCTAssertEqual(h.press(EngineHarness.escape), .swallow, "the held key does not make the word final")
        await h.waitUntil("taken back") { h.focus.before == "My na" }
        XCTAssertEqual(h.press(plain(2)), .passThrough, "pressed again it types")
    }

    func testANumberTypesWhileTheListIsOnAnotherDesktop() async {
        for h in [await harnessShowingChoices(), await harnessShowingBareChoices()] {
            h.presenter.isOnAnotherDesktop = true
            await assertTypes(plain(2), h)
        }
    }

    func testANumberAfterAHeldLetterPicksItsAccent() async {
        let h = await harnessShowingChoices(typing: "My n", holding: "a")
        await assertTypes(plain(2), h)
        let released = await harnessShowingChoices(typing: "M", holding: "y", then: " na")
        XCTAssertEqual(released.press(plain(2)), .swallow)
    }

    func testANumberThatIsNotListedReachesTheApp() async {
        let h = await harnessShowingChoices()
        XCTAssertEqual(h.press(control(4)), .passThrough)
        let idle = EngineHarness(replies: [])
        XCTAssertEqual(idle.press(control(1)), .passThrough)
    }

    func testTypingOnTakesTheListAwayUntilTheNextPause() async {
        let h = await harnessShowingChoices()
        h.type("me")
        XCTAssertTrue(h.presenter.choices.isEmpty)
        h.backend.choices = [" is", " big"]
        await h.waitUntil("listed again for the next word") { h.presenter.choices == ["is", "big"] }
        XCTAssertEqual(h.backend.choiceRequests.last?.prefix, "My name")
    }

    private func harnessShowingBareChoices(grace: TimeInterval = 0) async -> EngineHarness {
        let h = EngineHarness(replies: [[]], knownWords: ["we", "meet", "on", "monday", "friday"], choiceNumberGrace: grace)
        h.preferences.swissSpelling = false
        h.backend.choices = ["Monday", "Friday"]
        h.type("We meet on ")
        await h.waitUntil("the choices are listed") { h.presenter.choices == ["Monday", "Friday"] }
        return h
    }

    func testWithoutASuggestionAPauseStillListsWords() async {
        let h = await harnessShowingBareChoices()
        XCTAssertFalse(h.presenter.isVisible)
        XCTAssertEqual(h.press(control(2)), .swallow)
        await h.waitUntil("the word is in") { h.focus.before == "We meet on Friday" }
        XCTAssertTrue(h.presenter.choices.isEmpty)
        XCTAssertEqual(h.stats.accepted.count, 1)
        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("taken back") { h.focus.before == "We meet on " }
    }

    func testAPlainNumberTakesAWordWithoutASuggestion() async {
        let h = await harnessShowingBareChoices()
        XCTAssertEqual(h.press(plain(1)), .swallow)
        XCTAssertEqual(h.press(plain(1, isRepeat: true)), .swallow)
        await h.waitUntil("the word is in") { h.focus.before == "We meet on Monday" }
    }

    func testTabKeepsItsMeaningWithoutASuggestion() async {
        let h = await harnessShowingBareChoices()
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough)
        XCTAssertTrue(h.presenter.choices.isEmpty)
    }

    func testEscStopsListsWithoutASuggestionInThisField() async {
        let h = await harnessShowingBareChoices()
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)
        XCTAssertTrue(h.presenter.choices.isEmpty)
        let asked = h.backend.choiceRequests.count
        h.type("a ")
        await h.waitUntil("the model was asked again") { h.backend.requests.last?.prefix == "We meet on a " }
        await h.settle()
        XCTAssertEqual(h.backend.choiceRequests.count, asked)
    }

    func testNoListWithoutASuggestionAtASentenceStartOrMidLine() async {
        let h = EngineHarness(replies: [])
        h.backend.choices = ["Monday", "Friday"]
        h.type("We meet. ")
        h.focus.after = "or later"
        h.type("On ")
        await h.waitUntil("the model was asked") { h.backend.requests.last?.prefix == "We meet. On " }
        await h.settle()
        XCTAssertTrue(h.backend.choiceRequests.isEmpty)
    }

    func testSwitchedOffAsksForNothing() async {
        let h = EngineHarness(replies: [["me is Alex."]])
        h.preferences.showWordChoices = false
        h.backend.choices = ["me", "vy"]
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        await h.settle()
        XCTAssertTrue(h.backend.choiceRequests.isEmpty)
        XCTAssertTrue(h.presenter.choices.isEmpty)
    }
}
