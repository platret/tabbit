/// How much of a completion the user has already typed or accepted.
struct SuggestionProgress {
    /// The full suggestion as shown when it appeared, grown while the model streams.
    private(set) var text: String
    private var consumedCount = 0

    init(text: String) {
        self.text = text
    }

    var consumed: Substring { text.prefix(consumedCount) }
    var remaining: Substring { text.dropFirst(consumedCount) }

    /// Consumes `typed` when the suggestion continues with exactly that text.
    mutating func consumeTyped(_ typed: String) -> Bool {
        guard !typed.isEmpty, remaining.hasPrefix(typed) else { return false }
        consumedCount += typed.count
        return true
    }

    mutating func takeNextChunk() -> String {
        let chunk = WordChunker.nextChunk(of: remaining)
        consumedCount += chunk.count
        return String(chunk)
    }

    mutating func takeRest() -> String {
        let rest = String(remaining)
        consumedCount = text.count
        return rest
    }

    /// Up to and including the next sentence end (`WordChunker.throughSentenceEnd`), or the rest when there is none.
    mutating func takeThroughSentenceEnd() -> String {
        let chunk = WordChunker.throughSentenceEnd(of: remaining)
        consumedCount += chunk.count
        return String(chunk)
    }

    /// Un-consumes `chunk` after the user undid accepting it, so it shows as ghost text again.
    /// Returns false (and changes nothing) unless the consumed text ends with exactly that chunk.
    mutating func giveBack(_ chunk: String) -> Bool {
        guard !chunk.isEmpty, chunk.count <= consumedCount, consumed.hasSuffix(chunk) else { return false }
        consumedCount -= chunk.count
        return true
    }

    /// Replaces the text with a newer version from the stream.
    /// Returns false (and changes nothing) when it no longer starts with what was already consumed.
    mutating func extend(to newText: String) -> Bool {
        guard newText.hasPrefix(consumed) else { return false }
        text = newText
        return true
    }
}
