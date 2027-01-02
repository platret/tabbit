import Foundation

/// Decides how much of a streamed model continuation becomes the suggestion. It is the one place that cuts model text.
///
/// Feed it text as it arrives (with the token's score, when the backend has one). It releases whole words only, once
/// the next word has started or the model has stopped, so a half-generated word ("Th") is never shown. Each finished
/// word is checked in turn and the suggestion ends before the first one that fails:
/// - structure: a line break, the word limit, 48 characters (more for a longer suggestion length), the start of the
///   text after the caret; a sentence end (". ", "! ", "? ") ends it after that word;
/// - confidence (`SuggestionPolicy`, scored backends only): the first word has to be likely enough for where the
///   caret is, later words have to stay likely (for a longer suggestion length: on average, and it ends on the last
///   word where they do); a sure word whose own punctuation is unsure is shown without it;
/// - content (`SuggestionGuard`): placeholders, made-up numbers and names, emoji, loops, copied context.
/// A suggestion that was cut (not finished by the model) does not end on "the", "for", "und", … (the end of the word
/// being typed is never such a word), and a suggestion with no letter or digit in it is no suggestion. A word whose
/// punctuation is still coming in ("eration" + ".") may be released before the next token. These rules only cut; they never change what the model generates.
struct ContinuationFilter {
    struct Output: Equatable {
        var text: String
        var isFinished: Bool
    }

    enum StopReason: String, Codable {
        /// The model ended (end of generation).
        case endOfText
        /// The token budget ran out.
        case budget
        case sentenceEnd, newline, suffix, wordCap, characterCap, confidence, content
        /// Nothing may be shown at all here (`SuggestionPolicy.showsNothing`).
        case notShown

        /// The model did not finish here, so a trailing function word would dangle.
        var isCut: Bool {
            switch self {
            case .budget, .wordCap, .characterCap, .confidence, .content: return true
            case .endOfText, .sentenceEnd, .newline, .suffix, .notShown: return false
            }
        }
    }

    private struct Token {
        var start: Int
        var end: Int
        var score: TokenScore
    }

    private struct Word {
        /// First and one-past-last non-space character.
        var start: Int
        var end: Int
    }

    private let policy: SuggestionPolicy?
    private let suggestionGuard: SuggestionGuard?
    private let wordCap: Int
    private let maxCharacters: Int
    private let trimsDanglingWords: Bool
    private let danglingWords: Set<String>
    /// After one of these, the next word may be less sure (`SuggestionPolicy.relaxingWords`).
    private let relaxingWords: Set<String>
    /// The first words of the text after the caret. Generating them means the suggestion is complete.
    private let suffixAnchor: [Character]

    private var received: [Character] = []
    private var tokens: [Token] = []
    /// Words that passed every check, in order.
    private var kept: [Word] = []
    /// How many of `kept` may be shown: up to the last word the whole phrase is sure enough at (`isSurePhrase`).
    private var sureCount = 0
    /// The letters of the word still coming in, when only its punctuation is left to come ("eration" + "."): they
    /// may be shown before the next token arrives.
    private var provisional: Word?
    private var emittedCount = 0
    private(set) var isFinished = false
    private(set) var stopReason: StopReason?
    /// The guard that stopped the suggestion, if one did.
    private(set) var stoppedBy: SuggestionGuard.Rule?

    /// Structural rules only: no confidence, content or length rules beyond `maxWords`.
    init(maxWords: Int, suffix: String = "") {
        policy = nil
        suggestionGuard = nil
        wordCap = max(1, maxWords)
        maxCharacters = .max
        trimsDanglingWords = false
        danglingWords = []
        relaxingWords = []
        suffixAnchor = Self.anchor(of: suffix)
    }

    /// Every rule. `scored`: the backend feeds a `TokenScore` with each piece (llama.cpp); without scores the
    /// confidence rules are skipped and the suggestion is kept shorter.
    init(request: CompletionRequest, healing: String = "", thresholds: SuggestionPolicy.Thresholds = .default, scored: Bool = false) {
        let position = CaretPosition.classify(prefix: request.prefix, suffix: request.suffix)
        let policy = SuggestionPolicy(thresholds: thresholds, position: position, scored: scored, userCap: request.maxWords)
        self.policy = policy
        suggestionGuard = thresholds.guards.isEmpty ? nil : SuggestionGuard(request: request, rules: thresholds.guards, copiedWords: policy.thresholds.maxCopiedWords)
        wordCap = policy.wordCap
        maxCharacters = policy.thresholds.maxCharacters
        trimsDanglingWords = thresholds.trimDanglingWords
        danglingWords = SuggestionPolicy.danglingWords(for: request.language)
        relaxingWords = SuggestionPolicy.relaxingWords(for: request.language)
        suffixAnchor = Self.anchor(of: request.suffix)
        if policy.showsNothing {
            isFinished = true
            stopReason = .notShown
        }
    }

