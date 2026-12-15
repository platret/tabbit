import AppKit
import XCTest
@testable import Tabbit

/// A tiny dictionary: known words are listed, everything else is misspelled.
@MainActor
final class FakeSpellChecker: SpellChecking {
    var knownWords: Set<String>
    var guessesByWord: [String: [String]]
    private(set) var checkedWords: [String] = []

    init(known: Set<String> = [], guesses: [String: [String]] = [:]) {
        knownWords = known
        guessesByWord = guesses
    }

    /// Words known only as written ("Kubernetes", not "kubernetes").
    var knownAsWritten: Set<String> = []

    func isKnownWord(_ word: String, language: String?) -> Bool {
        checkedWords.append(word)
        return knownWords.contains(word.lowercased()) || knownAsWritten.contains(word)
    }

    func guesses(for word: String, language: String?) -> [String] {
        guessesByWord[word.lowercased()] ?? []
    }

    func language(of text: String) -> String? { "en" }

    var preferredLanguages: [String] = ["en"]

    /// The user's own dictionary; `learnWord` adds to it (never the real one).
    var learnedWords: Set<String> = []
    private(set) var learnCalls: [String] = []

    func hasLearnedWord(_ word: String) -> Bool { learnedWords.contains(word) }

    func learnWord(_ word: String) {
        learnCalls.append(word)
        learnedWords.insert(word)
    }
}

final class EngineTypoTriggerTests: XCTestCase {
    func testTriggersRightAfterAFinishedWord() {
        XCTAssertEqual(TypoTrigger.candidate(prefix: "I saw teh ", suffix: ""),
                       TypoCandidate(word: "teh", separator: " ", isSentenceStart: false))
        XCTAssertEqual(TypoTrigger.candidate(prefix: "I saw teh, ", suffix: "\nmore"),
                       TypoCandidate(word: "teh", separator: ", ", isSentenceStart: false))
        XCTAssertEqual(TypoTrigger.candidate(prefix: "Done. Teh.", suffix: ""),
                       TypoCandidate(word: "Teh", separator: ".", isSentenceStart: true))
        XCTAssertEqual(TypoTrigger.candidate(prefix: "Teh ", suffix: "")?.isSentenceStart, true)
        XCTAssertEqual(TypoTrigger.candidate(prefix: "Hi\n  (Teh ", suffix: "")?.isSentenceStart, true)
    }

    func testDoesNotTriggerWhileTypingOrOnTokensThatAreNotProse() {
        XCTAssertNil(TypoTrigger.candidate(prefix: "I saw teh", suffix: ""), "word still being typed")
        XCTAssertNil(TypoTrigger.candidate(prefix: "I saw teh  ", suffix: ""), "two spaces")
        XCTAssertNil(TypoTrigger.candidate(prefix: "I saw teh ", suffix: "cat"), "caret before a word")
        XCTAssertNil(TypoTrigger.candidate(prefix: "see exmaple.com ", suffix: ""), "URL")
        XCTAssertNil(TypoTrigger.candidate(prefix: "call obj.metod ", suffix: ""), "code")
        XCTAssertNil(TypoTrigger.candidate(prefix: "use snake_csae ", suffix: ""), "code")
        XCTAssertNil(TypoTrigger.candidate(prefix: "model gpt4o ", suffix: ""), "digits")
        XCTAssertNil(TypoTrigger.candidate(prefix: "ping @alx ", suffix: ""), "mention")
        XCTAssertNil(TypoTrigger.candidate(prefix: "", suffix: ""))
        XCTAssertNil(TypoTrigger.candidate(prefix: "...", suffix: ""))
    }

    func testOnlyPlainWordsAreChecked() {
        func check(_ word: String, sentenceStart: Bool = false) -> Bool {
            TypoTrigger.shouldCheck(TypoCandidate(word: word, separator: " ", isSentenceStart: sentenceStart))
        }
        XCTAssertTrue(check("recieve"))
        XCTAssertTrue(check("Teh", sentenceStart: true))
        XCTAssertFalse(check("Kaan"), "capitalised mid-sentence: a name")
        XCTAssertFalse(check("NASA"), "acronym")
        XCTAssertFalse(check("iPhone"), "product name")
        XCTAssertFalse(check("ot"), "too short to judge")
    }

