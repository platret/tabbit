import AppIntents

/// The rewrite tones as Shortcuts sees them: every `RewriteTone`, plus "Custom instruction" for a
/// free-form instruction on its own. App Intents needs literal display names, so they are spelled out
/// here; a test keeps them in step with `RewriteTone`.
enum IntentRewriteTone: String, AppEnum {
    case professional
    case casual
    case friendly
    case shorter
    case longer
    case fixGrammar
    case simplify
    case customInstruction

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tone"

    static let caseDisplayRepresentations: [IntentRewriteTone: DisplayRepresentation] = [
        .professional: DisplayRepresentation(title: "Professional", image: .init(systemName: "briefcase")),
        .casual: DisplayRepresentation(title: "Casual", image: .init(systemName: "cup.and.saucer")),
        .friendly: DisplayRepresentation(title: "Friendly", image: .init(systemName: "face.smiling")),
        .shorter: DisplayRepresentation(title: "Shorter", image: .init(systemName: "arrow.down.right.and.arrow.up.left")),
        .longer: DisplayRepresentation(title: "Longer", image: .init(systemName: "arrow.up.left.and.arrow.down.right")),
        .fixGrammar: DisplayRepresentation(title: "Fix grammar", image: .init(systemName: "checkmark.seal")),
        .simplify: DisplayRepresentation(title: "Simplify", image: .init(systemName: "wand.and.stars")),
        .customInstruction: DisplayRepresentation(
            title: "Custom instruction",
            subtitle: "Only follow the instruction",
            image: .init(systemName: "text.bubble")
        ),
    ]

    /// The preset tone, or nil for "Custom instruction".
    var rewriteTone: RewriteTone? { RewriteTone(rawValue: rawValue) }

    init(_ tone: RewriteTone) {
        // Raw values are shared with `RewriteTone`; the fallback is unreachable while the test passes.
        self = IntentRewriteTone(rawValue: tone.rawValue) ?? .customInstruction
    }

    /// What to send to the model: the tone with the optional instruction on top, or the instruction alone.
    func instruction(custom: String?) throws -> RewriteInstruction {
        guard let instruction = RewriteInstruction(tone: rewriteTone, custom: custom) else {
            throw TabbitIntentError.emptyInstruction
        }
        return instruction
    }
}

/// The languages Tabbit translates into, as Shortcuts sees them. Literal names (App Intents needs them); a test
/// keeps them in step with `WritingLanguage.nativeName`.
enum IntentWritingLanguage: String, AppEnum {
    case english = "en", german = "de", french = "fr", italian = "it", spanish = "es"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Language"

    static let caseDisplayRepresentations: [IntentWritingLanguage: DisplayRepresentation] = [
        .english: "English",
        .german: "Deutsch",
        .french: "Français",
        .italian: "Italiano",
        .spanish: "Español",
    ]

    var writingLanguage: WritingLanguage {
        // Raw values are shared with `WritingLanguage`; the fallback is unreachable while the test passes.
        WritingLanguage(rawValue: rawValue) ?? .english
    }

    init(_ language: WritingLanguage) {
        self = IntentWritingLanguage(rawValue: language.rawValue) ?? .english
    }
}

/// Settings pages that "Open Tabbit Settings" can jump to. Raw values match `SettingsPage`.
enum IntentSettingsPage: String, AppEnum {
    case general, statistics, style, aboutMe, models, permissions, keyboard, shortcuts, blocklist, support, about

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Settings Page"

    static let caseDisplayRepresentations: [IntentSettingsPage: DisplayRepresentation] = [
        .general: DisplayRepresentation(title: "General", image: .init(systemName: "gearshape")),
        .statistics: DisplayRepresentation(title: "Statistics", image: .init(systemName: "chart.bar")),
        .style: DisplayRepresentation(title: "Style", image: .init(systemName: "text.bubble")),
        .aboutMe: DisplayRepresentation(title: "About me", image: .init(systemName: "person.crop.circle")),
        .models: DisplayRepresentation(title: "Models", image: .init(systemName: "cpu")),
        .permissions: DisplayRepresentation(title: "Permissions", image: .init(systemName: "checkmark.shield")),
        .keyboard: DisplayRepresentation(title: "Keyboard", image: .init(systemName: "keyboard")),
        .shortcuts: DisplayRepresentation(title: "Shortcuts", image: .init(systemName: "text.insert")),
        .blocklist: DisplayRepresentation(title: "Blocklist", image: .init(systemName: "nosign")),
        .support: DisplayRepresentation(title: "Support", image: .init(systemName: "heart")),
        .about: DisplayRepresentation(title: "About", image: .init(systemName: "info.circle")),
    ]

    var page: SettingsPage { SettingsPage(rawValue: rawValue) ?? .general }
}
