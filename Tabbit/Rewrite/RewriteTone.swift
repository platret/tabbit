import Foundation

/// The preset ways to rewrite a selection, in the order the panel lists them.
/// The position in `allCases` is also the number key that picks the tone (1 for the first).
enum RewriteTone: String, CaseIterable, Identifiable {
    case professional
    case casual
    case friendly
    case shorter
    case longer
    case fixGrammar
    case simplify

    var id: String { rawValue }

    var title: String {
        switch self {
        case .professional: return "Professional"
        case .casual: return "Casual"
        case .friendly: return "Friendly"
        case .shorter: return "Shorter"
        case .longer: return "Longer"
        case .fixGrammar: return "Fix grammar"
        case .simplify: return "Simplify"
        }
    }

    /// SF Symbol shown on the tone chip.
    var symbolName: String {
        switch self {
        case .professional: return "briefcase"
        case .casual: return "cup.and.saucer"
        case .friendly: return "face.smiling"
        case .shorter: return "arrow.down.right.and.arrow.up.left"
        case .longer: return "arrow.up.left.and.arrow.down.right"
        case .fixGrammar: return "checkmark.seal"
        case .simplify: return "wand.and.stars"
        }
    }

    /// The number key that picks this tone in the panel (1-based).
    var shortcutNumber: Int {
        (Self.allCases.firstIndex(of: self) ?? 0) + 1
    }

    /// The tone for a number key, or nil when the number is out of range.
    init?(shortcutNumber: Int) {
        let index = shortcutNumber - 1
        guard Self.allCases.indices.contains(index) else { return nil }
        self = Self.allCases[index]
    }
}

/// What the user asked for: a preset tone, a free-form instruction, or both (the instruction is then applied on top
/// of the tone). Or a translation, optionally with an instruction on top.
struct RewriteInstruction: Equatable {
    var tone: RewriteTone?
    var custom: String?
    /// Translate into this language instead of rewriting. Set only by `init(translation:custom:)`, so a translation
    /// never carries a tone (the prompts would ignore it).
    private(set) var translation: WritingLanguage?

    init?(tone: RewriteTone?, custom: String?) {
        let custom = Self.trimmed(custom)
        guard tone != nil || custom != nil else { return nil }
        self.tone = tone
        self.custom = custom
    }

    /// A translation needs nothing but the language; the instruction field's text goes on top when there is any.
    init(translation: WritingLanguage, custom: String?) {
        self.translation = translation
        self.custom = Self.trimmed(custom)
    }

    /// The instruction without surrounding whitespace; nil when nothing is left.
    private static func trimmed(_ custom: String?) -> String? {
        let trimmed = custom?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    /// Short label for the panel, e.g. "Shorter", "Shorter + your note" or "Deutsch".
    var label: String {
        if let translation {
            return custom == nil ? translation.nativeName : "\(translation.nativeName) + your note"
        }
        switch (tone, custom) {
        case let (tone?, nil): return tone.title
        case let (tone?, _?): return "\(tone.title) + your note"
        default: return "Your instruction"
        }
    }

    /// German output written with ss: only a translation into German, and only with the setting on.
    func usesSwissSpelling(_ swissSpelling: Bool) -> Bool {
        swissSpelling && translation == .german
    }

    // MARK: Messages (the panel and the Shortcuts actions say the same)

    /// "rewrite", or "translate" for a translation: "Couldn’t translate this time."
    static func verb(translating: Bool) -> String { translating ? "translate" : "rewrite" }

    /// What to say when the model's answer cleans up to nothing.
    static func emptyResultMessage(translating: Bool) -> String {
        "The model came back empty. Try again or pick another \(translating ? "language" : "tone")."
    }
}

/// The Translate chip and the languages it offers.
enum RewriteTranslation {
    static let title = "Translate"
    static let symbolName = "globe"
    /// The number key of the Translate chip: the one after the tones (8).
    static var shortcutNumber: Int { RewriteTone.allCases.count + 1 }

    /// The language chips for a selection, in order (number keys 1…): every language except the selection's own,
    /// the last one used first, then `WritingLanguage.allCases` order. All five when the selection's language is unknown.
    static func offeredLanguages(source: WritingLanguage?, last: WritingLanguage?) -> [WritingLanguage] {
        var languages = WritingLanguage.allCases.filter { $0 != source }
        if let last, let index = languages.firstIndex(of: last) {
            languages.remove(at: index)
            languages.insert(last, at: 0)
        }
        return languages
    }
}
