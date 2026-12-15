/// Fits a suggestion onto the caret: the caret-side work that the backend cannot know about.
///
/// What the model says is cut by the backend's `ContinuationFilter` (line breaks, word and length limits, confidence,
/// content). This only avoids a double space after a typed space, drops a suggestion the text after the caret already
/// starts with, and caps learned phrases (which do not come through a filter) at the word limit.
enum CompletionCleaner {
    struct Cleaned: Equatable {
        var text: String
        /// True when the text reached the word limit, so nothing more will be shown.
        var isFinal: Bool
    }

    /// `maxWords`: cap for text that did not come through a `ContinuationFilter` (learned phrases); nil for model output.
    static func clean(_ raw: String, prefix: String, suffix: String, maxWords: Int? = nil) -> Cleaned? {
        var text = collapsingSpaces(raw.replacingOccurrences(of: "\r", with: ""))
        if prefix.last.map(\.isWhitespace) ?? true {
            text = String(text.drop(while: \.isWhitespace))
        }

        var isFinal = false
        if let maxWords {
            var kept = ""
            var rest = Substring(text)
            var words = 0
            while true {
                let chunk = WordChunker.nextChunk(of: rest)
                guard chunk.contains(where: { !$0.isWhitespace }) else { break }
                if words == max(1, maxWords) {
                    isFinal = true
                    break
                }
                kept += chunk
                words += 1
                rest = rest[chunk.endIndex...]
            }
            text = kept
        } else {
            while text.last == " " { text.removeLast() }
        }

        let visible = text.drop(while: \.isWhitespace)
        guard !visible.isEmpty else { return nil }
        let upcoming = suffix.drop(while: \.isWhitespace)
        if !upcoming.isEmpty, upcoming.hasPrefix(visible) { return nil }
        return Cleaned(text: text, isFinal: isFinal)
    }

    private static func collapsingSpaces(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var previousWasSpace = false
        for character in text {
            let isSpace = character == " " || character == "\t" || character == "\u{00A0}"
            if isSpace {
                if !previousWasSpace { result.append(" ") }
            } else {
                result.append(character)
            }
            previousWasSpace = isSpace
        }
        return result
    }
}
