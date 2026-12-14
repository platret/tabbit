import Foundation

/// Fits a chat model's reply onto the text before the caret.
///
/// A chat model sees the typed text but answers in its own words, so its reply is interpreted:
/// - a reply that starts by repeating the end of the text has the repeat removed
///   (`"…move the meeting to"` + `"move the meeting to Friday"` → `" Friday"`);
/// - if the repeat runs on into more letters, it completed the last word and only the missing letters stay
///   (`"…next wee"` + `"week, then"` → `"k, then"`);
/// - anything else is new words and gets a space if the text does not end with one.
///
/// The model cannot tell whether a last word like "to" is finished, so `"to"` + `"tomorrow"` reads as a
/// completion. Plain continuation with token healing (`LlamaBackend`) does not have this ambiguity.
struct ReplyJoiner {
    private let typed: String
    private let endsInWord: Bool
    /// Endings of the typed text at word boundaries, longest first: what a model may echo before continuing.
    private let echoes: [Substring]

    init(typed: String) {
        self.typed = typed
        endsInWord = typed.last.map(PromptBuilder.isWordCharacter) ?? false
        echoes = Self.wordEndings(of: typed, maxCharacters: 120)
    }

    /// The text to insert at the caret for the reply received so far, or nil while that cannot be decided yet.
    func continuation(from reply: String) -> String? {
        let reply = Substring(reply).drop(while: \.isWhitespace)
        if let echo = echoes.first(where: { reply.hasPrefix($0) }) {
            let rest = reply.dropFirst(echo.count)
            if endsInWord, let next = rest.first, PromptBuilder.isWordCharacter(next) {
                return String(rest)
            }
            return Self.joining(rest.drop(while: \.isWhitespace), after: typed)
        }
        if reply.isEmpty || echoes.contains(where: { $0.count > reply.count && $0.hasPrefix(reply) }) {
            return nil
        }
        return Self.joining(reply, after: typed)
    }

    /// New words need a space unless the text ends with one or the reply starts with punctuation.
    private static func joining(_ reply: Substring, after typed: String) -> String {
        let endsWithSpace = typed.last?.isWhitespace ?? true
        let startsWithWord = reply.first.map { $0.isLetter || $0.isNumber } ?? false
        return endsWithSpace || !startsWithWord ? String(reply) : " " + reply
    }

    private static func wordEndings(of text: String, maxCharacters: Int) -> [Substring] {
        let tail = text.suffix(maxCharacters)
        var endings: [Substring] = []
        var index = tail.startIndex
        while index < tail.endIndex {
            let isWordStart = !tail[index].isWhitespace && (index == tail.startIndex || tail[tail.index(before: index)].isWhitespace)
            if isWordStart, index != tail.startIndex || tail.startIndex == text.startIndex {
                endings.append(tail[index...])
            }
            index = tail.index(after: index)
        }
        return endings
    }
}

/// Turns the cumulative replies of a chat model into suggestion pieces: fitted onto the typed text by
/// `ReplyJoiner`, then cut by the usual `ContinuationFilter` rules.
struct ChatCompletionAdapter {
    private let joiner: ReplyJoiner
    private var filter: ContinuationFilter
    private var fedCount = 0

    init(request: CompletionRequest, typedText: String) {
        joiner = ReplyJoiner(typed: typedText)
        filter = ContinuationFilter(maxWords: request.maxWords, suffix: request.suffix)
    }

    mutating func process(cumulative reply: String) -> ContinuationFilter.Output {
        guard let visible = joiner.continuation(from: reply), visible.count > fedCount else {
            return ContinuationFilter.Output(text: "", isFinished: false)
        }
        let delta = String(visible.dropFirst(fedCount))
        fedCount = visible.count
        return filter.feed(delta)
    }

    mutating func finish() -> ContinuationFilter.Output {
        filter.finish()
    }

    /// The system instructions that go with a `PromptBuilder` completion prompt. `writerName` is the user's
    /// name (sanitized here); empty leaves it out.
    static func instructions(maxWords: Int, writerName: String) -> String {
        var text = """
        You are the autocomplete in a text editor. Continue the text that follows "Text:" with the next words \
        the writer is most likely to type: at most \(maxWords) words, same language and tone. Reply with the new \
        words only. Do not repeat the text, do not add quotes or comments.
        """
        if let nameLine = PromptBuilder.writerNameLine(PromptBuilder.writerName(writerName)) {
            text += "\n" + nameLine
        }
        return text
    }
}
