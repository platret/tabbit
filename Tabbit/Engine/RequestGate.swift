import Foundation

enum GateRejection: String {
    case inactive
    case secureField
    case ownApp
    case appBlocked
    case siteBlocked
    case noCaret
    case selection
    case blankPrefix
    case midWord
    case linkOrAddress
}

/// Decides whether the focused field may get a suggestion.
@MainActor
enum RequestGate {
    /// Field-level rules: may Tabbit look at this field at all (suggestions, typo fixes, word counts)?
    static func eligibility(of field: FieldSnapshot, preferences: Preferences) -> GateRejection? {
        if !preferences.isActive { return .inactive }
        if field.isSecure { return .secureField }
        if field.appBundleID == Brand.bundleID { return .ownApp }
        if preferences.isBlocked(bundleID: field.appBundleID) { return .appBlocked }
        if preferences.isBlocked(host: field.browserHost) { return .siteBlocked }
        return nil
    }

    /// Caret-level rules: is this a good moment to suggest something?
    static func suggestionRejection(for field: FieldSnapshot) -> GateRejection? {
        if field.caretRect == nil { return .noCaret }
        if !field.selectedText.isEmpty { return .selection }
        if TextRules.isBlank(field.textBeforeCaret) { return .blankPrefix }
        if TextRules.isMidWord(prefix: field.textBeforeCaret, suffix: field.textAfterCaret) { return .midWord }
        if TextRules.endsInLinkOrAddress(field.textBeforeCaret) { return .linkOrAddress }
        return nil
    }
}

enum TextRules {
    /// How many trailing characters are compared to decide whether a field still holds the text we expect.
    static let comparisonLength = 64

    /// Folds the characters apps substitute while typing (no-break spaces, smart quotes) so comparisons survive them.
    static func normalized<S: StringProtocol>(_ text: S) -> String {
        String(text.map { character -> Character in
            switch character {
            case "\u{00A0}": return " "
            case "\u{2018}", "\u{2019}": return "'"
            case "\u{201C}", "\u{201D}": return "\""
            default: return character
            }
        })
    }

    static func text(_ text: String, endsWith tail: String) -> Bool {
        normalized(text.suffix(tail.count)) == normalized(tail)
    }

    static func sameEnding(_ a: String, _ b: String) -> Bool {
        normalized(a.suffix(comparisonLength)) == normalized(b.suffix(comparisonLength))
    }

    static func isBlank<S: StringProtocol>(_ text: S) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    /// The caret sits between two letters or digits, i.e. inside a word.
    static func isMidWord(prefix: String, suffix: String) -> Bool {
        guard let before = prefix.last, let after = suffix.first else { return false }
        return (before.isLetter || before.isNumber) && (after.isLetter || after.isNumber)
    }

    /// The token right before the caret looks like a URL, path or e-mail address, where prose suggestions only get in the way.
    static func endsInLinkOrAddress(_ prefix: String) -> Bool {
        let token = prefix.reversed().prefix { !$0.isWhitespace }.reversed()
        let text = String(token).lowercased()
        guard !text.isEmpty else { return false }
        if text.contains("://") || text.hasPrefix("www.") { return true }
        if let at = text.firstIndex(of: "@"), at != text.startIndex { return true }
        return text.contains("/") && text.contains(".")
    }
}
