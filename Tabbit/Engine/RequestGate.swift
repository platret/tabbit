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
    /// The caret is at the start of a line: the model has nothing to go on and guesses.
    case lineStart
    /// The text ends in ".", "!", "?", "…" or an emoji with no space after it: the writer has finished.
    case finishedText
    /// Fewer than two words around the caret, and the caret is not inside the first word: too little to tell what
    /// comes next, or even the language. (Inside the first word, the model may still finish that word.)
    case tooShort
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

    /// A caret to suggest at, and no selection. The first of the caret-level rules, and all that an About me offer
    /// in a form field needs (an empty field is exactly where it goes).
    static func caretRejection(for field: FieldSnapshot) -> GateRejection? {
        if field.caretRect == nil { return .noCaret }
        if !field.selectedText.isEmpty { return .selection }
        return nil
    }

    /// Caret-level rules: is this a good moment to suggest something?
    static func suggestionRejection(for field: FieldSnapshot) -> GateRejection? {
        if let rejection = caretRejection(for: field) { return rejection }
        if TextRules.isBlank(field.textBeforeCaret) { return .blankPrefix }
        if TextRules.isMidWord(prefix: field.textBeforeCaret, suffix: field.textAfterCaret) { return .midWord }
        if TextRules.endsInLinkOrAddress(field.textBeforeCaret) { return .linkOrAddress }
        return nil
    }

    /// Spots where the model mostly guesses, so it is not asked at all. Checked after text shortcuts, typo fixes and
    /// learned phrases, which are known for sure and still work there.
    static func modelRejection(for field: FieldSnapshot) -> GateRejection? {
        modelRejection(prefix: field.textBeforeCaret, suffix: field.textAfterCaret)
    }

    /// `suffix`: words after the caret on the same line count towards the two words ("the | is down again").
    nonisolated static func modelRejection(prefix: String, suffix: String = "") -> GateRejection? {
        let trimmed = prefix.reversed().drop { CaretPosition.isHorizontalSpace($0) }
        if let last = trimmed.first, last.isNewline { return .lineStart }
        if let last = prefix.last {
            if CaretPosition.sentenceEnders.contains(last) { return .finishedText }
            if last.unicodeScalars.contains(where: SuggestionGuard.isEmoji) { return .finishedText }
        }
        if CaretPosition.wordCount(prefix: prefix, suffix: suffix, upTo: 2) >= 2 { return nil }
        // Inside the first word: the filter lets the model finish that word, and nothing more.
        if let last = prefix.last, PromptBuilder.isWordCharacter(last) { return nil }
        return .tooShort
    }
}

enum TextRules {
    /// How many trailing characters are compared to decide whether a field still holds the text we expect.
    static let comparisonLength = 64

    /// Folds the characters apps substitute while typing (no-break spaces, smart quotes) so comparisons survive them.
    static func normalized<S: StringProtocol>(_ text: S) -> String {
        String(text.map { character -> Character in
            switch character {
            case "\u{00A0}", "\u{202F}": return " "
            case "\u{2018}", "\u{2019}": return "'"
            case "\u{201C}", "\u{201D}": return "\""
            default: return character
            }
        })
    }

    /// Chrome's rich text boxes keep the space typed last as a no-break space, and turn it into a plain one later.
    static func plainLastSpace(_ text: String) -> String {
        text.last == "\u{00A0}" ? text.dropLast() + " " : text
    }

    /// `normalized`, then lower-cased: for comparisons where letter case does not matter either.
    static func folded(_ character: Character) -> Character {
        let folded = normalized(String(character)).lowercased()
        return folded.count == 1 ? folded.first! : character
    }

    /// True when `inserted` would stick to the word after the caret: "forgot to|turn off". Not after a hyphen, an
    /// apostrophe or an opening bracket, and not in scripts written without spaces.
    static func needsSpace(between inserted: String, and after: String) -> Bool {
        guard let last = inserted.last, let next = after.first, next.isLetter || next.isNumber,
              !WordChunker.isUnspacedScript(last), !WordChunker.isUnspacedScript(next) else { return false }
        return last.isLetter || last.isNumber || ",;:.!?…)".contains(last)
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
