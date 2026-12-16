import Foundation

/// Turns raw model output into the text that replaces the selection.
/// Small models like to wrap their answer ("Here is the rewritten text:", quotes, code fences, notes);
/// everything here removes such wrapping without touching wording the original text itself had.
enum RewriteOutputCleaner {
    /// - Parameters:
    ///   - isFinal: false while tokens are still streaming in. Partial output only gets the edits that are safe
    ///     before the end is known (a closing quote or a trailing note may still change).
    ///   - translation: the target language when the output is a translation. The original then says nothing about
    ///     the output's wording, so less is stripped: only what clearly talks about the translation.
    static func clean(_ raw: String, original: String, isFinal: Bool, translation: WritingLanguage? = nil) -> String {
        var text = stripThinking(raw, original: original, isFinal: isFinal).trimmingLeadingWhitespace()
        text = stripTextTags(text, isFinal: isFinal)
        text = stripCodeFence(text, original: original, isFinal: isFinal)
        text = stripPreamble(text, original: original, translation: translation).trimmingLeadingWhitespace()
        if isFinal {
            text = stripTrailingNote(text, original: original, translation: translation)
            text = stripSurroundingQuotes(text.trimmingCharacters(in: .whitespacesAndNewlines), original: original,
                                          translation: translation)
        } else {
            text = stripOpeningQuote(text, original: original, translation: translation)
        }
        return text.trimmingTrailingWhitespace()
    }

    /// Puts back the whitespace around the original selection (e.g. a trailing line break),
    /// so replacing a whole line keeps the lines below where they were.
    static func restoringSurroundingWhitespace(of original: String, to result: String) -> String {
        let leading = original.prefix { $0.isWhitespace }
        let trailing = original.reversed().prefix { $0.isWhitespace }.reversed()
        guard leading.count < original.count else { return result }
        return String(leading) + result + String(trailing)
    }

    /// True when the raw output is nothing but a thinking model's reasoning (no answer after it).
    static func isOnlyThinking(_ raw: String, original: String) -> Bool {
        let trimmed = raw.trimmingLeadingWhitespace()
        guard trimmed.hasPrefix(thinkOpen) || (trimmed.contains(thinkClose) && !original.contains(thinkClose)) else { return false }
        return clean(raw, original: original, isFinal: true).isEmpty
    }

    // MARK: - Steps

    private static let thinkOpen = "<think>"
    private static let thinkClose = "</think>"

    /// Thinking models (served by Ollama or LM Studio without separate reasoning) start with
    /// `<think>…</think>`; some templates open the block themselves, so only `</think>` arrives. None of it is
    /// the rewrite. An unclosed block hides everything: the answer has not started yet.
    private static func stripThinking(_ raw: String, original: String, isFinal: Bool) -> String {
        guard !original.contains(thinkOpen), !original.contains(thinkClose) else { return raw }
        let text = raw.trimmingLeadingWhitespace()
        if text.hasPrefix(thinkOpen) {
            guard let close = text.range(of: thinkClose) else { return "" }
            return String(text[close.upperBound...])
        }
        if !isFinal, !text.isEmpty, thinkOpen.hasPrefix(text) {
            // "<thi" still arriving.
            return ""
        }
        if let close = text.range(of: thinkClose) {
            return String(text[close.upperBound...])
        }
        return text
    }

    private static func stripTextTags(_ text: String, isFinal: Bool) -> String {
        var text = text
        if text.hasPrefix("<text>") { text = String(text.dropFirst("<text>".count)).trimmingLeadingNewlines() }
        let trimmedEnd = text.trimmingTrailingWhitespace()
        if trimmedEnd.hasSuffix("</text>") {
            return String(trimmedEnd.dropLast("</text>".count))
        }
        if !isFinal, let lastOpen = text.lastIndex(of: "<"), "</text>".hasPrefix(text[lastOpen...]) {
            // A closing tag that is still arriving token by token.
            return String(text[..<lastOpen])
        }
        return text
    }

    private static func stripCodeFence(_ text: String, original: String, isFinal: Bool) -> String {
        guard text.hasPrefix("```"), !original.trimmingLeadingWhitespace().hasPrefix("```") else { return text }
        guard let firstNewline = text.firstIndex(of: "\n") else { return isFinal ? text : "" }
        var body = String(text[text.index(after: firstNewline)...])
        let trimmedEnd = body.trimmingTrailingWhitespace()
        if trimmedEnd.hasSuffix("```") { body = String(trimmedEnd.dropLast(3)) }
        return body
    }

