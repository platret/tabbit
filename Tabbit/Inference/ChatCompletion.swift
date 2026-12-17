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
/// completion. Plain continuation with token healing (`LlamaBackend`) does not have this ambiguity. When the last word
/// is known to be finished (`wordIsComplete`), a reply that runs on from it lengthens a finished word
/// (`"…the meeting"` + `"the meetings to Friday"` → `"s to Friday"`, which `ContinuationFilter` turns into nothing),
/// except after a lone short function word, where it is more likely a new word (`"to"` + `"tomorrow"` →
/// `" tomorrow"`).
struct ReplyJoiner {
    private let typed: String
    private let endsInWord: Bool
    private let wordIsComplete: Bool
    /// Words after which a finished word's run-on reply reads as a new word ("to" + "tomorrow").
    private let functionWords: Set<String>
    /// Endings of the typed text at word boundaries, longest first: what a model may echo before continuing.
    private let echoes: [Substring]

    /// `wordIsComplete`: the typed text ends on a finished word (`CompletionRequest.typedWordIsComplete`).
    init(typed: String, wordIsComplete: Bool = false, language: WritingLanguage? = nil) {
        self.typed = typed
        endsInWord = typed.last.map(PromptBuilder.isWordCharacter) ?? false
        self.wordIsComplete = wordIsComplete
        functionWords = wordIsComplete ? SuggestionPolicy.danglingWords(for: language) : []
        echoes = Self.wordEndings(of: typed, maxCharacters: 120)
    }

    /// The text to insert at the caret for the reply received so far, or nil while that cannot be decided yet.
    func continuation(from reply: String) -> String? {
        let reply = Substring(reply).drop(while: \.isWhitespace)
        if let echo = echoes.first(where: { reply.hasPrefix($0) && !startsNewWord(reply, after: $0) }) {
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

    /// After a finished word that is a lone short function word, a reply that runs on from it with more letters is a
    /// new word ("to" + "tomorrow"), not that word repeated and lengthened.
    private func startsNewWord(_ reply: Substring, after echo: Substring) -> Bool {
        guard wordIsComplete, reply.dropFirst(echo.count).first.map(PromptBuilder.isWordCharacter) == true else { return false }
        return !echo.contains(where: \.isWhitespace) && functionWords.contains(echo.lowercased())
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
    private let echo: InstructionEcho
    private var filter: ContinuationFilter
    private var fedCount = 0
    /// The fitted reply so far, including what is held back as a possible echo of the instructions.
    private var visible = ""

    init(request: CompletionRequest, typedText: String) {
        joiner = ReplyJoiner(typed: typedText, wordIsComplete: request.typedWordIsComplete, language: request.language)
        echo = InstructionEcho(typed: typedText)
        // No token scores here: only the structural and content rules apply.
        filter = ContinuationFilter(request: request)
    }

    /// The most words the suggestion can have (for the instructions and the token budget).
    var wordLimit: Int { filter.wordLimit }
    /// Nothing can be shown for this request (a sentence start, without scores): the model need not be asked.
    var showsNothing: Bool { filter.isFinished }

    mutating func process(cumulative reply: String) -> ContinuationFilter.Output {
        if filter.isFinished { return ContinuationFilter.Output(text: "", isFinished: true) }
        guard let visible = joiner.continuation(from: reply) else { return ContinuationFilter.Output(text: "", isFinished: false) }
        self.visible = visible
        // Text that is, or may become, the instructions read back ("at most 3 words") is held, and never shown.
        let cut = echo.cut(in: visible)
        let output = feed(upTo: cut?.offset ?? visible.count)
        guard cut?.isComplete == true, !output.isFinished else { return output }
        let rest = filter.finish(endOfText: false)
        return ContinuationFilter.Output(text: output.text + rest.text, isFinished: true)
    }

    mutating func finish() -> ContinuationFilter.Output {
        if filter.isFinished { return ContinuationFilter.Output(text: "", isFinished: true) }
        // The reply ended: a held tail that only began like the instructions was no echo after all.
        let cut = echo.cut(in: visible)
        let output = feed(upTo: cut?.isComplete == true ? cut!.offset : visible.count)
        if output.isFinished { return output }
        let rest = filter.finish(endOfText: cut?.isComplete != true)
        return ContinuationFilter.Output(text: output.text + rest.text, isFinished: true)
    }

    private mutating func feed(upTo count: Int) -> ContinuationFilter.Output {
        guard count > fedCount else { return ContinuationFilter.Output(text: "", isFinished: filter.isFinished) }
        let delta = String(visible.dropFirst(fedCount).prefix(count - fedCount))
        fedCount = count
        return filter.feed(delta)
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

/// Finds a chat model reading Tabbit's instructions back ("at most 3 words", "same language and tone") in its reply.
struct InstructionEcho {
    /// Word runs from `ChatCompletionAdapter.instructions` a reply has no business saying, lower-cased.
    static let phrases: [[String]] = [
        "at most", "same language and tone", "reply with the new words", "the new words only", "do not repeat the text",
        "do not add quotes", "quotes or comments", "you are the autocomplete", "in a text editor",
        "most likely to type", "the writer's name is", "use it only where the writer",
    ].map { $0.split(separator: " ").map(String.init) }

    private let phrases: [[String]]

    /// Phrases the writer typed themselves are theirs to repeat.
    init(typed: String) {
        let typedWords = SuggestionGuard.words(typed)
        phrases = Self.phrases.filter { phrase in
            !typedWords.indices.contains { start in
                start + phrase.count <= typedWords.count && Array(typedWords[start..<(start + phrase.count)]) == phrase
            }
        }
    }

    /// Where the reply has to be cut: before a whole phrase (`isComplete`), or before a tail that could still become
    /// one (held until the reply goes on). Offsets count characters of `text`.
    func cut(in text: String) -> (offset: Int, isComplete: Bool)? {
        let characters = Array(text)
        var words: [(start: Int, norm: String)] = []
        var start: Int?
        for index in 0...characters.count {
            if index == characters.count || characters[index].isWhitespace {
                if let begin = start { words.append((begin, SuggestionGuard.normalized(String(characters[begin..<index])))) }
                start = nil
            } else if start == nil {
                start = index
            }
        }
        let endsInSpace = characters.last?.isWhitespace ?? true
        var partial: Int?
        for (position, word) in words.enumerated() {
            for phrase in phrases {
                var matched = 0
                while matched < phrase.count, position + matched < words.count {
                    let candidate = words[position + matched].norm
                    let isLast = position + matched == words.count - 1
                    if candidate == phrase[matched] {
                        matched += 1
                    } else if isLast, !endsInSpace, !candidate.isEmpty, phrase[matched].hasPrefix(candidate) {
                        // The last word is still coming in and may become the phrase's word.
                        partial = partial ?? word.start
                        break
                    } else {
                        break
                    }
                }
                if matched == phrase.count { return (word.start, true) }
                if matched > 0, position + matched == words.count { partial = partial ?? word.start }
            }
        }
        return partial.map { ($0, false) }
    }
}
