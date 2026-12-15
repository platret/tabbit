import XCTest
@testable import Tabbit

/// The General page's "Add a word or phrase" field and the learned phrases list.
@MainActor
final class SettingsPhrasesTests: XCTestCase {
    private func makePreferences() -> Preferences {
        Preferences(defaults: UserDefaults(suiteName: "SettingsPhrasesTests-\(UUID().uuidString)")!)
    }

    // MARK: Adding from the field

    func testOneWordGoesToWordsAndSeveralToPhrases() {
        let preferences = makePreferences()
        let store = PhraseStore(preferences: preferences)

        XCTAssertEqual(store.add("  Kubernetes "), .addedWord("Kubernetes"))
        XCTAssertEqual(store.add("Thanks   for the\nquick reply."), .addedPhrase("Thanks for the quick reply."))
        XCTAssertEqual(store.add("Ada Lovelace"), .addedPhrase("Ada Lovelace"), "two words are a phrase, even a name")

        XCTAssertEqual(preferences.learnedWords, ["Kubernetes"])
        XCTAssertEqual(preferences.learnedPhrases, ["Thanks for the quick reply.", "Ada Lovelace"])
        XCTAssertEqual(store.phrases, preferences.learnedPhrases)
    }

    func testAddingWorksWhileLearningIsOff() {
        let preferences = makePreferences()
        XCTAssertFalse(preferences.learnPhrases)
        XCTAssertEqual(PhraseStore.add("See you on Monday.", to: preferences), .addedPhrase("See you on Monday."))
        XCTAssertEqual(preferences.learnedPhrases, ["See you on Monday."])
    }

    func testDuplicatesInAnyCapitalisationKeepTheNewSpelling() {
        let preferences = makePreferences()
        let store = PhraseStore(preferences: preferences)
        store.add("tabbit")
        store.add("let me know if that works")

        XCTAssertEqual(store.add("Tabbit"), .alreadyAdded)
        XCTAssertEqual(store.add("Let me know if that works."), .alreadyAdded)
        XCTAssertEqual(preferences.learnedWords, ["Tabbit"])
        XCTAssertEqual(preferences.learnedPhrases, ["Let me know if that works."])
    }

    func testEmptyAndTooLongAreIgnored() {
        let preferences = makePreferences()
        let store = PhraseStore(preferences: preferences)
        XCTAssertEqual(store.add(""), .empty)
        XCTAssertEqual(store.add("   \n "), .empty)
        XCTAssertEqual(store.add(String(repeating: "word ", count: 20)), .tooLong)
        XCTAssertTrue(preferences.learnedWords.isEmpty)
        XCTAssertTrue(preferences.learnedPhrases.isEmpty)
    }

    func testRemovingAndClearingPhrasesLeavesWordsAlone() {
        let preferences = makePreferences()
        let store = PhraseStore(preferences: preferences)
        store.add("Acme")
        store.add("Thanks for the quick reply.")
        store.add("Talk soon")

        store.remove("THANKS FOR THE QUICK REPLY")
        XCTAssertEqual(preferences.learnedPhrases, ["Talk soon"])
        store.clear()
        XCTAssertTrue(preferences.learnedPhrases.isEmpty)
        XCTAssertEqual(preferences.learnedWords, ["Acme"])
    }

    // MARK: What the page says

    func testFeedbackSaysWhereTheTextWent() {
        XCTAssertEqual(LearnedTextEditing.feedback(for: .addedWord("Acme")),
                       .init(text: "Added “Acme” to your words.", isError: false))
        XCTAssertEqual(LearnedTextEditing.feedback(for: .addedPhrase("Talk soon")),
                       .init(text: "Added “Talk soon” to your phrases.", isError: false))
        XCTAssertEqual(LearnedTextEditing.feedback(for: .alreadyAdded)?.isError, false)
        XCTAssertEqual(LearnedTextEditing.feedback(for: .tooLong)?.isError, true)
        XCTAssertNil(LearnedTextEditing.feedback(for: .empty))
    }

    func testCopyHasNoExclamationMarks() {
        let outcomes: [PhraseStore.AddOutcome] = [.addedWord("a"), .addedPhrase("a b"), .alreadyAdded, .tooLong]
        for outcome in outcomes {
            XCTAssertFalse(LearnedTextEditing.feedback(for: outcome)?.text.contains("!") ?? true)
        }
    }

    func testDraftChecksMatchTheStore() {
        XCTAssertFalse(LearnedTextEditing.canAdd(""))
        XCTAssertFalse(LearnedTextEditing.canAdd("  \t "))
        XCTAssertTrue(LearnedTextEditing.canAdd(" a "))
        XCTAssertTrue(LearnedTextEditing.canAdd("42"))
        XCTAssertTrue(LearnedTextEditing.canAdd("Zoë"))
        // Punctuation alone has nothing to suggest: Add stays off instead of clearing the field without a word.
        XCTAssertFalse(LearnedTextEditing.canAdd("..."))
        XCTAssertFalse(LearnedTextEditing.canAdd("-"))
        XCTAssertFalse(LearnedTextEditing.canAdd("- -"))
        XCTAssertFalse(LearnedTextEditing.canAdd(" ?! \u{2026} "))

        let limit = PhraseRules.maximumLength
        XCTAssertFalse(LearnedTextEditing.isTooLong(String(repeating: "a", count: limit)))
        XCTAssertTrue(LearnedTextEditing.isTooLong(String(repeating: "a", count: limit + 1)))
        // Extra spaces are tidied before counting, as the store does.
        let spaced = "  " + String(repeating: "a", count: limit - 2) + "     b  "
        XCTAssertFalse(LearnedTextEditing.isTooLong(spaced))
        XCTAssertNotEqual(PhraseStore.add(spaced, to: makePreferences()), .tooLong)
    }

    func testPhrasesListNewestFirstAndCounts() {
        XCTAssertEqual(LearnedTextEditing.newestFirst(["old one", "middle one", "new one"]),
                       ["new one", "middle one", "old one"])
        XCTAssertEqual(LearnedTextEditing.count(1, "phrase", "phrases"), "1 phrase")
        XCTAssertEqual(LearnedTextEditing.count(0, "phrase", "phrases"), "0 phrases")
        XCTAssertEqual(LearnedTextEditing.count(12, "word", "words"), "12 words")
    }

    // MARK: Search

    func testSearchFindsThePhraseSettings() {
        XCTAssertEqual(SettingsSearchIndex.search("learn my").first?.title, "Learn my phrases")
        XCTAssertTrue(SettingsSearchIndex.search("phrases").contains { $0.title == "Learn my phrases" })
        XCTAssertTrue(SettingsSearchIndex.search("sentences").contains { $0.title == "Learn my phrases" })
        XCTAssertEqual(SettingsSearchIndex.search("add a word").first?.title, "Add a word or phrase")
        XCTAssertTrue(SettingsSearchIndex.search("custom dictionary").contains { $0.title == "Add a word or phrase" })
        XCTAssertTrue(SettingsSearchIndex.search("phrases").allSatisfy { $0.page == .general })
    }
}