    private static let preambleStart = try! NSRegularExpression(
        pattern: #"^(sure|certainly|of course|okay|ok|absolutely|here(?:'s|’s| is| are)|below is|this is)\b"#,
        options: [.caseInsensitive]
    )
    private static let preambleTopic = try! NSRegularExpression(
        pattern: #"rewrit|revised|version|reworded|rephrased|corrected|simplified|shortened|expanded"#,
        options: [.caseInsensitive]
    )
    /// Words about translating in the five languages: "Translation:", "Übersetzung:", "Voici la traduction :",
    /// "Ecco la traduzione:", "Traducción:", "Note du traducteur", "traduit", "Nota del traduttore", "tradotto".
    private static let translationTopic = try! NSRegularExpression(
        pattern: #"translat|übersetz|tradu[cizt]|tradott"#,
        options: [.caseInsensitive]
    )

    /// Drops a first line like "Sure! Here's a more professional version:".
    /// Only once the line is complete, so streaming output never loses real text.
    private static func stripPreamble(_ text: String, original: String, translation: WritingLanguage?) -> String {
        guard let newline = text.firstIndex(of: "\n") else { return text }
        let firstLine = text[..<newline].trimmingCharacters(in: .whitespaces)
        guard firstLine.hasSuffix(":"), firstLine.count <= 120 else { return text }
        let originalFirstLine = original.trimmingLeadingWhitespace().prefix { $0 != "\n" }.trimmingCharacters(in: .whitespaces)
        guard firstLine != originalFirstLine else { return text }
        let rest = text[text.index(after: newline)...]
        let looksLikePreamble: Bool
        if let translation {
            looksLikePreamble = isTranslationPreamble(firstLine, rest: rest, original: original,
                                                      originalFirstLine: originalFirstLine, into: translation)
        } else {
            // Words about translating (a custom "translate this" instruction) only count when the original has none:
            // a reworded "Übersetzung der Unterlagen:" or "Please check the translation below:" is the original's own
            // line, not a preamble.
            looksLikePreamble = matches(preambleStart, firstLine) || matches(preambleTopic, firstLine)
                || (matches(translationTopic, firstLine) && !matches(translationTopic, original))
        }
        return looksLikePreamble ? String(rest) : text
    }

    /// A translation's first line is never the original's, so only a line about the translation goes: one that talks
    /// about translating, a short one that names the target language ("In German:", "Auf Deutsch:"), or English filler
    /// before a translation into another language ("Sure! Here you go:"). A translated heading such as "Here are the
    /// notes from today:" stays.
    ///
    /// When the original's first line could be the one this line translates (a heading with a colon, or a line that
    /// talks about translating or names the language: "Translation deadline:" → "Übersetzungsfrist:"), the line goes
    /// only once the output has a line more than the original. A preamble adds a line; a translated heading does not.
    private static func isTranslationPreamble(_ line: String, rest: Substring, original: String, originalFirstLine: String,
                                              into language: WritingLanguage) -> Bool {
        let talksAboutTranslation = matches(translationTopic, line) || namesLanguage(language, shortLine: line)
        let isEnglishFiller = language != .english && matches(preambleStart, line)
        guard talksAboutTranslation || isEnglishFiller else { return false }
        let couldBeTranslatedHeading = originalFirstLine.hasSuffix(":") || matches(translationTopic, originalFirstLine)
            || mentionsLanguage(language, originalFirstLine)
        // Filler words can survive translation ("Ok, hier die Liste" → "Ok, ecco la lista:"), so filler alone needs the
        // extra line too.
        guard couldBeTranslatedHeading || !talksAboutTranslation else { return true }
        return textLineCount(withoutTranslationNote(rest, original: original)) >= textLineCount(original)
    }

    /// Lines with any text on them: a model may drop or add blank lines, but keeps the lines of text.
    private static func textLineCount<S: StringProtocol>(_ text: S) -> Int {
        text.split(whereSeparator: \.isNewline).filter { $0.contains { !$0.isWhitespace } }.count
    }

    /// `text` without a closing note about the translation (`isTranslationNote`), or a closing paragraph or last line
    /// that talks about translating when the original does not, which add lines too. Only used to count lines, so it
    /// is looser than `stripTrailingNote`: when in doubt the heading stays.
    private static func withoutTranslationNote(_ text: Substring, original: String) -> Substring {
        let originalTalksAboutTranslating = matches(translationTopic, original)
        let trimmed = text.trimmingTrailingWhitespace()
        for separator in ["\n\n", "\n"] {
            guard let range = trimmed.range(of: separator, options: .backwards) else { continue }
            let tail = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if isTranslationNote(tail) || (!originalTalksAboutTranslating && matches(translationTopic, tail)) {
                return Substring(trimmed[..<range.lowerBound])
            }
        }
        return text
    }

