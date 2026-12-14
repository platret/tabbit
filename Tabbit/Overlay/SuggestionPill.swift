import AppKit

/// Text rules for the floating pill: it repeats the part of the word already typed (in ink), then the
/// suggestion (in grey), so it reads as one phrase even though it floats away from the caret.
enum SuggestionPill {
    /// The most typed letters repeated in the pill; a longer word keeps its end, nearest the caret.
    static let maxTypedPrefixLength = 24

    /// The letters of the word being typed: everything after the last space or punctuation before the caret,
    /// capped to `maxTypedPrefixLength`. Empty right after a space, a newline or punctuation.
    static func typedPrefix(before textBeforeCaret: String) -> String {
        var letters: [Character] = []
        for character in textBeforeCaret.reversed() {
            guard TypedWordTracker.isWordCharacter(character) else { break }
            letters.append(character)
            if letters.count == maxTypedPrefixLength { break }
        }
        return String(letters.reversed())
    }

    /// The completion as the pill shows it after `typedPrefix`: with no typed letters in front, its leading
    /// spaces are dropped, since nothing precedes it inside the pill.
    static func completionText(_ text: String, typedPrefix: String) -> String {
        guard typedPrefix.isEmpty else { return text }
        return String(text.drop { $0.isWhitespace })
    }

    /// `text` cut at a word boundary with "…" so that `prefix + text` fits in `maxWidth`, so a long pill ends on
    /// whole words ("…go through them…") instead of mid-word. Unchanged when it fits, or when not even its
    /// first word fits (the view's tail truncation then takes over).
    static func fitted(_ text: String, after prefix: String = "", font: NSFont, maxWidth: CGFloat) -> String {
        guard TextMeasurer.width(of: prefix + text, font: font) > maxWidth else { return text }
        var end = text.endIndex
        while let space = text[..<end].lastIndex(where: \.isWhitespace) {
            end = space
            var head = String(text[..<space])
            while head.last?.isWhitespace == true {
                head.removeLast()
            }
            guard head.contains(where: { !$0.isWhitespace }) else { break }
            let candidate = head + "…"
            if TextMeasurer.width(of: prefix + candidate, font: font) <= maxWidth { return candidate }
        }
        return text
    }

    /// The text before the caret that the pill's text starts under: for a completion the typed prefix, for a
    /// typo fix the misspelled word and whatever follows it (usually one space).
    static func alignedText(before textBeforeCaret: String, typoOriginal: String?) -> String {
        guard let typoOriginal else { return typedPrefix(before: textBeforeCaret) }
        guard !typoOriginal.isEmpty,
              let range = textBeforeCaret.range(of: typoOriginal, options: .backwards)
        else { return "" }
        return String(textBeforeCaret[range.lowerBound...])
    }
}