    /// The most words this filter lets through (for sizing the token budget).
    var wordLimit: Int { wordCap }

    /// Everything shown so far.
    var emittedText: String { String(received[..<emittedCount]) }

    mutating func feed(_ text: String, score: TokenScore? = nil) -> Output {
        guard !isFinished else { return Output(text: "", isFinished: true) }
        let start = received.count
        received.append(contentsOf: text)
        if let score { tokens.append(Token(start: start, end: received.count, score: score)) }
        return advance(atEnd: nil)
    }

    /// The model stopped on its own (`endOfText`) or ran out of tokens: decide the last word and release what is left.
    mutating func finish(endOfText: Bool = true) -> Output {
        guard !isFinished else { return Output(text: "", isFinished: true) }
        return advance(atEnd: endOfText ? .endOfText : .budget)
    }

    // MARK: - Deciding

    private mutating func advance(atEnd: StopReason?) -> Output {
        let stop = decideWords(atEnd: atEnd != nil) ?? atEnd
        let end: Int
        if let stop {
            isFinished = true
            stopReason = stop
            end = finalEnd(trimming: stop.isCut)
        } else {
            end = releasableEnd()
        }
        let newEnd = max(end, emittedCount)
        let text = String(received[emittedCount..<newEnd])
        emittedCount = newEnd
        return Output(text: text, isFinished: isFinished)
    }

    /// Checks every word that is complete and not decided yet. Returns why the suggestion stops, if it does.
    private mutating func decideWords(atEnd: Bool) -> StopReason? {
        let newline = received.firstIndex(where: \.isNewline)
        let limit = newline ?? received.count
        let words = Self.words(in: received[..<limit])
        let wordOfCharacter = Self.wordIndexByCharacter(words, count: received.count)

        provisional = nil
        var index = kept.count
        while index < words.count {
            var word = words[index]
            switch suffixMatch(at: word.start) {
            case .full: return .suffix
            case .partial where !atEnd && newline == nil: return nil
            default: break
            }
            let complete = word.end < received.count || atEnd
            guard complete else {
                provisional = finishedLetters(of: word, index: index, words: words, wordOfCharacter: wordOfCharacter)
                return nil
            }
            if word.end > maxCharacters { return .characterCap }
            // Inside the text's only word, the suggestion may finish it but not start the next one.
            if index == 0, let policy, policy.position.openingWord, !continuesTypedWord { return .notShown }

            // A sure word followed by unsure punctuation ("eration" 1.00, "." 0.48) is shown without it, and the
            // suggestion ends there.
            var endsBeforePunctuation = false
            var isSure = true
            if let policy, policy.scored {
                let evidence = self.evidence(for: index, words: words, wordOfCharacter: wordOfCharacter)
                if !policy.allows(evidence) {
                    guard let punctuation = trailingPunctuationStart(of: word),
                          policy.allows(self.evidence(for: index, words: words, wordOfCharacter: wordOfCharacter,
                                                      endingAt: punctuation)) else { return .confidence }
                    word.end = punctuation
                    endsBeforePunctuation = true
                }
                isSure = policy.isSurePhrase(evidence)
            }
            if let suggestionGuard {
                var texts = words[...index].map { String(received[$0.start..<$0.end]) }
                texts[index] = String(received[word.start..<word.end])
                if let stop = suggestionGuard.check(texts, index: index, continuesTypedWord: continuesTypedWord,
                                                    startsSentence: policy?.position.kind == .sentenceStart) {
                    stoppedBy = stop.rule
                    // Words already shown stay; the rest of the suggestion goes.
                    let shownWords = kept.prefix { $0.end <= emittedCount }.count
                    kept.removeLast(kept.count - max(stop.beforeWord, shownWords))
                    return .content
                }
            }

            kept.append(word)
            if isSure { sureCount = kept.count }
            if endsBeforePunctuation { return .confidence }
            if CaretPosition.sentenceEnders.contains(received[word.end - 1]) { return .sentenceEnd }
            if kept.count >= wordCap { return .wordCap }
            if let policy, kept.count - sureCount >= policy.thresholds.maxHeldWords { return .confidence }
            index += 1
        }
        return newline != nil ? .newline : nil
    }

