import XCTest
@testable import Tabbit

/// The value floor: a model suggestion that only finishes the word being typed is shown once it adds three letters or
/// digits, or comes with the next word.
final class ValueFloorTests: XCTestCase {
    private func worth(_ prefix: String, _ suggestion: String) -> Bool {
        ValueFloor.isWorthShowing(suggestion, after: prefix)
    }

    func testAShortEndingOfTheTypedWordIsNotWorthShowing() {
        XCTAssertFalse(worth("See you on Tuesday", "s"))
        XCTAssertFalse(worth("I will be late", "r"))
        XCTAssertFalse(worth("My na", "me"))
        XCTAssertFalse(worth("Thank", "s."), "punctuation adds no letters")
        XCTAssertFalse(worth("I don", "'t"))
        XCTAssertFalse(worth("Room 1", "5"))
        XCTAssertFalse(worth("I will be late", "r, "), "trailing punctuation and space are no next word")
        XCTAssertFalse(worth("I will be late", "r —"))
    }

    func testThreeLettersOrDigitsAreEnough() {
        XCTAssertTrue(worth("see the attached invo", "ice"))
        XCTAssertTrue(worth("the doc", "ument"))
        XCTAssertTrue(worth("We are meet", "ing."))
        XCTAssertTrue(worth("Room 1", "204"))
        XCTAssertTrue(worth("Grüsse aus Zür", "ich"))
        XCTAssertTrue(worth("the e", "-mail"))
    }

    func testTheNextWordMakesItWorthShowing() {
        XCTAssertTrue(worth("My na", "me is"))
        XCTAssertTrue(worth("I will be late", "r today"))
        XCTAssertTrue(worth("I will be late", "r, sorry"))
        XCTAssertTrue(worth("See you on Tuesday", "s at 3"))
    }

    func testSuggestionsThatDoNotFinishAWordAreLeftAlone() {
        XCTAssertTrue(worth("I will ", "be"), "after a space")
        XCTAssertTrue(worth("Thanks, ", "I"))
        XCTAssertTrue(worth("I will", " be"), "a new word after a finished one")
        XCTAssertTrue(worth("", "Hi"), "an empty field")
        XCTAssertTrue(worth("She said '", "no"), "an opening quote is no word being typed")
    }

    func testAHyphenOrColonInsideAWordDoesNotEndIt() {
        XCTAssertFalse(worth("Let me re-", "do"))
        XCTAssertFalse(worth("a co-", "op"))
        XCTAssertFalse(worth("See you at 10:", "30"))
        XCTAssertTrue(worth("See you at 10:", "30 tomorrow"))
        XCTAssertTrue(worth("a well-", "known"))
        XCTAssertTrue(worth("Sam -", "ok"), "a dash between words")
    }

    func testWordsInScriptsWithoutSpacesCountAsNextWords() {
        XCTAssertTrue(worth("你好", "吗？"))
        XCTAssertTrue(worth("我们明天", "见面"))
        XCTAssertTrue(worth("今日は", "雨"))
        XCTAssertTrue(worth("I love Tabbit", "的"))
    }

    func testAfterAnElidedWordComesTheNextWord() {
        XCTAssertTrue(worth("Hier j’", "ai"))
        XCTAssertTrue(worth("Je pense qu'", "il"))
        XCTAssertTrue(worth("Qui c’", "è"))
        XCTAssertFalse(worth("I don'", "t"), "an English contraction finishes the word")
        XCTAssertFalse(worth("I’", "m"))
        XCTAssertFalse(worth("Wie geht’", "s"))
    }
}

