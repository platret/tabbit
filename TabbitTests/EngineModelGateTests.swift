import XCTest
@testable import Tabbit

/// Where the model is not asked (`RequestGate.modelRejection`), when a used-up suggestion asks for the next one, and
/// the check that a half-typed word is finished into a real one.
final class RequestGateModelTests: XCTestCase {
    func testWeakSpotsAreNotSentToTheModel() {
        XCTAssertEqual(RequestGate.modelRejection(prefix: "Hi Sarah,\n"), .lineStart)
        XCTAssertEqual(RequestGate.modelRejection(prefix: "Hi Sarah,\n\n  "), .lineStart, "spaces after the line break")
        XCTAssertEqual(RequestGate.modelRejection(prefix: "See you tomorrow!"), .finishedText)
        XCTAssertEqual(RequestGate.modelRejection(prefix: "I'll send it over by Friday."), .finishedText)
        XCTAssertEqual(RequestGate.modelRejection(prefix: "sounds great 👍"), .finishedText)
        XCTAssertEqual(RequestGate.modelRejection(prefix: "Hi "), .tooShort)
        XCTAssertEqual(RequestGate.modelRejection(prefix: "Ok. "), .tooShort)
    }

    func testTheModelIsAskedEverywhereElse() {
        XCTAssertNil(RequestGate.modelRejection(prefix: "Thanks for "))
        XCTAssertNil(RequestGate.modelRejection(prefix: "The meeting went well. "), "a space after the period: a new sentence may start")
        XCTAssertNil(RequestGate.modelRejection(prefix: "Tha"), "inside the first word: the model may finish it")
        XCTAssertNil(RequestGate.modelRejection(prefix: "the ", suffix: " is down again"), "words after the caret count")
        XCTAssertEqual(RequestGate.modelRejection(prefix: "the ", suffix: "\nis down again"), .tooShort, "only on the same line")
    }

    func testAFinishedFirstWordIsTooShort() {
        XCTAssertEqual(RequestGate.modelRejection(prefix: "Hello", typedWordIsComplete: true), .tooShort,
                       "nothing left to finish, and one word says too little")
        XCTAssertNil(RequestGate.modelRejection(prefix: "Hi there", typedWordIsComplete: true))
    }

    func testOnlyAWholeUsedUpSuggestionEndsOnAFinishedWord() {
        XCTAssertTrue(TextRules.endsWithFinishedWord("Can we move the meeting", suggestion: "eting"))
        XCTAssertTrue(TextRules.endsWithFinishedWord("Can we move the meeting", suggestion: " the meeting"))
        XCTAssertTrue(TextRules.endsWithFinishedWord("I don\u{2019}t", suggestion: "'t"), "smart quotes fold")
        XCTAssertFalse(TextRules.endsWithFinishedWord("Can we move the meetings", suggestion: "eting"),
                       "the field went on after the suggestion")
        XCTAssertFalse(TextRules.endsWithFinishedWord("My name is Alex,", suggestion: " is Alex,"), "no word at the caret")
        XCTAssertFalse(TextRules.endsWithFinishedWord("明天开会", suggestion: "开会"), "no word ends in a script without spaces")
        XCTAssertFalse(TextRules.endsWithFinishedWord("Can we move the meeting", suggestion: ""))
    }

    func testWhatLengthensTheWordBefore() {
        XCTAssertTrue(TextRules.lengthensWord("s to Friday"))
        XCTAssertTrue(TextRules.lengthensWord("-up call"))
        XCTAssertFalse(TextRules.lengthensWord(", see you"))
        XCTAssertFalse(TextRules.lengthensWord(" tomorrow"))
        XCTAssertFalse(TextRules.lengthensWord(""))
    }

    func testTheFirstWordMayOnlyBeFinished() {
        var finishing = ContinuationFilter(request: Self.request("Tha"))
        XCTAssertEqual(finishing.feed("nks for").text, "nks")
        XCTAssertTrue(finishing.isFinished, "one word at most")

        var guessing = ContinuationFilter(request: Self.request("Hi"))
        XCTAssertEqual(guessing.feed(" team,").text, "")
        XCTAssertEqual(guessing.finish().text, "", "the next word after a single typed word is a guess")
    }

