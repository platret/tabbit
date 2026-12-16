import AppKit
import XCTest
@testable import Tabbit

// MARK: - Rules

final class EnginePhraseRulesTests: XCTestCase {
    func testAFinishedSentenceOfThreeToTwelveWordsIsLearnable() {
        XCTAssertEqual(PhraseRules.learnableForm(of: "Thanks for the quick reply."), "Thanks for the quick reply.")
        XCTAssertEqual(PhraseRules.learnableForm(of: "  Thanks   for the\tquick reply. "), "Thanks for the quick reply.",
                       "whitespace is collapsed, the user's spelling kept")
        XCTAssertEqual(PhraseRules.learnableForm(of: "Sounds good to me"), "Sounds good to me")
        XCTAssertEqual(PhraseRules.learnableForm(of: "See you at 10 then."), "See you at 10 then.", "a few digits are fine")
        XCTAssertEqual(PhraseRules.learnableForm(of: "Use it e.g. like this."), "Use it e.g. like this.")
        XCTAssertNotNil(PhraseRules.learnableForm(of: "one two three four five six seven eight nine ten eleven twelve"))
    }

    func testRejectsTooShortTooLongAndNotProse() {
        XCTAssertNil(PhraseRules.learnableForm(of: "Hi there."), "two words")
        XCTAssertNil(PhraseRules.learnableForm(of: "one two three four five six seven eight nine ten eleven twelve thirteen"))
        XCTAssertNil(PhraseRules.learnableForm(of: String(repeating: "longword ", count: 9) + "end"), "over 80 characters")
        XCTAssertNil(PhraseRules.learnableForm(of: "1 2 3 4"), "no words")
        XCTAssertNil(PhraseRules.learnableForm(of: "ok - - fine"), "fewer than three real words")
    }

    func testRejectsLinksAddressesNumbersAndCode() {
        XCTAssertNil(PhraseRules.learnableForm(of: "Email me at maya@example.com please."))
        XCTAssertNil(PhraseRules.learnableForm(of: "Ping @maya about it."))
        XCTAssertNil(PhraseRules.learnableForm(of: "See https://tabbit.app for more."))
        XCTAssertNil(PhraseRules.learnableForm(of: "Visit www.example.org for more."))
        XCTAssertNil(PhraseRules.learnableForm(of: "Check example.com for details."))
        XCTAssertNil(PhraseRules.learnableForm(of: "Open notes.txt and read it."))
        XCTAssertNil(PhraseRules.learnableForm(of: "Call me on 555 1234 tonight."), "phone numbers")
        XCTAssertNil(PhraseRules.learnableForm(of: "Order 12345 has shipped."))
        XCTAssertNil(PhraseRules.learnableForm(of: "let total = price * 2"))
        XCTAssertNil(PhraseRules.learnableForm(of: "rename the snake_case thing"))
        XCTAssertNil(PhraseRules.learnableForm(of: "it lives in src/app/main now"))
        XCTAssertNil(PhraseRules.learnableForm(of: "wrap it in <div> tags"))
        XCTAssertNil(PhraseRules.learnableForm(of: "run `make test` again please"))
    }

    func testKeyIgnoresCaseSpacingQuotesAndClosingPunctuation() {
        let key = PhraseRules.key(for: "Sounds good to me.")
        XCTAssertEqual(key, "sounds good to me")
        XCTAssertEqual(PhraseRules.key(for: "sounds  GOOD to me!"), key)
        XCTAssertEqual(PhraseRules.key(for: "Sounds good to me"), key)
        XCTAssertEqual(PhraseRules.key(for: "Sounds good to me…"), key)
        XCTAssertEqual(PhraseRules.key(for: "I\u{2019}ll be there."), PhraseRules.key(for: "i'll be there"))
        XCTAssertNotEqual(PhraseRules.key(for: "Sounds good to you."), key)
    }
}

// MARK: - Sentence tracker

final class EngineTypedSentenceTrackerTests: XCTestCase {
    func testFinishesSentencesAtAFullStopAndASpace() {
        var tracker = TypedSentenceTracker()
        XCTAssertEqual(tracker.type("Hello there. How are"), ["Hello there."])
        XCTAssertEqual(tracker.type(" you? I"), ["How are you?"])
        XCTAssertEqual(tracker.type(" am fine!\n"), ["I am fine!"])
    }

    func testDoesNotSplitNumbersOrQuotes() {
        var tracker = TypedSentenceTracker()
        XCTAssertEqual(tracker.type("Version 3.5 is out"), [])
        XCTAssertEqual(tracker.finishLine(), "Version 3.5 is out")
        XCTAssertEqual(tracker.type("He said \"yes.\" Then"), ["He said \"yes.\""])
    }

