/// Follows keystrokes to notice when the user finishes typing a word themselves.
/// Feeds "% written with Tabbit" and vocabulary learning. Holds at most the word being typed, in memory.
struct TypedWordTracker {
    static let maximumWordLength = 64

    private var current = ""

    /// Returns the words that the typed text completed (usually none or one).
    mutating func type(_ text: String) -> [String] {
        var finished: [String] = []
        for character in text {
            if Self.isWordCharacter(character) {
                current.append(character)
            } else if let word = finishWord() {
                finished.append(word)
            }
        }
        return finished
    }

    mutating func deleteBackward() {
        if !current.isEmpty { current.removeLast() }
    }

    /// The caret moved or text arrived from elsewhere: the word in progress is no longer the user's own.
    mutating func reset() {
        current = ""
    }

    private mutating func finishWord() -> String? {
        defer { current = "" }
        let word = current.trimmingCharacters(in: ["'", "\u{2019}", "-"])
        guard !word.isEmpty, word.count <= Self.maximumWordLength else { return nil }
        return word
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "'" || character == "\u{2019}" || character == "-"
    }
}
