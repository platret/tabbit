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