    func testReturnFinishesTheLine() {
        var tracker = TypedSentenceTracker()
        _ = tracker.type("Sounds good to me ")
        XCTAssertEqual(tracker.finishLine(), "Sounds good to me")
        XCTAssertNil(tracker.finishLine(), "nothing typed since")
    }

    func testDeletingCorrectsTheSentenceAndDeletingPastItsStartDropsIt() {
        var tracker = TypedSentenceTracker()
        _ = tracker.type("Helo")
        tracker.deleteBackward()
        tracker.deleteBackward()
        XCTAssertEqual(tracker.type("llo there you. "), ["Hello there you."])

        tracker.deleteBackward()
        XCTAssertEqual(tracker.type("and more. Next one here. "), ["Next one here."],
                       "an edit of an earlier sentence is not a sentence of its own")
    }

    func testOverlongSentencesAreDropped() {
        var tracker = TypedSentenceTracker()
        XCTAssertEqual(tracker.type(String(repeating: "word ", count: 30) + "end. "), [])
        XCTAssertEqual(tracker.type("Short one here. "), ["Short one here."])
    }

    func testReplaceEndFollowsTypoFixesAndUndo() {
        var tracker = TypedSentenceTracker()
        _ = tracker.type("I saw teh ")
        XCTAssertEqual(tracker.replaceEnd(removing: 4, with: "the "), .init())
        XCTAssertEqual(tracker.type("cat. "), ["I saw the cat."])

        tracker.reset()
        _ = tracker.type("Hi")
        XCTAssertEqual(tracker.replaceEnd(removing: 5, with: ""), .init(), "more than the sentence: it is dropped")
        XCTAssertEqual(tracker.type(" you. Bye now friend. "), ["Bye now friend."])
    }

    func testReplaceEndCanReopenTheSentenceJustFinished() {
        var tracker = TypedSentenceTracker()
        XCTAssertEqual(tracker.type("Talk to you tomorow. "), ["Talk to you tomorow."])
        XCTAssertEqual(tracker.replaceEnd(removing: 9, with: "tomorrow. "),
                       .init(reopened: "Talk to you tomorow.", finished: ["Talk to you tomorrow."]),
                       "a typo fix right after the full stop")

        XCTAssertEqual(tracker.type("Thanks for the quick reply. Talk soon"), ["Thanks for the quick reply."])
        XCTAssertEqual(tracker.replaceEnd(removing: 23, with: ""), .init(reopened: "Thanks for the quick reply."),
                       "an undo of \" quick reply. Talk soon\"")
        XCTAssertEqual(tracker.type(" note. "), ["Thanks for the note."], "the rest of the line is still followed")

        XCTAssertEqual(tracker.replaceEnd(removing: 40, with: ""), .init(), "further back than one sentence")
        XCTAssertEqual(tracker.type("lost. Fresh one here. "), ["Fresh one here."])
    }

    func testResetStartsFreshAndAbandonDropsUntilTheNextEnd() {
        var tracker = TypedSentenceTracker()
        _ = tracker.type("half a sent")
        tracker.reset()
        XCTAssertEqual(tracker.type("New one here. "), ["New one here."])

        _ = tracker.type("half a sent")
        tracker.abandon()
        XCTAssertEqual(tracker.type("ence. Fresh one here. "), ["Fresh one here."])
    }
}

// MARK: - Matcher

final class EnginePhraseMatcherTests: XCTestCase {
    private let reply = "Thanks for the quick reply."

    private func rest(_ prefix: String, _ phrases: [String]? = nil, excluding: Set<String> = []) -> String? {
        PhraseMatcher.match(prefix: prefix, phrases: phrases ?? [reply], excluding: excluding)?.rest
    }

    func testFinishesAPartialWordOrContinuesAfterAWholeOne() {
        XCTAssertEqual(rest("Thanks for the qu"), "ick reply.")
        XCTAssertEqual(rest("Thanks for the"), " quick reply.")
        XCTAssertEqual(rest("Thanks for the "), "quick reply.")
        XCTAssertEqual(PhraseMatcher.match(prefix: "Thanks for", phrases: [reply]),
                       PhraseMatch(phrase: reply, rest: " the quick reply."))
    }

    func testIgnoresCaseSpacingAndSmartQuotes() {
        XCTAssertEqual(rest("thanks  FOR the"), " quick reply.")
        XCTAssertEqual(rest("I'll be th", ["I\u{2019}ll be there soon."]), "ere soon.")
        XCTAssertEqual(rest("I\u{2019}ll be th", ["I'll be there soon."]), "ere soon.")
    }

