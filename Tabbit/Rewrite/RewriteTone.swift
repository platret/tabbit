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

/// What the user asked for: a preset tone, a free-form instruction, or both
/// (the instruction is then applied on top of the tone).
struct RewriteInstruction: Equatable {
    var tone: RewriteTone?
    var custom: String?

    init?(tone: RewriteTone?, custom: String?) {
        let trimmed = custom?.trimmingCharacters(in: .whitespacesAndNewlines)
        let custom = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard tone != nil || custom != nil else { return nil }
        self.tone = tone
        self.custom = custom
    }

    /// Short label for the panel, e.g. "Shorter" or "Shorter + your note".
    var label: String {
        switch (tone, custom) {
        case let (tone?, nil): return tone.title
        case let (tone?, _?): return "\(tone.title) + your note"
        default: return "Your instruction"
        }
    }
}