    func testEditDistanceCountsSwapsAsOneEdit() {
        XCTAssertEqual(EditDistance.optimalAlignment("teh", "the"), 1)
        XCTAssertEqual(EditDistance.optimalAlignment("recieve", "receive"), 1)
        XCTAssertEqual(EditDistance.optimalAlignment("kitten", "sitting"), 3)
        XCTAssertEqual(EditDistance.optimalAlignment("", "abc"), 3)
        XCTAssertEqual(EditDistance.optimalAlignment("same", "same"), 0)
    }
}

@MainActor
final class EngineTypoDetectorTests: XCTestCase {
    private let checker = FakeSpellChecker(
        known: ["i", "saw", "the", "receive", "will", "cat"],
        guesses: ["teh": ["the"], "recieve": ["receive"], "wll": ["will"], "dgo": ["dog"], "kat": ["Pythagoras", "cat"]]
    )

    private func fix(_ prefix: String, vocabulary: [String] = [], declined: Set<String> = []) -> TypoMatch? {
        TypoDetector(spellChecker: checker).fix(prefix: prefix, suffix: "", vocabulary: vocabulary, declined: declined)
    }

    func testOffersTheBestCloseGuess() {
        XCTAssertEqual(fix("I saw teh "), TypoMatch(fix: TypoFix(original: "teh ", corrected: "the "), word: "teh"))
        XCTAssertEqual(fix("I will recieve,")?.fix, TypoFix(original: "recieve,", corrected: "receive,"))
        XCTAssertEqual(fix("I saw a kat ")?.fix.corrected, "cat ", "guesses too far from the word are skipped")
    }

    func testPreservesCapitalisation() {
        XCTAssertEqual(fix("Teh ")?.fix, TypoFix(original: "Teh ", corrected: "The "))
        XCTAssertEqual(TypoDetector.matchingCase(of: "Wll", applied: "will"), "Will")
        XCTAssertEqual(TypoDetector.matchingCase(of: "wll", applied: "will"), "will")
    }

    func testLeavesKnownLearnedDeclinedAndNameLikeWordsAlone() {
        XCTAssertNil(fix("I saw the "))
        XCTAssertNil(fix("I saw teh ", vocabulary: ["Teh"]))
        XCTAssertNil(fix("I saw teh ", declined: ["teh"]))
        XCTAssertNil(fix("I met Kaan "))
        XCTAssertNil(fix("I saw xqzv "), "no guess")
    }
}

@MainActor
final class EngineVocabularyStoreTests: XCTestCase {
    private var preferences: Preferences!
    private var checker: FakeSpellChecker!
    private var store: VocabularyStore!

    override func setUp() async throws {
        preferences = Preferences(defaults: UserDefaults(suiteName: "EngineVocabularyStoreTests-\(UUID().uuidString)")!)
        checker = FakeSpellChecker(known: ["hello", "world"])
        store = VocabularyStore(preferences: preferences, spellChecker: checker)
    }

    func testLearnsAnUnknownWordTheSecondTimeItIsTyped() {
        store.observe(typedWord: "Kaan")
        XCTAssertEqual(store.words, [])
        store.observe(typedWord: "Kaan")
        XCTAssertEqual(store.words, ["Kaan"])
        XCTAssertEqual(preferences.learnedWords, ["Kaan"], "learned words persist in preferences")
        XCTAssertTrue(store.contains("kaan"))
        store.observe(typedWord: "Kaan")
        XCTAssertEqual(store.words, ["Kaan"], "no duplicates")
    }

    func testIgnoresKnownWordsAndNonWords() {
        for word in ["hello", "hello", "42", "42", "x", "x", "a_b", "a_b"] {
            store.observe(typedWord: word)
        }
        XCTAssertEqual(store.words, [])
    }

    func testPossessiveIsLearnedAsTheName() {
        store.observe(typedWord: "Tabbit's")
        store.observe(typedWord: "Tabbit")
        XCTAssertEqual(store.words, ["Tabbit"])
    }

    func testDoesNotLearnWhenTurnedOffOrAfterATypoFix() {
        preferences.learnVocabulary = false
        store.observe(typedWord: "GPU")
        store.observe(typedWord: "GPU")
        XCTAssertEqual(store.words, [])

        preferences.learnVocabulary = true
        store.observe(typedWord: "teh")
        store.suppress("teh")
        store.observe(typedWord: "teh")
        store.observe(typedWord: "teh")
        XCTAssertEqual(store.words, [])
    }