    func testMatchesFromAnyWordStartInTheCurrentSentence() {
        XCTAssertEqual(rest("Hi Sam, thanks for"), " the quick reply.")
        XCTAssertEqual(rest("Hi Sam (thanks for"), " the quick reply.")
        XCTAssertEqual(rest("Done. Thanks for the q"), "uick reply.")
        XCTAssertEqual(rest("First line\nThanks for the"), " quick reply.")
        XCTAssertNil(rest("Hi Sam,thanks for the"), "not at a word start")
        XCTAssertNil(rest("Nothanks for the"))
    }

    func testOnlyTheCurrentSentenceOrLineCounts() {
        XCTAssertNil(rest("Thanks for the quick reply. Bye"))
        XCTAssertNil(rest("Thanks\nfor the quick"))
        XCTAssertNil(rest("Thanks for the. Quick"))
    }

    func testAWordBeforeACommaIsAWholeWord() {
        XCTAssertEqual(rest("Hi Sam", ["Hi Sam, how are you?"]), ", how are you?")
        XCTAssertEqual(rest("Ok so", ["Ok so, here is the plan."]), ", here is the plan.")
        XCTAssertNil(rest("Ok s", ["Ok so, here is the plan."]), "still inside the second word")
    }

    func testNeedsTwoWholeWordsOrEightCharacters() {
        XCTAssertNil(rest("Thanks"), "one word, six characters")
        XCTAssertNil(rest("Thanks "), "one word")
        XCTAssertEqual(rest("Thanks f"), "or the quick reply.", "eight characters")
        XCTAssertEqual(rest("Ok so", ["Ok so here is the plan."]), " here is the plan.", "two whole words")
        XCTAssertNil(rest("Ok s", ["Ok so here is the plan."]), "one whole word and a bit")
    }

    func testOffersNothingWhenThePhraseIsDoneOrOnlyPunctuationIsLeft() {
        XCTAssertNil(rest("Thanks for the quick reply"))
        XCTAssertNil(rest("Thanks for the quick reply."))
        XCTAssertNil(rest("Thanks for the quick reply. "))
        XCTAssertNil(rest(""))
        XCTAssertNil(rest("Thanks for the", []))
    }

    func testLongestMatchWinsThenTheNewestPhrase() {
        XCTAssertEqual(rest("Thanks for the quick", [reply, "for the quick win today"]), " reply.",
                       "the longer match beats a newer phrase")
        XCTAssertEqual(rest("I will see you soon, ", ["See you soon, Sam.", "See you soon, Alex."]), "Alex.",
                       "equally long: the newest")
    }

    func testSkipsExcludedPhrases() {
        XCTAssertNil(rest("Thanks for the", excluding: [PhraseRules.key(for: reply)]))
        XCTAssertEqual(rest("See you soon, ", ["See you soon, Sam.", "See you soon, Alex."],
                            excluding: [PhraseRules.key(for: "see you soon, alex")]), "Sam.")
    }

    func testCurrentSentenceLooksOnlyAtTheTail() {
        XCTAssertEqual(PhraseMatcher.currentSentence(of: "One. Two three").text, "Two three")
        XCTAssertEqual(PhraseMatcher.currentSentence(of: "Wow!\" Next").text, "Next")
        let long = String(repeating: "x", count: 1_000) + " Thanks for the"
        XCTAssertFalse(PhraseMatcher.currentSentence(of: long).startsAtSentence)
        XCTAssertEqual(rest(long), " quick reply.", "a word start inside a long sentence still counts")
    }
}

// MARK: - Store

@MainActor
final class EnginePhraseStoreTests: XCTestCase {
    private var preferences: Preferences!
    private var store: PhraseStore!

    override func setUp() async throws {
        preferences = Preferences(defaults: UserDefaults(suiteName: "EnginePhraseStoreTests-\(UUID().uuidString)")!)
        preferences.learnPhrases = true
        store = PhraseStore(preferences: preferences)
    }

    func testLearnsASentenceTheThirdTimeAndKeepsTheLatestSpelling() {
        store.observe(sentence: "thanks for the quick reply")
        store.observe(sentence: "Thanks for the quick reply!")
        XCTAssertEqual(store.phrases, [], "sightings are not stored")
        XCTAssertEqual(preferences.learnedPhrases, [])
        store.observe(sentence: "Thanks  for the quick reply.")
        XCTAssertEqual(store.phrases, ["Thanks for the quick reply."])
        XCTAssertEqual(preferences.learnedPhrases, ["Thanks for the quick reply."], "learned phrases persist")
        XCTAssertTrue(store.contains("THANKS for the quick reply"))

        store.observe(sentence: "Thanks for the quick reply!")
        XCTAssertEqual(store.phrases, ["Thanks for the quick reply!"], "no duplicate; the newest spelling is kept")
    }

