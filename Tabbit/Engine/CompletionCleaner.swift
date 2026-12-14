/// Turns raw (possibly partial) model output into the text shown at the caret.
enum CompletionCleaner {
    struct Cleaned: Equatable {
        var text: String
        /// True when the model has produced everything that will be shown (word limit or line end reached),
        /// so the stream can stop.
        var isFinal: Bool
    }

    static func clean(_ raw: String, prefix: String, suffix: String, maxWords: Int) -> Cleaned? {
        var text = raw.replacingOccurrences(of: "\r", with: "")
        var isFinal = false
        if let newline = text.firstIndex(of: "\n") {
            text = String(text[..<newline])
            isFinal = true
        }
        text = collapsingSpaces(text)
        if prefix.last.map(\.isWhitespace) ?? true {
            text = String(text.drop(while: \.isWhitespace))
        }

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

        let visible = kept.drop(while: \.isWhitespace)
        guard !visible.isEmpty else { return nil }
        let upcoming = suffix.drop(while: \.isWhitespace)
        if !upcoming.isEmpty, upcoming.hasPrefix(visible) { return nil }
        return Cleaned(text: kept, isFinal: isFinal)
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