    func testRemoveAndClear() {
        preferences.learnedWords = ["Kaan", "LLM", "Tabbit"]
        store.remove("llm")
        XCTAssertEqual(store.words, ["Kaan", "Tabbit"])
        store.clear()
        XCTAssertEqual(store.words, [])
        XCTAssertEqual(preferences.learnedWords, [])
    }

    func testKeepsTheNewestWordsWhenFull() {
        preferences.learnedWords = (0..<VocabularyStore.maximumWords).map { "Word\($0)x" }
        store.observe(typedWord: "Zed")
        store.observe(typedWord: "Zed")
        XCTAssertEqual(store.words.count, VocabularyStore.maximumWords)
        XCTAssertEqual(store.words.last, "Zed")
        XCTAssertEqual(store.words.first, "Word1x")
    }
}

@MainActor
final class EngineSystemSpellCheckerTests: XCTestCase {
    func testFindsAndCorrectsAnEnglishTypo() throws {
        try XCTSkipUnless(NSSpellChecker.shared.availableLanguages.contains { $0.hasPrefix("en") },
                          "No English dictionary on this Mac")
        let checker = SystemSpellChecker.shared
        XCTAssertTrue(checker.isKnownWord("receive", language: "en"))
        XCTAssertFalse(checker.isKnownWord("recieve", language: "en"))
        XCTAssertEqual(checker.guesses(for: "recieve", language: "en").first, "receive")

        let detector = TypoDetector(spellChecker: checker)
        let match = detector.fix(prefix: "I will recieve ", suffix: "", vocabulary: [], declined: [])
        XCTAssertEqual(match?.fix, TypoFix(original: "recieve ", corrected: "receive "))
    }
}

/// "Tabbit" is a word: never "fixed", and learned into the macOS dictionary once per install.
@MainActor
final class EngineBrandWordTests: XCTestCase {
    private func preferences() -> Preferences {
        Preferences(defaults: UserDefaults(suiteName: "BrandWord-\(UUID().uuidString)")!)
    }

    func testTabbitIsNeverCorrected() {
        let detector = TypoDetector(spellChecker: FakeSpellChecker(guesses: ["tabbit": ["rabbit"], "zabbit": ["rabbit"]]))
        XCTAssertNil(detector.fix(prefix: "Tabbit ", suffix: "", vocabulary: [], declined: []))
        XCTAssertNil(detector.fix(prefix: "I use tabbit ", suffix: "", vocabulary: [], declined: []))
        XCTAssertNotNil(detector.fix(prefix: "I use zabbit ", suffix: "", vocabulary: [], declined: []), "a control word")
    }

    func testItIsLearnedOncePerInstall() {
        let checker = FakeSpellChecker()
        let prefs = preferences()
        BrandWord.learnIfNeeded(spellChecker: checker, preferences: prefs)
        XCTAssertEqual(checker.learnCalls, ["Tabbit"])
        XCTAssertTrue(prefs.hasLearnedBrandWord)
        BrandWord.learnIfNeeded(spellChecker: checker, preferences: prefs)
        checker.learnedWords = []
        BrandWord.learnIfNeeded(spellChecker: checker, preferences: prefs)
        XCTAssertEqual(checker.learnCalls, ["Tabbit"], "once: removing it from the dictionary is the user's choice")
    }

    func testAWordTheUserAlreadyHasIsNotLearnedAgain() {
        let checker = FakeSpellChecker()
        checker.learnedWords = ["Tabbit"]
        let prefs = preferences()
        BrandWord.learnIfNeeded(spellChecker: checker, preferences: prefs)
        XCTAssertEqual(checker.learnCalls, [])
        XCTAssertTrue(prefs.hasLearnedBrandWord)
    }

    func testTheFlagIsKeptAcrossLaunches() {
        let defaults = UserDefaults(suiteName: "BrandWord-\(UUID().uuidString)")!
        Preferences(defaults: defaults).hasLearnedBrandWord = true
        XCTAssertTrue(Preferences(defaults: defaults).hasLearnedBrandWord)
        XCTAssertFalse(Preferences(defaults: UserDefaults(suiteName: "BrandWord-\(UUID().uuidString)")!).hasLearnedBrandWord,
                       "an existing user updating gets it once")
    }
}
