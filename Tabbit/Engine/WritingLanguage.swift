import Foundation

/// A language Tabbit can tell apart in the text before the caret (`LanguageDetection`). English is the default:
/// it adds nothing to the prompt, so English suggestions stay exactly as they were.
enum WritingLanguage: String, CaseIterable {
    case english = "en", german = "de", french = "fr", italian = "it", spanish = "es"

    /// The English name, as the prompt says it.
    var name: String {
        switch self {
        case .english: return "English"
        case .german: return "German"
        case .french: return "French"
        case .italian: return "Italian"
        case .spanish: return "Spanish"
        }
    }

    /// The language's own name, as the Translate chips and the Shortcuts picker show it.
    var nativeName: String {
        switch self {
        case .english: return "English"
        case .german: return "Deutsch"
        case .french: return "Français"
        case .italian: return "Italiano"
        case .spanish: return "Español"
        }
    }

    /// The prompt header line that keeps the model in this language; nil for English.
    var promptLine: String? {
        self == .english ? nil : "Language: \(name). Continue in \(name)."
    }

    /// Asks for Swiss spelling in German text (see `SwissSpelling`).
    static let swissSpellingLine = "Use Swiss spelling: write ss, never ß."

    /// The spell checker language for typo fixes ("de", "fr", …).
    var spellCheckerLanguage: String { rawValue }
}
