/// The least a model suggestion has to offer before it is shown. A ghost that only finishes the word being typed
/// ("Tuesday" + "s", "late" + "r") saves a key or two at most: rarely worth reaching for the accept key, and one more
/// thing that comes and goes at the caret while the user types. It is shown once it adds `minimumLetters` letters or
/// digits ("invo" + "ice"), or comes with the next word ("late" + "r today").
///
/// For what the model says only, on every backend (`CompletionEngine.streamCompletion`), and only where a ghost first
/// appears: one that is already on screen stays as the user types through it or accepts part of it, however little of
/// it is left. An ending that was held back is not there to type through: the next key asks the model again, as it
/// does wherever no ghost is shown. Learned phrases, About me details, typo fixes and text shortcuts are known for sure
/// and have rules of their own.
enum ValueFloor {
    static let minimumLetters = 3

    /// `suggestion`: the text as it would be shown right after `prefix`, the text before the caret.
    static func isWorthShowing(_ suggestion: String, after prefix: String) -> Bool {
        guard let first = suggestion.first, !first.isWhitespace, !WordChunker.isUnspacedScript(first),
              isInsideAWord(prefix) else { return true }
        // The ending is what one press of the accept-word key takes; anything after it is the next word.
        let ending = WordChunker.nextChunk(of: suggestion)
        if suggestion[ending.endIndex...].contains(where: isLetterOrDigit) { return true }
        return ending.filter(isLetterOrDigit).count >= minimumLetters
    }

    /// Whether text that goes on from the caret finishes a word: the caret is right after letters or digits (not after
    /// a space, nor after an opening quote).
    private static func isInsideAWord(_ prefix: String) -> Bool {
        var typed = Substring(prefix)
        // A hyphen or colon inside a word does not end it ("re-" + "do", "10:" + "30").
        if let last = typed.last, last == "-" || last == ":", let before = typed.dropLast().last, isLetterOrDigit(before) {
            typed = typed.dropLast()
        }
        let word = String(typed.reversed().prefix(while: PromptBuilder.isWordCharacter).reversed())
        guard let last = word.last, word.contains(where: isLetterOrDigit) else { return false }
        // Written without spaces, the next characters may as well be the next word ("你好" + "吗").
        if WordChunker.isUnspacedScript(last) { return false }
        // After an elided French or Italian word comes the next word ("j’" + "ai", "qu’" + "il", "c’" + "è").
        if last == "'" || last == "’", elidedWords.contains(word.dropLast().lowercased()) { return false }
        return true
    }

    /// Words that lose their last vowel before the next word and are written joined to it with an apostrophe.
    private static let elidedWords: Set<String> = [
        "c", "d", "j", "l", "m", "n", "s", "t", "qu", "jusqu", "lorsqu", "puisqu", "quoiqu",
    ]

    private static func isLetterOrDigit(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