    func testDoesNotLearnWhenTurnedOffOrForRejectedSentences() {
        preferences.learnPhrases = false
        for _ in 0..<3 { store.observe(sentence: "Sounds good to me.") }
        XCTAssertEqual(store.phrases, [])

        preferences.learnPhrases = true
        for _ in 0..<3 {
            store.observe(sentence: "Mail maya@example.com today.")
            store.observe(sentence: "Hi there.")
        }
        XCTAssertEqual(store.phrases, [])
        store.observe(sentence: "Sounds good to me.")
        XCTAssertEqual(store.phrases, [], "sightings from while it was off do not count")
    }

    func testSightingsFromBeforeTurningItOffDoNotCount() {
        store.observe(sentence: "Sounds good to me.")
        store.observe(sentence: "Sounds good to me.")
        preferences.learnPhrases = false
        store.observe(sentence: "Something else entirely here.")
        preferences.learnPhrases = true
        store.observe(sentence: "Sounds good to me.")
        XCTAssertEqual(store.phrases, [], "counting starts over once learning was off")

        store.observe(sentence: "Let me know if that works.")
        store.observe(sentence: "Let me know if that works.")
        store.forgetSightings()
        store.observe(sentence: "Let me know if that works.")
        XCTAssertEqual(store.phrases, [])
    }

    func testSuppressedPhrasesAreNotLearnedOrOffered() {
        store.suppress("Sounds good to me")
        for _ in 0..<3 { store.observe(sentence: "Sounds good to me.") }
        XCTAssertEqual(store.phrases, [])

        preferences.learnedPhrases = ["Let me know if that works."]
        XCTAssertEqual(store.continuation(forPrefix: "Let me know")?.rest, " if that works.")
        store.suppress("let me know if that works")
        XCTAssertNil(store.continuation(forPrefix: "Let me know"))
        XCTAssertEqual(store.phrases, ["Let me know if that works."], "suppressing does not delete")
    }

    func testKeepsTheNewestPhrasesWhenFull() {
        preferences.learnedPhrases = (0..<PhraseStore.maximumPhrases).map { "Phrase \($0) goes here" }
        for _ in 0..<3 { store.observe(sentence: "Sounds good to me.") }
        XCTAssertEqual(store.phrases.count, PhraseStore.maximumPhrases)
        XCTAssertEqual(store.phrases.last, "Sounds good to me.")
        XCTAssertEqual(store.phrases.first, "Phrase 1 goes here")
    }

    func testRemoveAndClear() {
        preferences.learnedPhrases = ["Sounds good to me.", "Let me know if that works.", "Talk to you soon."]
        store.remove("sounds good to me")
        XCTAssertEqual(store.phrases, ["Let me know if that works.", "Talk to you soon."])
        store.clear()
        XCTAssertEqual(store.phrases, [])
        XCTAssertEqual(preferences.learnedPhrases, [])
    }

    func testTermsAreTheWordsInsideThePhrasesOnce() {
        preferences.learnedPhrases = ["Thanks for using Tabbit.", "thanks a lot, Kaan\u{2019}s team"]
        XCTAssertEqual(store.terms, ["Thanks", "for", "using", "Tabbit", "a", "lot", "Kaan\u{2019}s", "team"])
    }

    // MARK: Adding by hand

    func testOneWordGoesToTheLearnedWordsAndMoreToThePhrases() {
        XCTAssertEqual(store.add("  Kaan "), .addedWord("Kaan"))
        XCTAssertEqual(preferences.learnedWords, ["Kaan"])
        XCTAssertEqual(store.add("Sounds   good\nto me"), .addedPhrase("Sounds good to me"))
        XCTAssertEqual(preferences.learnedPhrases, ["Sounds good to me"])
        XCTAssertEqual(store.add("Hi Sam"), .addedPhrase("Hi Sam"), "two words are a phrase; no learning rules apply")
        XCTAssertEqual(store.add("tabbit.app"), .addedWord("tabbit.app"), "the user asked for exactly this")
    }

    func testAnAddedWordLosesThePunctuationAroundIt() {
        XCTAssertEqual(store.add("Priyanka,"), .addedWord("Priyanka"))
        XCTAssertEqual(store.add("\u{201C}Kaan\u{201D}"), .addedWord("Kaan"))
        XCTAssertEqual(store.add("Inc."), .addedWord("Inc"))
        XCTAssertEqual(store.add("e.g."), .addedWord("e.g."), "dots inside a word stay")
        XCTAssertEqual(store.add("priyanka!"), .alreadyAdded)
        XCTAssertEqual(store.add("..."), .empty)
        XCTAssertEqual(store.add("-"), .empty)
        XCTAssertEqual(preferences.learnedWords, ["priyanka", "Kaan", "Inc", "e.g."])
    }

