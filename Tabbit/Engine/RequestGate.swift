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
    static func modelRejection(for field: FieldSnapshot, typedWordIsComplete: Bool = false) -> GateRejection? {
        modelRejection(prefix: field.textBeforeCaret, suffix: field.textAfterCaret, typedWordIsComplete: typedWordIsComplete)
    }

    /// `suffix`: words after the caret on the same line count towards the two words ("the | is down again").
    /// `typedWordIsComplete`: the word before the caret is finished (`CompletionRequest.typedWordIsComplete`).
    nonisolated static func modelRejection(prefix: String, suffix: String = "", typedWordIsComplete: Bool = false) -> GateRejection? {
        let trimmed = prefix.reversed().drop { CaretPosition.isHorizontalSpace($0) }
        if let last = trimmed.first, last.isNewline { return .lineStart }
        if let last = prefix.last {
            if CaretPosition.sentenceEnders.contains(last) { return .finishedText }
            if last.unicodeScalars.contains(where: SuggestionGuard.isEmoji) { return .finishedText }
        }
        if CaretPosition.wordCount(prefix: prefix, suffix: suffix, upTo: 2) >= 2 { return nil }
        // Inside the first word: the filter lets the model finish that word, and nothing more. A finished one has
        // nothing left to finish.
        if !typedWordIsComplete, let last = prefix.last, PromptBuilder.isWordCharacter(last) { return nil }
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

    /// `text` ends with the whole of a suggestion that was just used up, and the suggestion ends in a word: that word is
    /// finished, since a suggestion only ever holds whole words. Not in scripts written without spaces, where nothing
    /// marks a word's end.
    static func endsWithFinishedWord(_ text: String, suggestion: String) -> Bool {
        guard let last = suggestion.last, PromptBuilder.isWordCharacter(last), !WordChunker.isUnspacedScript(last) else {
            return false
        }
        return self.text(text, endsWith: suggestion)
    }

    /// `continuation` goes on from the word before it rather than starting a new one: its first piece, up to the first
    /// space, holds a letter or digit ("s to Friday", "-up call"; not ", see you" or " tomorrow").
    static func lengthensWord<C: Collection<Character>>(_ continuation: C) -> Bool {
        guard let first = continuation.first, !first.isWhitespace else { return false }
        return continuation.prefix { !$0.isWhitespace }.contains { $0.isLetter || $0.isNumber }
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