    /// Where a closing note about the translation starts: its own paragraph, or else the last line.
    private static func trailingTranslationNote(in text: String) -> Range<String.Index>? {
        for separator in ["\n\n", "\n"] {
            guard let range = text.range(of: separator, options: .backwards) else { continue }
            let tail = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if isTranslationNote(tail) { return range }
        }
        return nil
    }

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// A line of at most six words, one of which is the language's English or own name ("In German:", "En français :").
    private static func namesLanguage(_ language: WritingLanguage, shortLine line: String) -> Bool {
        line.split { !$0.isLetter }.count <= 6 && mentionsLanguage(language, line)
    }

    /// One of the line's words is the language's English or own name ("Spanish homework:").
    private static func mentionsLanguage(_ language: WritingLanguage, _ line: String) -> Bool {
        line.split { !$0.isLetter }.contains { word in
            [language.name, language.nativeName].contains {
                word.compare($0, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
    }

    private static let translationNoteStarts = [
        "Note:", "(Note:", "Note that", "Anmerkung:", "Hinweis:", "Remarque :", "Remarque:", "Nota:", "Nota :",
        "(Translated", "(Translation", "Translated from", "Translation note", "Translator's note", "Translator’s note",
        "Anmerkung des Übersetzers", "Anmerkung der Übersetzung", "Note du traducteur", "Note de traduction",
        "Nota del traductor", "Nota de traducción", "Nota del traduttore", "Nota di traduzione",
    ]

    /// Drops a closing paragraph like "Note: I kept the names unchanged." unless the original had notes.
    /// After a translation, only a note about the translation goes ("Note: I translated "Q3" literally."), and only
    /// when the original does not talk about translating itself: a translated "Note: The room has changed." stays.
    private static func stripTrailingNote(_ text: String, original: String, translation: WritingLanguage?) -> String {
        if translation != nil {
            guard !matches(translationTopic, original), let note = trailingTranslationNote(in: text) else { return text }
            return String(text[..<note.lowerBound])
        }
        guard let separator = text.range(of: "\n\n", options: .backwards) else { return text }
        let lastParagraph = text[separator.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let isNote = ["Note:", "(Note:", "Note that"].contains { withoutLeadingEmphasis(lastParagraph).hasPrefix($0) }
        guard isNote, !original.localizedCaseInsensitiveContains("note:") else { return text }
        return String(text[..<separator.lowerBound])
    }

    /// A paragraph that starts like a note and talks about translating ("**Note:** "Hi" was translated as …").
    private static func isTranslationNote(_ paragraph: String) -> Bool {
        let start = withoutLeadingEmphasis(paragraph)
        return translationNoteStarts.contains { start.hasPrefix($0) } && matches(translationTopic, paragraph)
    }

    /// Markdown bold or italics around a note's label ("**Note:**", "_Hinweis:_") is not part of how it starts.
    private static func withoutLeadingEmphasis(_ paragraph: String) -> Substring {
        paragraph.drop { $0 == "*" || $0 == "_" }
    }

    private static let quotePairs: [(open: Character, close: Character)] = [
        ("\"", "\""), ("“", "”"), ("„", "“"), ("'", "'"), ("‘", "’"), ("«", "»"), ("»", "«"), ("「", "」"),
    ]

    /// A translation changes the quote style („…“ becomes “…”), so after one the output's quotes are kept whenever the
    /// original starts with any quote.
    private static func originalStartsWithQuote(_ original: String) -> Bool {
        guard let first = original.trimmingLeadingWhitespace().first else { return false }
        return quotePairs.contains { $0.open == first }
    }

    private static func stripSurroundingQuotes(_ text: String, original: String, translation: WritingLanguage?) -> String {
        if translation != nil, originalStartsWithQuote(original) { return text }
        guard text.count >= 2, let first = text.first, let last = text.last else { return text }
        guard let pair = quotePairs.first(where: { $0.open == first && $0.close == last }) else { return text }
        let trimmedOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedOriginal.first != pair.open else { return text }
        let inner = text.dropFirst().dropLast()
        // `"a" and "b"` starts and ends with quotes but is not wrapped in them.
        guard !inner.contains(pair.close), !inner.contains(pair.open) else { return text }
        return inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripOpeningQuote(_ text: String, original: String, translation: WritingLanguage?) -> String {
        if translation != nil, originalStartsWithQuote(original) { return text }
        guard let first = text.first, quotePairs.contains(where: { $0.open == first }) else { return text }
        guard original.trimmingLeadingWhitespace().first != first else { return text }
        return String(text.dropFirst())
    }
}

private extension StringProtocol {
    func trimmingLeadingWhitespace() -> String {
        String(drop { $0.isWhitespace })
    }

    func trimmingLeadingNewlines() -> String {
        String(drop { $0.isNewline })
    }

    func trimmingTrailingWhitespace() -> String {
        var end = endIndex
        while end > startIndex, self[index(before: end)].isWhitespace {
            end = index(before: end)
        }
        return String(self[startIndex..<end])
    }
}