    func testAddingDedupesCaseInsensitively() {
        preferences.learnedWords = ["Kaan"]
        preferences.learnedPhrases = ["Sounds good to me."]
        XCTAssertEqual(store.add("kaan"), .alreadyAdded)
        XCTAssertEqual(preferences.learnedWords, ["kaan"], "the spelling just typed wins")
        XCTAssertEqual(store.add("sounds good to me"), .alreadyAdded)
        XCTAssertEqual(preferences.learnedPhrases, ["sounds good to me"])
        XCTAssertEqual(store.add("Kaan"), .alreadyAdded)
        XCTAssertEqual(preferences.learnedWords, ["Kaan"])
    }

    func testAddingIgnoresEmptyAndTooLongText() {
        XCTAssertEqual(store.add(""), .empty)
        XCTAssertEqual(store.add("  \n "), .empty)
        XCTAssertEqual(store.add("... ..."), .empty, "nothing left once punctuation is ignored")
        XCTAssertEqual(store.add("- -"), .empty, "a phrase needs a letter or digit")
        XCTAssertEqual(store.add("* *"), .empty)
        XCTAssertEqual(store.add("-- --"), .empty)
        XCTAssertEqual(store.add("4 - 2"), .addedPhrase("4 - 2"), "digits count")
        XCTAssertEqual(store.add(String(repeating: "a", count: 81)), .tooLong)
        XCTAssertEqual(store.add(String(repeating: "word ", count: 16) + "x"), .tooLong)
        let longest = String(repeating: "ab ", count: 26) + "cd"
        XCTAssertEqual(longest.count, 80)
        XCTAssertEqual(store.add(longest), .addedPhrase(longest))
        XCTAssertEqual(preferences.learnedWords, [])
        XCTAssertEqual(preferences.learnedPhrases, ["4 - 2", longest])
    }

    func testAddingAPhraseWorksWhileLearningIsOffAndLiftsASuppression() {
        preferences.learnPhrases = false
        store.suppress("Talk to you soon")
        XCTAssertEqual(store.add("Talk to you soon."), .addedPhrase("Talk to you soon."))
        XCTAssertEqual(store.continuation(forPrefix: "Talk to")?.rest, " you soon.")
    }

    func testAddedWordsAndPhrasesAreCapped() {
        preferences.learnedWords = (0..<VocabularyStore.maximumWords).map { "Word\($0)x" }
        XCTAssertEqual(store.add("Zed"), .addedWord("Zed"))
        XCTAssertEqual(preferences.learnedWords.count, VocabularyStore.maximumWords)
        XCTAssertEqual(preferences.learnedWords.first, "Word1x")

        preferences.learnedPhrases = (0..<PhraseStore.maximumPhrases).map { "Phrase \($0) goes here" }
        XCTAssertEqual(store.add("Talk to you soon"), .addedPhrase("Talk to you soon"))
        XCTAssertEqual(preferences.learnedPhrases.count, PhraseStore.maximumPhrases)
        XCTAssertEqual(preferences.learnedPhrases.last, "Talk to you soon")
    }

    func testTheStaticRouterNeedsNoStore() {
        XCTAssertEqual(PhraseStore.add("Maya Rossi", to: preferences), .addedPhrase("Maya Rossi"))
        XCTAssertEqual(PhraseStore.add("NASA", to: preferences), .addedWord("NASA"))
        XCTAssertEqual(preferences.learnedPhrases, ["Maya Rossi"])
        XCTAssertEqual(preferences.learnedWords, ["NASA"])
    }
}

// MARK: - Engine

@MainActor
final class EnginePhraseEngineTests: XCTestCase {
    private let reply = "Thanks for the quick reply."