    static func request(_ prefix: String, suffix: String = "") -> CompletionRequest {
        CompletionRequest(prefix: prefix, suffix: suffix, context: nil, vocabulary: [], maxWords: 4, appName: "", writerName: "")
    }
}

@MainActor
final class EngineModelGateTests: XCTestCase {
    func testTheModelIsNotAskedAtALineStartAfterFinishedTextOrOnOneWord() async {
        let h = EngineHarness(replies: [[" never"], [" never"], [" never"], [" asked"]])
        h.focus.before = "Hi Sarah,\n"
        h.type("\n")
        h.focus.before = "Thanks, see you"
        h.type("!")
        h.focus.before = ""
        h.type("Hi ")
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertFalse(h.presenter.isVisible)

        h.type("there ")
        await h.waitUntil("two words: asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].prefix, "Hi there ")
    }

    func testPhrasesStillWorkOnOneWordAndAtALineStart() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnedPhrases = ["Thanks for the quick reply."]
        h.focus.before = "Hi Sarah,\n\n"
        h.type("Thanks for")
        await h.waitUntil("the phrase shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show(" the quick reply."))
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testTyposAreStillFixedRightAfterOneWord() async {
        let h = EngineHarness(replies: [[]], guesses: ["teh": ["the"]])
        h.type("teh ")
        await h.waitUntil("the fix shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.typo(TypoFix(original: "teh ", corrected: "the "))])
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testAChainedRequestFollowsAcceptedTextThatEndsAClause() async {
        let h = EngineHarness(replies: [["me is Alex,"], [" and"]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("accepted") { h.focus.before == "My name is Alex," }
        await h.waitUntil("a comma does not end the sentence: the next suggestion is asked for") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].prefix, "My name is Alex,")
    }

    func testNoChainedRequestAfterAcceptingTextThatEndsASentence() async {
        let h = EngineHarness(replies: [["me is Alex."], [" And"]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("accepted") { h.focus.before == "My name is Alex." }
        await h.settle()
        XCTAssertEqual(h.backend.requests.count, 1, "what follows \".\" is a guess: wait for the next key")

        h.type(" ")
        await h.waitUntil("the next key asks") { h.backend.requests.count == 2 }
    }

    func testAChainedRequestFollowsMidSentence() async {
        let h = EngineHarness(replies: [["me is"], [" Alex"]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("the next suggestion is asked for at once") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].prefix, "My name is")
    }

    func testAHalfTypedWordMustBeFinishedIntoARealOne() async {
        let typed = LanguageSamples.english + " I will be out of the of"
        let known: Set<String> = ["office", "of", "the", "out", "be", "will", "i"]
        let made = EngineHarness(replies: [["ft"]], knownWords: known)
        made.focus.before = typed
        made.type("f")
        await made.waitUntil("asked") { made.backend.requests.count == 1 }
        XCTAssertEqual(made.backend.requests[0].language, .english)
        await made.settle()
        XCTAssertFalse(made.presenter.isVisible, "\"offft\" is no word")

        let real = EngineHarness(replies: [["ice"]], knownWords: known)
        real.focus.before = typed
        real.type("f")
        await real.waitUntil("\"office\" is shown") { real.presenter.events == [.show("ice")] }
    }
}

/// The fix round: the word check without a language, capitalised words, the brand name, and chat replies that
/// split the typed word.
@MainActor
final class EngineWordCheckTests: XCTestCase {
    private func harness(_ reply: [String], known: Set<String>, chat: Bool = false) -> EngineHarness {
        let h = EngineHarness(replies: [reply], knownWords: known)
        h.preferences.swissSpelling = false
        if chat { h.backend.kind = .apple }
        return h
    }

    private func shown(_ h: EngineHarness, typing text: String) async -> String? {
        h.type(text)
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        await h.settle()
        guard case .show(let shown)? = h.presenter.events.first else { return nil }
        return shown
    }

    func testWithoutALanguageTheUsersSpellingLanguagesDecide() async {
        let made = harness(["olol"], known: ["the"])
        let madeShown = await shown(made, typing: "haha lolol")
        XCTAssertNil(made.backend.requests[0].language)
        XCTAssertNil(madeShown, "\"lolololol\" is no word in any of the user's languages")

        let real = harness(["fice"], known: ["office"])
        let realShown = await shown(real, typing: "the of")
        XCTAssertEqual(realShown, "fice")
    }

    func testSwissDialectIsNotCheckedWhileTheLanguageIsUnknown() async {
        let h = EngineHarness(replies: [["acht"]], knownWords: [])
        h.preferences.swissSpelling = true
        let text = await shown(h, typing: "Guets Zn")
        XCTAssertEqual(text, "acht", "\"Znacht\" is in no dictionary")
    }

    func testACapitalisedWordCounts() async {
        let h = harness(["etes"], known: [])
        h.spellChecker.knownAsWritten = ["Kubernetes"]
        let text = await shown(h, typing: "deploy to kubern")
        XCTAssertEqual(text, "etes")
    }

    func testTabbitIsAWord() async {
        let h = harness(["it"], known: [])
        let text = await shown(h, typing: "I love Tabb")
        XCTAssertEqual(text, "it")
    }

    func testAChatReplyThatFinishesTheTypedWordIsJoinedToIt() async {
        let invoice = harness([" ice."], known: ["invoice", "ice"], chat: true)
        let joined = await shown(invoice, typing: "see the attached invo")
        XCTAssertEqual(joined, "ice.")
        XCTAssertEqual(invoice.presenter.events.count, 1)

        let birthday = harness([" day", " to", " you"], known: ["birthday", "day"], chat: true)
        let day = await shown(birthday, typing: "Happy birth")
        XCTAssertEqual(day, "day")
        await birthday.waitUntil("the rest follows without the space") { birthday.presenter.events.last == .update("day to you") }
    }

    func testTwoWordsThatAlsoMakeOneWordAreNotGuessed() async {
        // "may" + " be" is "maybe" or "may be": joining could write the wrong one, keeping the space the other.
        for (typed, reply, known): (String, String, Set<String>) in [("The package may", " be", ["may", "be", "maybe"]),
                                      ("Let me set", " up", ["set", "up", "setup"]),
                                      ("Happy birth", " day", ["birth", "day", "birthday"])] {
            let h = harness([reply, " delayed"], known: known, chat: true)
            let text = await shown(h, typing: typed)
            XCTAssertNil(text, "\(typed) + \(reply)")
        }
    }

    func testAChatReplyThatSplitsAnUnknownTypedWordIsNotShown() async {
        let h = harness([" sion"], known: [], chat: true)
        let text = await shown(h, typing: "we made a deci")
        XCTAssertNil(text)
    }

    func testAChatReplyAfterAFinishedWordStillGetsItsSpace() async {
        let will = harness([" be", " there"], known: ["will", "be"], chat: true)
        let text = await shown(will, typing: "I will")
        XCTAssertEqual(text, " be")
        let forgetting = harness([" getting", " back"], known: ["for", "forgetting", "getting"], chat: true)
        let getting = await shown(forgetting, typing: "Thanks for")
        XCTAssertEqual(getting, " getting", "a function word is never joined")
    }

    func testTheBuiltInModelAndLocalServersAreNotJoined() async {
        for kind in [ProviderKind.llama, .ollama, .lmStudio] {
            let h = harness([" day"], known: ["every", "everyday", "day"])
            h.backend.kind = kind
            let text = await shown(h, typing: "I run every")
            XCTAssertEqual(text, " day", "\(kind) continues the text: \" day\" is the model's own new word")
        }
    }

    func testACapitalIsNeverJoinedOn() async {
        let h = harness([" Is", " correct"], known: ["num", "numis"], chat: true)
        let text = await shown(h, typing: "Can you check the num")
        XCTAssertEqual(text, " Is", "\"numIs\" is no word")
    }
}

/// The request chained after a used-up suggestion says the word before the caret is finished
/// (`CompletionRequest.typedWordIsComplete`); a request for text the user typed never does.
@MainActor
final class EngineFinishedWordTests: XCTestCase {
    func testAcceptingTheWholeSuggestionMarksTheChainedRequest() async {
        let h = EngineHarness(replies: [["me is"], [" Alex"]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("chained") { h.backend.requests.count == 2 }
        XCTAssertFalse(h.backend.requests[0].typedWordIsComplete, "typed by the user")
        XCTAssertEqual(h.backend.requests[1].prefix, "My name is")
        XCTAssertTrue(h.backend.requests[1].typedWordIsComplete, "\"is\" ended the suggestion")
    }

    func testTabbingThroughTheWholeSuggestionMarksTheChainedRequest() async {
        let h = EngineHarness(replies: [["me is"], []])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("the rest follows the caret") { h.presenter.events.last == .update(" is") }
        XCTAssertEqual(h.backend.requests.count, 1)
        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("chained") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].prefix, "My name is")
        XCTAssertTrue(h.backend.requests[1].typedWordIsComplete)
    }

    func testTypingThroughToTheEndMarksTheChainedRequest() async {
        let h = EngineHarness(replies: [["me is"], []])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.type("me is"), Array(repeating: .passThrough, count: 5))
        await h.waitUntil("chained") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].prefix, "My name is")
        XCTAssertTrue(h.backend.requests[1].typedWordIsComplete)
    }

    func testTextTheUserTypesIsNeverMarked() async {
        let h = EngineHarness(replies: [["me is"], [], []])
        h.type("Thanks for the meeting")
        await h.waitUntil("asked") { !h.backend.requests.isEmpty }
        XCTAssertTrue(h.backend.requests.allSatisfy { !$0.typedWordIsComplete }, "a word the user typed may go on")

        let chained = EngineHarness(replies: [["me is"], [], []])
        chained.type("My na")
        await chained.waitUntil("shown") { chained.presenter.isVisible }
        XCTAssertEqual(chained.press(EngineHarness.grave), .swallow)
        await chained.waitUntil("chained") { chained.backend.requests.count == 2 }
        chained.type("n")
        await chained.waitUntil("asked again") { chained.backend.requests.count == 3 }
        XCTAssertEqual(chained.backend.requests[2].prefix, "My name isn")
        XCTAssertFalse(chained.backend.requests[2].typedWordIsComplete, "the user went on typing the word")
    }

    func testNoMarkWhenTheFieldNoLongerEndsWithTheSuggestion() async {
        let h = EngineHarness(replies: [["me is"], []])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.type("me is")
        // The app changed the text as the last key arrived (an autocorrection): it still ends with the key typed.
        h.focus.before = "My name iss"
        await h.waitUntil("chained") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].prefix, "My name iss")
        XCTAssertFalse(h.backend.requests[1].typedWordIsComplete)
    }

    func testAFinishedFirstWordDoesNotAskTheModel() async {
        let h = EngineHarness(replies: [["lo"], [" there"]], knownWords: ["hello"])
        h.type("Hel")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("accepted") { h.focus.before == "Hello" }
        await h.settle()
        XCTAssertEqual(h.backend.requests.count, 1, "nothing left to finish, and one word says too little")
    }

    func testALearnedPhraseDoesNotLengthenAFinishedWord() async {
        let h = EngineHarness(replies: [["ting"], [" today"]])
        h.preferences.learnedPhrases = ["the meetings to Friday"]
        h.type("Can we move the mee")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show("ting"))
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("the model is asked instead of offering \"s to Friday\"") { h.backend.requests.count == 2 }
        XCTAssertTrue(h.backend.requests[1].typedWordIsComplete)
        await h.waitUntil("the model's words show") { h.presenter.events.last == .show(" today") }

        let typed = EngineHarness(replies: [])
        typed.preferences.learnedPhrases = ["the meetings to Friday"]
        typed.type("Can we move the meeting")
        await typed.waitUntil("the phrase shows") { typed.presenter.isVisible }
        XCTAssertEqual(typed.presenter.events.last, .show("s to Friday"), "a word the user typed may go on")
    }

    func testAChatReplyIsNotJoinedToAFinishedWord() async {
        let h = EngineHarness(replies: [["kubectl"], [" apply"]])
        h.preferences.swissSpelling = false
        h.backend.kind = .apple
        h.type("Please run ")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("the next word shows") { h.presenter.events.last == .show(" apply") }
        XCTAssertTrue(h.backend.requests[1].typedWordIsComplete,
                      "\"kubectl\" is no known word, but it is finished: \" apply\" is not taken for the rest of it")
    }
}
