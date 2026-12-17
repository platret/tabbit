/// The least a model suggestion has to offer before it is shown. A ghost that only finishes the word being typed
/// ("Tuesday" + "s", "late" + "r") saves a key or two at most: rarely worth reaching for the accept key, and one more
/// thing that comes and goes at the caret while the user types. It is shown once it adds `minimumLetters` letters or
/// digits ("invo" + "ice"), or comes with the next word ("late" + "r today").
///
/// For what the model says only, on every backend (`CompletionEngine.streamCompletion`), and only where a ghost first
/// appears: one that is already on screen stays as the user types through it or accepts part of it, however little of
/// it is left. Learned phrases, About me details, typo fixes and text shortcuts are known for sure and have rules of
/// their own.
enum ValueFloor {
    static let minimumLetters = 3

    /// `suggestion`: the text as it would be shown right after `prefix`, the text before the caret.
    static func isWorthShowing(_ suggestion: String, after prefix: String) -> Bool {
        // Only text that goes on from the letters right before the caret finishes a word (not after a space, nor after
        // an opening quote).
        let typed = prefix.reversed().prefix(while: PromptBuilder.isWordCharacter)
        guard typed.contains(where: isLetterOrDigit), let first = suggestion.first, !first.isWhitespace else { return true }
        // The ending is what one press of the accept-word key takes; anything after it is the next word.
        let ending = WordChunker.nextChunk(of: suggestion)
        if suggestion[ending.endIndex...].contains(where: isLetterOrDigit) { return true }
        return ending.filter(isLetterOrDigit).count >= minimumLetters
    }

    private static func isLetterOrDigit(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