    /// The model's first piece does not start with a space: word 0 finishes the word being typed.
    private var continuesTypedWord: Bool {
        guard let policy, policy.position.kind == .midWord, let first = received.first else { return false }
        return !first.isWhitespace
    }

    /// `endingAt`: leave out the word's tokens that start at or after this position (its trailing punctuation).
    private func evidence(for index: Int, words: [Word], wordOfCharacter: [Int], endingAt end: Int? = nil) -> SuggestionPolicy.WordEvidence {
        var score: Float = 1, minimum: Float = 1, running: Float = 1, firstWord: Float = 1
        var tokenCount = 0
        var margin: Float?
        var allowedMass: Float?
        for token in tokens {
            if let end, token.start >= end { break }
            let (first, last) = attribution(of: token, words: words, wordOfCharacter: wordOfCharacter)
            if first <= index {
                running *= token.score.p
                if first <= 0 { firstWord *= token.score.p }
                tokenCount += 1
            }
            guard first <= index, index <= last else { continue }
            score *= token.score.p
            minimum = min(minimum, token.score.p)
            if margin == nil { margin = token.score.margin }
            if let mass = token.score.allowedMass { allowedMass = min(allowedMass ?? 1, mass) }
        }
        // A lone dash ends in itself, so "—" counts as well as "later,".
        let followsClauseMark = index > 0 && CaretPosition.clauseMarks.contains(received[words[index - 1].end - 1])
        return SuggestionPolicy.WordEvidence(
            index: index, score: score, minimumToken: minimum, firstTokenMargin: margin, runningProduct: running,
            firstWordProduct: firstWord, tokenCount: tokenCount, minimumAllowedMass: allowedMass, startsNewWord: received.first?.isWhitespace ?? false,
            followsClauseMark: followsClauseMark,
            followsDanglingWord: index == 1 && trimsDanglingWords && isListed(words[0], index: 0, in: relaxingWords)
        )
    }

    /// Where the word's trailing punctuation starts, when it came in tokens of its own after the last letter or
    /// digit ("eration" + "."). Nil when there is none, or a token mixes it with letters.
    private func trailingPunctuationStart(of word: Word) -> Int? {
        guard let lastLetter = received[word.start..<word.end].lastIndex(where: { $0.isLetter || $0.isNumber }),
              lastLetter + 1 < word.end else { return nil }
        // The first token that holds punctuation of this word and nothing of its letters.
        guard let token = tokens.first(where: { $0.end > lastLetter + 1 && $0.start < word.end }),
              token.start >= lastLetter + 1 else { return nil }
        return token.start
    }

    private static let earlyPunctuation: Set<Character> = [".", ",", "!", "?", ";"]

    /// The letters of a word whose last token so far is punctuation of its own ("eration" + "."), when they would be
    /// kept on their own: the punctuation can only be kept or cut (`decideWords`), so the letters are final. Not
    /// for digits ("3" + "." + "5") or a single letter ("e" + "." + "g").
    private func finishedLetters(of word: Word, index: Int, words: [Word], wordOfCharacter: [Int]) -> Word? {
        guard let policy, policy.scored, let punctuation = trailingPunctuationStart(of: word), punctuation <= maxCharacters,
              received[punctuation..<word.end].allSatisfy(Self.earlyPunctuation.contains) else { return nil }
        let letters = received[word.start..<punctuation]
        guard letters.filter(\.isLetter).count >= 2, !letters.contains(where: \.isNumber), letters.last?.isLetter == true else {
            return nil
        }
        if index == 0, policy.position.openingWord, !continuesTypedWord { return nil }
        let evidence = self.evidence(for: index, words: words, wordOfCharacter: wordOfCharacter, endingAt: punctuation)
        guard policy.allows(evidence), policy.isSurePhrase(evidence) else { return nil }
        let shown = Word(start: word.start, end: punctuation)
        if let suggestionGuard {
            var texts = words[...index].map { String(received[$0.start..<$0.end]) }
            texts[index] = String(received[shown.start..<shown.end])
            if suggestionGuard.check(texts, index: index, continuesTypedWord: continuesTypedWord,
                                     startsSentence: policy.position.kind == .sentenceStart) != nil { return nil }
        }
        return shown
    }

