/// How much of a completion the user has already typed or accepted.
struct SuggestionProgress {
    /// The full suggestion as shown when it appeared, grown while the model streams. Characters the user typed through
    /// replace the ones shown (`consumeTyped`).
    private(set) var text: String
    private var consumedCount = 0

    init(text: String) {
        self.text = text
    }

    var consumed: Substring { text.prefix(consumedCount) }
    var remaining: Substring { text.dropFirst(consumedCount) }

    /// True when typing `typed` goes on through `remaining`. Curly and straight quotes and apostrophes count as the same
    /// (`TextRules.normalized`), and so does a small letter typed for a capital ("i" for "I"), unless the rest of that
    /// word in the suggestion has a capital too: "u" over "USA" would leave "uSA". A capital typed for a small letter
    /// is most likely another word ("I" over "it", "T" over "the" for a name), so the suggestion does not go on.
    static func continues<S: StringProtocol>(_ remaining: S, with typed: String) -> Bool {
        guard !typed.isEmpty else { return false }
        var index = remaining.startIndex
        var caseDiffers = false
        for character in typed {
            guard index < remaining.endIndex else { return false }
            let shown = TextRules.normalized(String(remaining[index]))
            let typedCharacter = TextRules.normalized(String(character))
            if shown != typedCharacter {
                guard character.isLowercase, shown.lowercased() == typedCharacter else { return false }
                caseDiffers = true
            }
            index = remaining.index(after: index)
        }
        guard caseDiffers else { return true }
        return !remaining[index...].prefix(while: { $0.isLetter || $0.isNumber }).contains(where: \.isUppercase)
    }

    /// Consumes `typed` when the suggestion continues with that text (`continues(_:with:)`). The suggestion then holds
    /// the characters as typed, so what it says was consumed is what the field shows.
    mutating func consumeTyped(_ typed: String) -> Bool {
        guard Self.continues(remaining, with: typed) else { return false }
        if !remaining.hasPrefix(typed) {
            text = String(consumed) + typed + remaining.dropFirst(typed.count)
        }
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

    /// Un-consumes `chunk` after the user undid accepting it, so `remaining` is again what they turned down.
    /// Returns false (and changes nothing) unless the consumed text ends with exactly that chunk.
    mutating func giveBack(_ chunk: String) -> Bool {
        guard !chunk.isEmpty, chunk.count <= consumedCount, consumed.hasSuffix(chunk) else { return false }
        consumedCount -= chunk.count
        return true
    }

    /// Replaces the text with a newer version from the stream.
    /// Returns false (and changes nothing) when it no longer starts with what was already consumed. Quotes and letter
    /// case the user typed differently (`consumeTyped`) stay as typed.
    mutating func extend(to newText: String) -> Bool {
        if newText.hasPrefix(consumed) {
            text = newText
            return true
        }
        let start = newText.prefix(consumedCount)
        guard start.count == consumedCount, zip(start, consumed).allSatisfy({ TextRules.folded($0) == TextRules.folded($1) })
        else { return false }
        text = String(consumed) + newText.dropFirst(consumedCount)
        return true
    }
}
