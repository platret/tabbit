import Foundation

/// Where the caret sits, which decides how sure the model has to be before anything is shown.
struct CaretPosition: Equatable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        /// Right after a letter or digit: the model may finish the word being typed.
        case midWord
        /// Right after a letter or digit, and the model chose to start a new word (the typed word was complete).
        /// Only known once the model's first piece is in.
        case afterWord
        /// After a space (or other punctuation) in the middle of a sentence.
        case afterSpace
        /// After ", ", "; ", ": " or a dash.
        case afterClause
        /// After ". ", "! ", "? ", at a line start or at the very start.
        case sentenceStart
    }

    var kind: Kind
    /// Letters or digits follow the caret on the same line.
    var midLine: Bool
    /// The caret is inside the only word of the text: the suggestion may finish that word, and nothing more.
    var openingWord = false

    static let sentenceEnders: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
    static let clauseMarks: Set<Character> = [",", ";", ":", "—", "–"]

    static func classify(prefix: String, suffix: String) -> CaretPosition {
        let midLine = suffix.prefix { !$0.isNewline }.contains { $0.isLetter || $0.isNumber }
        guard let last = prefix.last else { return CaretPosition(kind: .sentenceStart, midLine: midLine) }
        if PromptBuilder.isWordCharacter(last) {
            let opening = wordCount(prefix: prefix, suffix: suffix, upTo: 2) < 2
            return CaretPosition(kind: .midWord, midLine: midLine, openingWord: opening)
        }
        let mark = prefix.reversed().first { !Self.isHorizontalSpace($0) }
        guard let mark, !mark.isNewline else { return CaretPosition(kind: .sentenceStart, midLine: midLine) }
        if sentenceEnders.contains(mark) { return CaretPosition(kind: .sentenceStart, midLine: midLine) }
        if clauseMarks.contains(mark) { return CaretPosition(kind: .afterClause, midLine: midLine) }
        return CaretPosition(kind: .afterSpace, midLine: midLine)
    }

    /// Words before the caret plus words after it on the same line, counted up to `limit`.
    static func wordCount(prefix: String, suffix: String, upTo limit: Int) -> Int {
        var words = 0
        for chunk in [Substring(prefix), suffix.prefix { !$0.isNewline }] {
            for _ in chunk.split(whereSeparator: { $0.isWhitespace || isHorizontalSpace($0) }) {
                words += 1
                if words >= limit { return words }
            }
        }
        return words
    }

    /// Also the characters without any width that web editors keep on lines that are empty (Obsidian, Slack).
    static func isHorizontalSpace(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\u{00A0}" || character == "\u{200B}" || character == "\u{FEFF}"
    }
}