    /// The words a token's text falls in. A token with only spaces (or, on healing steps, no visible text at all)
    /// belongs to the next word.
    private func attribution(of token: Token, words: [Word], wordOfCharacter: [Int]) -> (first: Int, last: Int) {
        var first = Int.max, last = -1
        for position in token.start..<token.end where wordOfCharacter[position] >= 0 {
            first = min(first, wordOfCharacter[position])
            last = max(last, wordOfCharacter[position])
        }
        if last >= 0 { return (first, last) }
        var position = token.start
        while position < wordOfCharacter.count, wordOfCharacter[position] < 0 { position += 1 }
        let next = position < wordOfCharacter.count ? wordOfCharacter[position] : words.count
        return (next, next)
    }

    // MARK: - Releasing

    /// While streaming: up to the last kept word that the suggestion could end on.
    private func releasableEnd() -> Int {
        let kept = provisional.map { self.kept + [$0] } ?? Array(self.kept.prefix(sureCount))
        var count = kept.count
        if trimsDanglingWords {
            while count > 0, isDangling(kept[count - 1], index: count - 1) { count -= 1 }
        }
        if count == 1, let suggestionGuard,
           suggestionGuard.mightStartEcho(String(received[kept[0].start..<kept[0].end]), continuesTypedWord: continuesTypedWord) {
            count = 0
        }
        if count > 0, let suggestionGuard {
            count -= suggestionGuard.possibleNoteCopy(kept[..<count].map { String(received[$0.start..<$0.end]) })
        }
        guard count > 0 else { return 0 }
        let end = kept[count - 1].end
        return Self.hasLetterOrDigit(received[..<end]) ? end : 0
    }

    private func finalEnd(trimming: Bool) -> Int {
        var count = min(kept.count, sureCount)
        if trimming || count < kept.count, trimsDanglingWords {
            while count > 0, isDangling(kept[count - 1], index: count - 1) { count -= 1 }
        }
        guard count > 0 else { return 0 }
        let end = kept[count - 1].end
        return Self.hasLetterOrDigit(received[..<end]) ? end : 0
    }

    private func isDangling(_ word: Word, index: Int) -> Bool { isListed(word, index: index, in: danglingWords) }

    /// Word 0 that finishes the typed word ("f" + "or") is never a dangling "or".
    private func isListed(_ word: Word, index: Int, in list: Set<String>) -> Bool {
        if index == 0, continuesTypedWord { return false }
        let text = String(received[word.start..<word.end])
        guard text.last.map({ $0.isLetter }) ?? false else { return false }
        return list.contains(text.lowercased())
    }

    // MARK: - Text

    private enum SuffixMatch { case none, partial, full }

    private func suffixMatch(at index: Int) -> SuffixMatch {
        guard !suffixAnchor.isEmpty else { return .none }
        let available = received.count - index
        let length = min(available, suffixAnchor.count)
        guard received[index..<(index + length)].elementsEqual(suffixAnchor[..<length]) else { return .none }
        return length == suffixAnchor.count ? .full : .partial
    }

    private static func anchor(of suffix: String) -> [Character] {
        let firstLine = suffix.prefix { !$0.isNewline }
        let words = firstLine.split(whereSeparator: \.isWhitespace).prefix(2)
        let anchor = words.joined(separator: " ").prefix(24)
        return Array(anchor.trimmingCharacters(in: .punctuationCharacters))
    }

    private static func words(in text: ArraySlice<Character>) -> [Word] {
        var words: [Word] = []
        var start: Int?
        for index in text.indices {
            if text[index].isWhitespace {
                if let begin = start { words.append(Word(start: begin, end: index)) }
                start = nil
            } else if start == nil {
                start = index
            }
        }
        if let begin = start { words.append(Word(start: begin, end: text.endIndex)) }
        return words
    }

    private static func wordIndexByCharacter(_ words: [Word], count: Int) -> [Int] {
        var map = [Int](repeating: -1, count: count)
        for (index, word) in words.enumerated() {
            for position in word.start..<word.end { map[position] = index }
        }
        return map
    }

    private static func hasLetterOrDigit(_ text: ArraySlice<Character>) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
    }
}