    func testALearnedPhraseIsOfferedAtOnceWithoutTheModel() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnedPhrases = [reply]
        h.type("Thanks for")
        await h.waitUntil("the phrase shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(" the quick reply.")])
        XCTAssertTrue(h.backend.requests.isEmpty, "the model is not asked")
        XCTAssertEqual(h.stats.shownWords, [3], "counted as shown right away")

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("one word in") { h.presenter.events.last == .update(" quick reply.") }
        XCTAssertEqual(h.focus.before, "Thanks for the")
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("all in") { h.focus.before == "Thanks for the quick reply." }
        XCTAssertEqual(h.inserter.inserted, [" the", " quick reply."])
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 3), .init(words: 2, keystrokesSaved: 12)])
        XCTAssertEqual(h.stats.shownWords, [3], "shown once")

        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty, "the phrase ended a sentence: the model waits for the next key")
        h.type(" ")
        await h.waitUntil("the model is asked about what comes next") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].prefix, "Thanks for the quick reply. ")
    }

    func testArrowsAcceptALearnedPhrase() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnedPhrases = [reply]
        h.type("Thanks for")
        await h.waitUntil("the phrase shows") { h.presenter.isVisible }

        XCTAssertEqual(h.press(EngineHarness.optionRightArrow), .swallow)
        await h.waitUntil("one word in") { h.presenter.events.last == .update(" quick reply.") }
        XCTAssertEqual(h.focus.before, "Thanks for the")
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("all in") { h.focus.before == "Thanks for the quick reply." }
        XCTAssertEqual(h.inserter.inserted, [" the", " quick reply."])
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 3), .init(words: 2, keystrokesSaved: 12)])
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testWorksWithNoModelLoaded() async {
        let h = EngineHarness(replies: [])
        h.backend.isReady = false
        h.preferences.learnedPhrases = [reply]
        h.type("Hi Sam, thanks for the qu")
        await h.waitUntil("the phrase shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("ick reply.")], "a partial word is finished in place")
    }

    func testTypingAlongTheSuggestedPhraseShortensIt() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnedPhrases = [reply]
        h.type("Thanks for")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.type(" th"), [.passThrough, .passThrough, .passThrough])
        await h.waitUntil("updated") { h.presenter.events.last == .update("e quick reply.") }
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testAShortStartAsksTheModelInstead() async {
        let h = EngineHarness(replies: [[" again"]])
        h.preferences.learnedPhrases = [reply]
        h.type("Thanks")
        await h.waitUntil("the model answered") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(" again")])
        XCTAssertEqual(h.backend.requests.count, 1)
    }

    func testLongPhrasesShowAtLeastSixWordsAndContinueAfterAnAccept() async {
        let h = EngineHarness(replies: [])
        h.preferences.suggestionLength = 2
        h.preferences.learnedPhrases = ["Let me know if that works for you and the team."]
        h.type("Let me know")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(" if that works for you and")], "six words, though suggestions are 2")

        h.press(EngineHarness.grave)
        await h.waitUntil("the rest of the phrase follows") { h.presenter.events.last == .show(" the team.") }
        XCTAssertEqual(h.focus.before, "Let me know if that works for you and")
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testLongPhrasesFollowALongerSuggestionLength() async {
        let h = EngineHarness(replies: [])
        h.preferences.suggestionLength = 8
        h.preferences.learnedPhrases = ["Let me know if that works for you and the whole team."]
        h.type("Let me know")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(" if that works for you and the whole")])
    }

    func testUndoingAPhraseStopsOfferingItThisSession() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnedPhrases = [reply]
        h.type("Thanks for")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before == "Thanks for the" }

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("undone and shown again") { h.presenter.events.last == .show(" the quick reply.") }
        XCTAssertEqual(h.focus.before, "Thanks for")
        XCTAssertEqual(h.stats.undone, [.init(words: 1, keystrokesSaved: 3)])

        h.press(EngineHarness.escape)
        h.monitor.onCaretMayHaveMoved?()
        h.focus.before = ""
        h.type("Thanks for")
        await h.waitUntil("the model is asked instead") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.presenter.events.filter { $0 == .show(" the quick reply.") }.count, 2,
                       "the first offer and the undo; never again")
        XCTAssertEqual(h.preferences.learnedPhrases, [reply], "still learned; only paused for this session")
    }

    func testTypoFixesComeFirstAndLeaveWordsInPhrasesAlone() async {
        let h = EngineHarness(replies: [[]], guesses: ["zabbit": ["rabbit"]])
        h.preferences.learnedPhrases = ["Made with zabbit by us."]
        h.type("I saw zabbit ")
        await h.waitUntil("the model was asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.stats.typosOffered, 0, "a word from a learned phrase is not a typo")

        let control = EngineHarness(replies: [[]], guesses: ["zabbit": ["rabbit"]])
        control.type("I saw zabbit ")
        await control.waitUntil("typo shown") { control.presenter.isVisible }
        XCTAssertEqual(control.stats.typosOffered, 1)
    }

    func testRequestsCarryThePhrases() async {
        let h = EngineHarness(replies: [[]])
        h.preferences.learnedPhrases = ["Sounds good to me.", reply]
        h.type("Hey")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].phrases, ["Sounds good to me.", reply])
    }

    // MARK: Learning

    func testTypingTheSameSentenceThreeTimesLearnsIt() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        h.type("Thanks for the quick reply. Thanks for the quick reply. ")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.phrases.phrases, [])

        h.type("thanks for the quick reply! ")
        await h.waitUntil("learned") { h.phrases.phrases == ["thanks for the quick reply!"] }

        h.type("Thanks for")
        await h.waitUntil("offered") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show(" the quick reply!"))
    }

    func testReturnFinishesALine() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        for _ in 0..<3 {
            h.type("Sounds good to me")
            h.press(EngineHarness.returnKey)
            h.focus.before = "" // the chat app sent the message
        }
        await h.waitUntil("learned") { h.phrases.phrases == ["Sounds good to me"] }
    }

    func testAnAcceptedCompletionCountsAsASighting() async {
        let h = EngineHarness(replies: [[" quick reply."]])
        h.preferences.learnPhrases = true
        h.type("Thanks for the quick reply. Thanks for the quick reply. Thanks for the")
        await h.waitUntil("the model's suggestion shows") { h.presenter.isVisible }
        h.press(EngineHarness.grave)
        await h.waitUntil("accepted") { h.focus.before.hasSuffix("the quick reply.") }
        XCTAssertEqual(h.phrases.phrases, [], "not finished yet")

        h.type(" ")
        await h.waitUntil("learned") { h.phrases.phrases == ["Thanks for the quick reply."] }
    }

    func testAnArrowAcceptCountsAsASighting() async {
        let h = EngineHarness(replies: [[" quick reply."]])
        h.preferences.learnPhrases = true
        h.type("Thanks for the quick reply. Thanks for the quick reply. Thanks for the")
        await h.waitUntil("the model's suggestion shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("accepted") { h.focus.before.hasSuffix("the quick reply.") }
        XCTAssertEqual(h.phrases.phrases, [], "not finished yet")

        h.type(" ")
        await h.waitUntil("learned") { h.phrases.phrases == ["Thanks for the quick reply."] }
    }

    func testASentenceIsLearnedAsItEndsUpAfterATypoFix() async {
        let h = EngineHarness(replies: [], guesses: ["teh": ["the"]])
        h.preferences.learnPhrases = true
        for round in 1...3 {
            let typos = h.presenter.events.filter { if case .typo = $0 { true } else { false } }.count
            h.type("I saw teh ")
            await h.waitUntil("typo \(round) shown") {
                h.presenter.events.filter { if case .typo = $0 { true } else { false } }.count == typos + 1
            }
            XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
            await h.waitUntil("fixed") { h.focus.before.hasSuffix("I saw the ") }
            h.type("cat. ")
            await h.settle()
        }
        await h.waitUntil("learned") { h.phrases.phrases == ["I saw the cat."] }
    }

    func testATypoFixedAtASentenceEndIsLearnedCorrected() async {
        let h = EngineHarness(replies: [], guesses: ["tomorow": ["tomorrow"]])
        h.preferences.learnPhrases = true
        for round in 1...3 {
            h.type("Talk to you tomorow. ")
            await h.waitUntil("typo \(round) shown") { h.stats.typosOffered == round }
            XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
            await h.waitUntil("fixed") { h.focus.before.hasSuffix("Talk to you tomorrow. ") }
            await h.settle()
            XCTAssertEqual(h.phrases.phrases, [], "nothing learned while the fix can still be undone")
        }
        h.type("Ok")
        await h.waitUntil("learned") { h.phrases.phrases == ["Talk to you tomorrow."] }
        XCTAssertFalse(h.phrases.terms.contains("tomorow"))

        h.type(". Talk to you tomorow. ")
        await h.waitUntil("the fix is still offered") { h.stats.typosOffered == 4 }
    }

    func testAnUndoneAcceptThatFinishedASentenceIsNotASighting() async {
        let h = EngineHarness(replies: [[" quick reply. Talk soon"]])
        h.preferences.learnPhrases = true
        h.type("Thanks for the quick reply. Thanks for the quick reply. Thanks for the")
        await h.waitUntil("the suggestion shows") { h.presenter.isVisible }
        h.press(EngineHarness.grave)
        await h.waitUntil("accepted") { h.focus.before.hasSuffix("Talk soon") }
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [], "not counted while the undo key can take it back")

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("undone") { h.focus.before.hasSuffix("Thanks for the") }
        h.press(EngineHarness.escape)
        h.type(" note. ")
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [], "the taken-back sentence did not count")

        h.type("Thanks for the quick reply. ")
        await h.waitUntil("learned on the real third sighting") { h.phrases.phrases == ["Thanks for the quick reply."] }
    }

    func testAnUndoneAcceptIsNotPartOfTheSentence() async {
        let h = EngineHarness(replies: [[" quick reply."]])
        h.preferences.learnPhrases = true
        h.type("Thanks for the")
        await h.waitUntil("the suggestion shows") { h.presenter.isVisible }
        h.press(EngineHarness.grave)
        await h.waitUntil("accepted") { h.focus.before == "Thanks for the quick reply." }
        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("undone") { h.focus.before == "Thanks for the" }
        h.press(EngineHarness.escape)
        h.type(" note. ")
        await h.settle()

        h.type("Thanks for the note. Thanks for the note. ")
        await h.waitUntil("learned on the third sighting") { h.phrases.phrases == ["Thanks for the note."] }
    }

    func testAnAddedWordIsNotFixed() async {
        let h = EngineHarness(replies: [[]], guesses: ["tabbit": ["rabbit"]])
        XCTAssertEqual(h.phrases.add("tabbit"), .addedWord("tabbit"))
        h.type("I saw tabbit ")
        await h.waitUntil("the model was asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.stats.typosOffered, 0)
    }

    func testEditingKeysAndShortcutsDoNotProduceFragments() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        for _ in 0..<3 {
            h.press(EngineHarness.leftArrow)
            h.type("and then we left. ")
        }
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [], "text typed after moving the caret is not a whole sentence")
    }

    func testNothingIsLearnedWhileOff() async {
        let h = EngineHarness(replies: [])
        h.type("Sounds good to me. Sounds good to me. Sounds good to me. ")
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [])
        XCTAssertEqual(h.preferences.learnedPhrases, [])
    }

    func testNothingIsLearnedInSecureFields() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        h.focus.isSecure = true
        for character in "my secret pass phrase. my secret pass phrase. my secret pass phrase. " {
            h.type(String(character))
            h.focus.before = "" // like the real reader: a secure field is never read
            if character == " " { await h.settle() }
        }
        h.focus.isSecure = false
        h.focus.before = ""
        h.press(EngineHarness.tab) // on to the next field of the form
        await h.settle()
        h.type("x")
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [])
        XCTAssertEqual(h.preferences.learnedPhrases, [])
        XCTAssertTrue(h.stats.typedWords.isEmpty, "words typed there are not counted either")
    }

    func testALineSentWithAShortcutIsNotCountedInTheNextField() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        let commandReturn = KeyStroke(keyCode: 36, characters: "\r", modifiers: [.command], isRepeat: false)
        for _ in 0..<3 {
            h.focus.bundleID = "com.apple.Terminal"
            h.type("Sounds good to me. All good here")
            h.press(commandReturn) // before the request for the full stop ran
            h.focus.before = ""
            h.focus.bundleID = "com.apple.TextEdit" // somewhere else, without a click
            h.type("x")
            await h.settle()
        }
        XCTAssertEqual(h.phrases.phrases, [], "neither the finished sentence nor the sent line was in an eligible field")
    }

    func testTextIsDroppedWhenTheFieldCannotBeRead() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        h.focus.isFocused = false // e.g. a slow page that does not answer Accessibility in time
        for _ in 0..<3 {
            h.type("Sounds good to me. ")
            await h.settle()
        }
        h.focus.isFocused = true
        h.focus.before = ""
        h.type("x")
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [])
        XCTAssertTrue(h.stats.typedWords.isEmpty, "the words were not shown to be in an eligible field either")
    }

    func testUndoingAnAcceptThatFinishedTwoSentencesTakesBothBack() async {
        let h = EngineHarness(replies: [[" quick reply. See you soon. Bye"]])
        h.preferences.learnPhrases = true
        h.type("See you soon. See you soon. Thanks for the")
        await h.waitUntil("the suggestion shows") { h.presenter.isVisible }
        h.press(EngineHarness.grave)
        await h.waitUntil("accepted") { h.focus.before.hasSuffix("See you soon. Bye") }
        await h.settle()

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("undone") { h.focus.before.hasSuffix("Thanks for the") }
        h.type(" note. ")
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [], "the taken-back \"See you soon.\" was not a third sighting")
    }

    func testOptionDeleteDoesNotLeaveAMixedUpSentence() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        let optionDelete = KeyStroke(keyCode: 51, characters: "\u{7f}", modifiers: [.option], isRepeat: false)
        for _ in 0..<3 {
            h.type("Thanks for the quick")
            h.press(optionDelete)
            h.focus.before.removeLast("quick".count) // the app deletes the whole word
            h.type("reply. ")
            await h.settle()
        }
        XCTAssertEqual(h.phrases.phrases, [], "not \"Thanks for the quicreply.\"")
    }

    func testNothingIsLearnedInBlockedApps() async {
        let h = EngineHarness(replies: [])
        h.preferences.learnPhrases = true
        h.focus.bundleID = "com.apple.Terminal"
        h.type("git commit all files. git commit all files. git commit all files. ")
        await h.settle()
        h.focus.bundleID = "com.apple.TextEdit"
        h.type("x")
        await h.settle()
        XCTAssertEqual(h.phrases.phrases, [])
    }
}