/// The floor in the engine: where streamed text is first shown, for every backend; never for what is known for sure,
/// and never for a ghost that is already on screen.
@MainActor
final class EngineValueFloorTests: XCTestCase {
    func testAShortEndingAloneIsNeverShown() async {
        let h = EngineHarness(replies: [["me"]])
        h.type("My na")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
        XCTAssertTrue(h.stats.shownWords.isEmpty, "not counted as shown")
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "nothing to accept: Tab is the app's again")
    }

    /// `FakeBackend` sends each piece as it is. The real backends hold a dangling word such as " is" back until the word
    /// after it is in (`ContinuationFilter`), so there "me is Alex." shows at once (`InferenceLocalServerTests`).
    func testAShortEndingShowsOnceTheNextWordStreamsIn() async {
        let h = EngineHarness(replies: [["me", " is", " Alex."]])
        h.backend.delayBeforeEachPiece = .milliseconds(20)
        h.type("My na")
        await h.waitUntil("the stream finished") { h.stats.shownWords == [3] }
        XCTAssertEqual(h.presenter.events, [.show("me is"), .update("me is Alex.")], "\"me\" never flashes first")
    }

    func testThreeLettersShowAtOnce() async {
        let h = EngineHarness(replies: [["ame"]])
        h.type("My n")
        await h.waitUntil("shown") { h.stats.shownWords == [1] }
        XCTAssertEqual(h.presenter.events, [.show("ame")])
    }

    func testEveryBackendHasTheFloor() async {
        for kind in ProviderKind.allCases {
            let short = EngineHarness(replies: [["me"]])
            short.backend.kind = kind
            short.type("My na")
            await short.waitUntil("asked") { short.backend.requests.count == 1 }
            await short.settle()
            XCTAssertTrue(short.presenter.events.isEmpty, "\(kind)")

            let longer = EngineHarness(replies: [["me", " is"]])
            longer.backend.kind = kind
            longer.type("My na")
            await longer.waitUntil("shown") { longer.presenter.isVisible }
            XCTAssertEqual(longer.presenter.events, [.show("me is")], "\(kind)")
        }
    }

    func testAChatReplyJoinedToTheTypedWordIsMeasuredWithoutItsSpace() async {
        let h = EngineHarness(replies: [[" me"]])
        h.backend.kind = .apple
        h.type("My na")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty, "\"na\" + \" me\" is \"name\": two letters, no next word")
    }

    func testAChatReplyJoinedOnAHeldBackEndingStaysJoinedAsTheNextWordComesIn() async {
        let h = EngineHarness(replies: [[" me", " is", " Alex."]])
        h.backend.kind = .apple
        h.type("My na")
        await h.waitUntil("the stream finished") { h.stats.shownWords == [3] }
        XCTAssertEqual(h.presenter.events, [.show("me is"), .update("me is Alex.")])
    }

    func testAHeldBackEndingThatMakesNoWordStaysHiddenAsTheNextWordComesIn() async {
        let h = EngineHarness(replies: [["ft", " is", " closed."]],
                              knownWords: ["office", "of", "the", "out", "be", "will", "i", "is", "closed"])
        h.focus.before = LanguageSamples.english + " I will be out of the of"
        h.type("f")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty, "\"offft\" is no word, however much comes after it")
    }

    func testAGhostOnScreenStaysWhileTypedThroughAndPartlyAccepted() async {
        let h = EngineHarness(replies: [["me is Alex."]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("the rest follows the caret") { h.presenter.events.last == .update(" is Alex.") }
        h.type(" is Ale")
        await h.waitUntil("typed through to the last letter") { h.presenter.events.last == .update("x.") }
        XCTAssertTrue(h.presenter.isVisible, "a ghost on screen stays, however little of it is left")
        XCTAssertEqual(h.backend.requests.count, 1)

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow, "and Tab still takes it")
        await h.waitUntil("taken") { h.focus.before == "My name is Alex." }
        XCTAssertEqual(h.inserter.inserted, ["me", "x."])
    }

    func testAThreeLetterEndingTypedDownToOneLetterStays() async {
        let h = EngineHarness(replies: [["ame"], []])
        h.type("My n")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.type("am")
        await h.waitUntil("typed through") { h.presenter.events.last == .update("e") }
        XCTAssertTrue(h.presenter.isVisible)
        XCTAssertEqual(h.backend.requests.count, 1, "typing along never asks the model again")
        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("taken") { h.focus.before == "My name" }
    }

    // MARK: Known for sure: no floor

    func testALearnedPhraseThatOnlyFinishesTheWordStillShows() async {
        let h = EngineHarness(replies: [])
        h.backend.isReady = false
        h.preferences.learnedPhrases = ["Thanks for the quick reply."]
        h.type("Hi Sam, thanks for the quick rep")
        await h.waitUntil("the phrase shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("ly.")])
    }

    func testAnAboutMeDetailThatOnlyFinishesTheWordStillShows() async {
        let h = EngineHarness(replies: [["m"]])
        h.preferences.setAboutMe("alex.muster@example.com", for: .email)
        h.type("write to alex.muster@example.co")
        await h.waitUntil("the rest of the email shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("m")])
        XCTAssertTrue(h.backend.requests.isEmpty, "the detail, not the model")
    }
}
