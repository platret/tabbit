import AppKit
import NaturalLanguage

/// The dictionary behind typo fixes and vocabulary learning.
@MainActor
protocol SpellChecking: AnyObject {
    /// `language` is a spell checker language such as "en" or "de_DE"; nil checks the user's preferred languages.
    func isKnownWord(_ word: String, language: String?) -> Bool
    /// Corrections for a misspelled word, best first.
    func guesses(for word: String, language: String?) -> [String]
    /// The spell checker language the text is written in, when it can be told.
    func language(of text: String) -> String?
    /// The user's spelling languages, most preferred first ("en_GB", "de_CH", …).
    var preferredLanguages: [String] { get }
    /// Whether the word is in the user's own macOS dictionary (learned with "Learn Spelling").
    func hasLearnedWord(_ word: String) -> Bool
    /// Adds the word to the user's own macOS dictionary, for every app.
    func learnWord(_ word: String)
}

/// "Tabbit" is a word: macOS learns it once per install, and Tabbit's own word checks never take it for a typo.
@MainActor
enum BrandWord {
    static let name = Brand.name

    static func isBrandName(_ word: String) -> Bool {
        word.caseInsensitiveCompare(name) == .orderedSame
    }

    /// Teaches the system spell checker the app's name, once per install (existing users get it once after updating).
    /// Never from a test host: that would write to the real user dictionary.
    static func learnIfNeeded(spellChecker: SpellChecking, preferences: Preferences) {
        guard !preferences.hasLearnedBrandWord else { return }
        if !spellChecker.hasLearnedWord(name) { spellChecker.learnWord(name) }
        preferences.hasLearnedBrandWord = true
    }
}

enum SpellingLanguage {
    /// "en_GB" → "en". Script subtags such as "zh-Hans" are kept, as NaturalLanguage uses them.
    static func base(of spellCheckerLanguage: String) -> String {
        String(spellCheckerLanguage.prefix { $0 != "_" })
    }
}

/// `NSSpellChecker`, with the language picked from the user's spelling languages by looking at the text.
@MainActor
final class SystemSpellChecker: SpellChecking {
    static let shared = SystemSpellChecker()

    private let checker = NSSpellChecker.shared
    private let documentTag = NSSpellChecker.uniqueSpellDocumentTag()

    func isKnownWord(_ word: String, language: String?) -> Bool {
        if BrandWord.isBrandName(word) { return true }
        let misspelled = checker.checkSpelling(
            of: word, startingAt: 0, language: language, wrap: false,
            inSpellDocumentWithTag: documentTag, wordCount: nil
        )
        return misspelled.location == NSNotFound
    }

    func guesses(for word: String, language: String?) -> [String] {
        let range = NSRange(location: 0, length: (word as NSString).length)
        var result: [String] = []
        if let language,
           let correction = checker.correction(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: documentTag) {
            result.append(correction)
        }
        let guesses = checker.guesses(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: documentTag) ?? []
        for guess in guesses where !result.contains(guess) {
            result.append(guess)
        }
        return result
    }

    var preferredLanguages: [String] { checker.userPreferredLanguages }

    func hasLearnedWord(_ word: String) -> Bool { checker.hasLearnedWord(word) }

    func learnWord(_ word: String) { checker.learnWord(word) }

    func language(of text: String) -> String? {
        let preferred = checker.userPreferredLanguages
        guard preferred.count > 1 else { return preferred.first }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = preferred.map { NLLanguage(rawValue: SpellingLanguage.base(of: $0)) }
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        return preferred.first { SpellingLanguage.base(of: $0) == dominant.rawValue }
    }
}
