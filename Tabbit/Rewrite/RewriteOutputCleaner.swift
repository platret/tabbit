import Foundation

/// Turns raw model output into the text that replaces the selection.
/// Small models like to wrap their answer ("Here is the rewritten text:", quotes, code fences, notes);
/// everything here removes such wrapping without touching wording the original text itself had.
enum RewriteOutputCleaner {
    /// - Parameter isFinal: false while tokens are still streaming in. Partial output only gets the edits
    ///   that are safe before the end is known (a closing quote or a trailing note may still change).
    static func clean(_ raw: String, original: String, isFinal: Bool) -> String {
        var text = stripThinking(raw, original: original, isFinal: isFinal).trimmingLeadingWhitespace()
        text = stripTextTags(text, isFinal: isFinal)
        text = stripCodeFence(text, original: original, isFinal: isFinal)
        text = stripPreamble(text, original: original).trimmingLeadingWhitespace()
        if isFinal {
            text = stripTrailingNote(text, original: original)
            text = stripSurroundingQuotes(text.trimmingCharacters(in: .whitespacesAndNewlines), original: original)
        } else {
            text = stripOpeningQuote(text, original: original)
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

    /// Drops a first line like "Sure! Here's a more professional version:".
    /// Only once the line is complete, so streaming output never loses real text.
    private static func stripPreamble(_ text: String, original: String) -> String {
        guard let newline = text.firstIndex(of: "\n") else { return text }
        let firstLine = text[..<newline].trimmingCharacters(in: .whitespaces)
        guard firstLine.hasSuffix(":"), firstLine.count <= 120 else { return text }
        let originalFirstLine = original.trimmingLeadingWhitespace().prefix { $0 != "\n" }
        guard firstLine != originalFirstLine.trimmingCharacters(in: .whitespaces) else { return text }
        let range = NSRange(firstLine.startIndex..., in: firstLine)
        let looksLikePreamble = preambleStart.firstMatch(in: firstLine, range: range) != nil
            || preambleTopic.firstMatch(in: firstLine, range: range) != nil
        return looksLikePreamble ? String(text[text.index(after: newline)...]) : text
    }

    /// Drops a closing paragraph like "Note: I kept the names unchanged." unless the original had notes.
    private static func stripTrailingNote(_ text: String, original: String) -> String {
        guard let separator = text.range(of: "\n\n", options: .backwards) else { return text }
        let lastParagraph = text[separator.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let isNote = ["Note:", "(Note:", "Note that"].contains { lastParagraph.hasPrefix($0) }
        guard isNote, !original.localizedCaseInsensitiveContains("note:") else { return text }
        return String(text[..<separator.lowerBound])
    }

    private static let quotePairs: [(open: Character, close: Character)] = [
        ("\"", "\""), ("“", "”"), ("„", "“"), ("'", "'"), ("‘", "’"), ("«", "»"), ("»", "«"), ("「", "」"),
    ]

    private static func stripSurroundingQuotes(_ text: String, original: String) -> String {
        guard text.count >= 2, let first = text.first, let last = text.last else { return text }
        guard let pair = quotePairs.first(where: { $0.open == first && $0.close == last }) else { return text }
        let trimmedOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedOriginal.first != pair.open else { return text }
        let inner = text.dropFirst().dropLast()
        // `"a" and "b"` starts and ends with quotes but is not wrapped in them.
        guard !inner.contains(pair.close), !inner.contains(pair.open) else { return text }
        return inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripOpeningQuote(_ text: String, original: String) -> String {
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
