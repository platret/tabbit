import Foundation

/// The built-in ways to rewrite a selection, in the order the panel lists them until the user changes it
/// (`RewritePreset`). The position in `allCases` is also the number key that picks the tone in the onboarding practice.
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
        case .professional: return tr("Professional")
        case .casual: return tr("Casual")
        case .friendly: return tr("Friendly")
        case .shorter: return tr("Shorter")
        case .longer: return tr("Longer")
        case .fixGrammar: return tr("Fix grammar")
        case .simplify: return tr("Simplify")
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

    /// The number key that picks this tone in the practice (1-based).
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

/// What the user asked for: a tone or a preset of their own, a free-form instruction, or both (the instruction is then
/// applied on top). Or a translation, optionally with an instruction on top.
struct RewriteInstruction: Equatable {
    var tone: RewriteTone?
    var custom: String?
    /// Translate into this language instead of rewriting. Set only by `init(translation:custom:)`, so a translation
    /// never carries a tone (the prompts would ignore it).
    private(set) var translation: WritingLanguage?
    /// The user's own preset, or a tone whose name or prompt they changed. nil for a tone as Tabbit ships it, which
    /// needs nothing but `tone`. A copy, so "Try again" repeats exactly what ran.
    private(set) var preset: RewritePreset?

    init?(tone: RewriteTone?, custom: String?) {
        let custom = Self.trimmed(custom)
        guard tone != nil || custom != nil else { return nil }
        self.tone = tone
        self.custom = custom
    }

    /// nil for Translate, which needs a language.
    init?(preset: RewritePreset, custom: String?) {
        guard preset.id != .translate else { return nil }
        self.tone = preset.tone
        self.custom = Self.trimmed(custom)
        self.preset = preset.isCustom || preset.isChangedBuiltIn ? preset : nil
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

    /// The panel's chip this came from; nil for the instruction field on its own.
    var presetID: RewritePreset.ID? {
        translation == nil ? preset?.id ?? tone.map(RewritePreset.ID.tone) : .translate
    }

    /// Short label for the panel, e.g. "Shorter", "Shorter + your note" or "Deutsch".
    var label: String {
        if let translation {
            return custom == nil ? translation.nativeName : tr("\(translation.nativeName) + your note")
        }
        switch (preset?.name ?? tone?.title, custom) {
        case let (name?, nil): return name
        case let (name?, _?): return tr("\(name) + your note")
        default: return tr("Your instruction")
        }
    }

    /// The model is asked for ss: only for a translation into German, and only with the setting on.
    func usesSwissSpelling(_ swissSpelling: Bool) -> Bool {
        swissSpelling && translation == .german
    }

    /// The model's answer in the spelling the user picked in Settings. A rewrite keeps the spelling of its `original`:
    /// with Swiss spelling on, an ß only stays when the text had one before (a mail that goes to Germany).
    func respelled(_ text: String, original: String, swiss: Bool, british: Bool) -> String {
        if usesSwissSpelling(swiss) || (swiss && translation == nil && SwissSpelling.applied(to: original) == original) {
            return SwissSpelling.applied(to: text)
        }
        return british && translation == .english ? BritishSpelling.applied(to: text) : text
    }

    // MARK: Messages (the panel and the Shortcuts actions say the same)

    /// What to say when the model failed.
    static func failedMessage(translating: Bool, reason: String) -> String {
        translating ? tr("Couldn’t translate this time. \(reason)") : tr("Couldn’t rewrite this time. \(reason)")
    }

    /// What to say when the model's answer cleans up to nothing.
    static func emptyResultMessage(translating: Bool) -> String {
        translating ? tr("The model came back empty. Try again or pick another language.")
            : tr("The model came back empty. Try again or pick another tone.")
    }
}

/// The Translate chip and the languages it offers.
enum RewriteTranslation {
    static var title: String { tr("Translate") }
    static let symbolName = "globe"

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
