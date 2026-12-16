import Foundation
import os

/// Names, acronyms and product names the user types that the dictionary does not know.
/// A word is learned once the user has typed the same word twice; learned words go into prompts
/// and are never "fixed". Sightings stay in memory for the session; learned words are stored in
/// `Preferences.learnedWords` (with `Preferences.learnedPhrases`, the user's name and the About me details, the only
/// text Tabbit stores).
@MainActor
final class VocabularyStore {
    static let maximumWords = 500
    nonisolated static let defaultRequiredSightings = 2
    /// Bounds memory if someone types a lot of unknown words without repeating them.
    private static let maximumTrackedSightings = 1_000

    private let preferences: Preferences
    private let spellChecker: SpellChecking
    private let requiredSightings: Int
    private var sightings: [String: Int] = [:]
    /// Lower-cased words the user had corrected this session: typos, not names.
    private var suppressed: Set<String> = []
    private let logger = Logger(subsystem: Brand.bundleID, category: "Vocabulary")

    init(preferences: Preferences, spellChecker: SpellChecking? = nil, requiredSightings: Int = defaultRequiredSightings) {
        self.preferences = preferences
        self.spellChecker = spellChecker ?? SystemSpellChecker.shared
        self.requiredSightings = max(1, requiredSightings)
    }

    /// Learned words, oldest first.
    var words: [String] { preferences.learnedWords }

    func contains(_ word: String) -> Bool {
        words.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    }

    /// Call for every word the user finished typing in an eligible (non-secure, not blocked) field.
    func observe(typedWord: String) {
        guard preferences.learnVocabulary,
              let word = Self.learnableForm(of: typedWord),
              !suppressed.contains(word.lowercased()),
              !contains(word),
              !spellChecker.isKnownWord(word, language: nil) else { return }

        let count = sightings[word, default: 0] + 1
        guard count >= requiredSightings else {
            if sightings.count >= Self.maximumTrackedSightings { sightings.removeAll() }
            sightings[word] = count
            return
        }
        sightings[word] = nil
        learn(word)
    }

    /// The user accepted a typo fix for this word: it is a misspelling, so do not learn it this session.
    func suppress(_ word: String) {
        suppressed.insert(word.lowercased())
        sightings[word] = nil
    }

    /// The user undid the typo fix for this word: it may be meant as typed, so it can be learned again.
    func unsuppress(_ word: String) {
        suppressed.remove(word.lowercased())
    }

    func remove(_ word: String) {
        preferences.learnedWords.removeAll { $0.caseInsensitiveCompare(word) == .orderedSame }
        sightings[word] = nil
    }

    func clear() {
        preferences.learnedWords = []
        sightings.removeAll()
    }

    /// The form worth learning ("Kaan's" → "Kaan"), or nil for things that are not words.
    static func learnableForm(of typedWord: String) -> String? {
        var word = typedWord
        for possessive in ["'s", "\u{2019}s"] where word.hasSuffix(possessive) {
            word.removeLast(possessive.count)
        }
        guard (2...40).contains(word.count),
              word.first?.isLetter == true,
              word.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "'" || $0 == "\u{2019}" })
        else { return nil }
        return word
    }

    private func learn(_ word: String) {
        var learned = preferences.learnedWords
        learned.append(word)
        if learned.count > Self.maximumWords {
            learned.removeFirst(learned.count - Self.maximumWords)
        }
        preferences.learnedWords = learned
        logger.debug("Learned a new word (\(learned.count) in total)")
    }
}
