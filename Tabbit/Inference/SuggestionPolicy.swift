import Foundation

/// How sure the model was of one generated token. Only the built-in llama.cpp model gives these.
struct TokenScore: Equatable, Codable, Sendable {
    /// Probability of the chosen token. On token-healing steps it is renormalised over the tokens the healing allows,
    /// so finishing a half-typed word is not penalised for the letters the writer already typed.
    var p: Float
    /// `p` minus the runner-up's probability.
    var margin: Float
    /// Healing steps only: the share of the whole distribution that the allowed tokens hold. Recorded, not gated on
    /// unless `Thresholds.allowedMass` is above zero.
    var allowedMass: Float? = nil
}

/// Where the caret sits, which decides how sure the model has to be before anything is shown.
struct CaretPosition: Equatable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        /// Right after a letter or digit: the model may finish the word being typed.
        case midWord
        /// Right after a letter or digit, and the model chose to start a new word (the typed word was complete).
        /// Only known once the model's first piece is in.
        case afterWord
        /// Right after a word known to be finished: the end of a suggestion the user just used up
        /// (`CompletionRequest.typedWordIsComplete`). The suggestion has to start a new word.
        case afterCompleteWord
        /// After a space (or other punctuation) in the middle of a sentence.
        case afterSpace
        /// After ", ", "; ", ": " or a dash.
        case afterClause
        /// After ". ", "! ", "? ", at a line start or at the very start.
        case sentenceStart
    }

    var kind: Kind
    /// Letters or digits follow the caret on the same line.
    var midLine: Bool
    /// The caret is inside the only word of the text: the suggestion may finish that word, and nothing more.
    var openingWord = false

    static let sentenceEnders: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
    static let clauseMarks: Set<Character> = [",", ";", ":", "—", "–"]

    /// `typedWordIsComplete`: the word before the caret is known to be finished (`CompletionRequest.typedWordIsComplete`).
    static func classify(prefix: String, suffix: String, typedWordIsComplete: Bool = false) -> CaretPosition {
        let midLine = suffix.prefix { !$0.isNewline }.contains { $0.isLetter || $0.isNumber }
        guard let last = prefix.last else { return CaretPosition(kind: .sentenceStart, midLine: midLine) }
        if PromptBuilder.isWordCharacter(last) {
            if typedWordIsComplete { return CaretPosition(kind: .afterCompleteWord, midLine: midLine) }
            let opening = wordCount(prefix: prefix, suffix: suffix, upTo: 2) < 2
            return CaretPosition(kind: .midWord, midLine: midLine, openingWord: opening)
        }
        let mark = prefix.reversed().first { !Self.isHorizontalSpace($0) }
        guard let mark, !mark.isNewline else { return CaretPosition(kind: .sentenceStart, midLine: midLine) }
        if sentenceEnders.contains(mark) { return CaretPosition(kind: .sentenceStart, midLine: midLine) }
        if clauseMarks.contains(mark) { return CaretPosition(kind: .afterClause, midLine: midLine) }
        return CaretPosition(kind: .afterSpace, midLine: midLine)
    }

    /// Words before the caret plus words after it on the same line, counted up to `limit`.
    static func wordCount(prefix: String, suffix: String, upTo limit: Int) -> Int {
        var words = 0
        for chunk in [Substring(prefix), suffix.prefix { !$0.isNewline }] {
            for _ in chunk.split(whereSeparator: \.isWhitespace) {
                words += 1
                if words >= limit { return words }
            }
        }
        return words
    }

    static func isHorizontalSpace(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\u{00A0}"
    }
}

/// Decides, word by word, whether a streamed continuation is good enough to show. It only ever cuts text or turns
/// it into nothing; it never changes what the model generates.
struct SuggestionPolicy {
    struct Thresholds: Equatable, Codable, Sendable {
        // The first word's score (product of its tokens' p) must reach this, by caret position. Tuned offline on the
        // quality evaluation (`PolicySweep`): below these the first word matched what was really typed less than
        // about half the time.
        var midWord: Float = 0.50
        var afterWord: Float = 0.90
        /// The word before is known to be finished, so the score is the next word's alone: no forced healing token is
        /// multiplied in. Measured on that score at the 168 spots in the quality texts where a suggestion was used up:
        /// 0.80 showed 37 there with the first word right 19 times, 0.85 showed 28 with 14 right, 0.65 showed 64 with 28
        /// right. Below 0.80 the extra ghosts were mostly wrong, on the tuning and the held-out texts alike.
        var afterCompleteWord: Float = 0.80
        var afterSpace: Float = 0.65
        var afterClause: Float = 0.80
        var sentenceStart: Float = 0.90
        /// Added to the first-word threshold when text follows the caret on the same line.
        var midLineExtra: Float = 0.15
        /// Word k ≥ 2: its own score, the running product over all tokens so far, its weakest token and its first
        /// token's margin must all reach these.
        var nextWord: Float = 0.85
        /// Word 2, when word 1 is a function word ("the", "pour") that would dangle on its own: its score needs only
        /// this much (the other later-word rules still apply), so a sure "the" is not lost to a slightly unsure noun.
        var afterDanglingWord: Float = 0.55
        var runningProduct: Float = 0.50
        var minimumToken: Float = 0.25
        var firstTokenMargin: Float = 0.10
        /// After two or more words, the word after a ", ; : —" must be at least this sure, or the suggestion ends at the mark.
        var clauseCrossing: Float = 0.75
        /// Healing steps whose allowed tokens hold less of the distribution than this give nothing. 0 = off.
        var allowedMass: Float = 0
        var sentenceStartCap = 3
        var midLineCap = 2
        /// Backends without scores show at most this many words.
        var unscoredCap = 3
        var maxCharacters = 48
        /// Overrides every word cap (the shadow evaluation records long continuations once and cuts them offline).
        var maxWordsOverride: Int? = nil
        var guards: SuggestionGuard.Rules = .standard
        /// Drop trailing "the", "for", "und", … when the suggestion was cut rather than finished.
        var trimDanglingWords = true

        static let `default` = Thresholds()

        /// Lets everything through (structural stops only, up to 8 words), for recording what the model would say.
        static let permissive = Thresholds(
            midWord: 0, afterWord: 0, afterCompleteWord: 0, afterSpace: 0, afterClause: 0, sentenceStart: 0, midLineExtra: 0,
            nextWord: 0, afterDanglingWord: 0, runningProduct: 0, minimumToken: 0, firstTokenMargin: 0, clauseCrossing: 0, allowedMass: 0,
            sentenceStartCap: 8, midLineCap: 8, unscoredCap: 8, maxCharacters: 400, maxWordsOverride: 8,
            guards: [], trimDanglingWords: false
        )

        func showThreshold(_ kind: CaretPosition.Kind) -> Float {
            switch kind {
            case .midWord: return midWord
            case .afterWord: return afterWord
            case .afterCompleteWord: return afterCompleteWord
            case .afterSpace: return afterSpace
            case .afterClause: return afterClause
            case .sentenceStart: return sentenceStart
            }
        }
    }

    /// What the filter knows about one finished word.
    struct WordEvidence {
        var index: Int
        /// Product of the p of the word's tokens (1 when no token was attributed to it).
        var score: Float
        var minimumToken: Float
        var firstTokenMargin: Float?
        /// Product of the p of every token up to and including this word.
        var runningProduct: Float
        var minimumAllowedMass: Float?
        /// Word 0 only: the model started a new word rather than finishing the typed one.
        var startsNewWord: Bool
        /// The word before this one ends in ", ; : —".
        var followsClauseMark: Bool
        /// Word 1 only: word 0 is a function word that a cut suggestion would trim away.
        var followsDanglingWord = false
    }

    let thresholds: Thresholds
    let position: CaretPosition
    /// Scores are fed (llama.cpp). Without them only the structural and content rules apply.
    let scored: Bool
    let wordCap: Int

    init(thresholds: Thresholds, position: CaretPosition, scored: Bool, userCap: Int) {
        self.thresholds = thresholds
        self.position = position
        self.scored = scored
        var cap = max(1, userCap)
        if position.kind == .sentenceStart { cap = min(cap, thresholds.sentenceStartCap) }
        if position.midLine { cap = min(cap, thresholds.midLineCap) }
        if position.openingWord { cap = 1 }
        if !scored { cap = min(cap, thresholds.unscoredCap) }
        wordCap = max(1, thresholds.maxWordsOverride ?? cap)
    }

    /// Without scores there is no telling a good sentence start from a guess, so nothing is shown there.
    var showsNothing: Bool { !scored && position.kind == .sentenceStart && thresholds.maxWordsOverride == nil }

    func firstWordThreshold(startsNewWord: Bool) -> Float {
        let kind: CaretPosition.Kind
        switch position.kind {
        case .midWord where startsNewWord: kind = .afterWord
        // Punctuation right after a finished word (", see you") keeps the mid-word bar it had before the word was known
        // to be finished (its score no longer holds a healing token). A letter or digit there never gets this far
        // (`ContinuationFilter` shows nothing).
        case .afterCompleteWord where !startsNewWord: kind = .midWord
        default: kind = position.kind
        }
        return thresholds.showThreshold(kind) + (position.midLine ? thresholds.midLineExtra : 0)
    }

    /// Whether the word may be shown, as far as the model's confidence goes.
    func allows(_ word: WordEvidence) -> Bool {
        guard scored else { return true }
        if thresholds.allowedMass > 0, let mass = word.minimumAllowedMass, mass < thresholds.allowedMass { return false }
        if word.index == 0 {
            return word.score >= firstWordThreshold(startsNewWord: word.startsNewWord)
        }
        let needed = word.index == 1 && word.followsDanglingWord ? min(thresholds.afterDanglingWord, thresholds.nextWord) : thresholds.nextWord
        if word.score < needed { return false }
        if word.runningProduct < thresholds.runningProduct { return false }
        if word.minimumToken < thresholds.minimumToken { return false }
        if let margin = word.firstTokenMargin, margin < thresholds.firstTokenMargin { return false }
        if word.index >= 2, word.followsClauseMark, word.score < thresholds.clauseCrossing { return false }
        return true
    }

    /// Short function words a suggestion should not end on when it was cut, by language. German "du" and "die"
    /// are full words, so the lists are only mixed while the language is unknown.
    static let danglingEnglish: Set<String> = [
        "the", "a", "an", "to", "for", "of", "and", "or", "with", "by", "in", "on", "at", "from", "about", "into",
        "than", "we", "your", "my", "our", "is", "are", "next", "but", "so", "that", "this", "if", "as", "because",
    ]
    static let danglingGerman: Set<String> = [
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "und", "zu", "mit", "für", "von", "auf", "an",
        "im", "bei", "nach", "aber", "dass",
    ]
    static let danglingFrench: Set<String> = [
        "le", "la", "les", "de", "du", "des", "et", "à", "au", "aux", "pour", "avec", "un", "une", "en", "sur", "dans",
        "mais", "que",
    ]

    static func danglingWords(for language: WritingLanguage?) -> Set<String> {
        switch language {
        case .english: return danglingEnglish
        case .german: return danglingGerman
        case .french: return danglingFrench
        case .italian, .spanish: return danglingEnglish
        case nil: return danglingEnglish.union(danglingGerman).union(danglingFrench)
        }
    }
}

/// Content checks on each finished word of a suggestion, for every backend. Each one stops the suggestion before
/// the offending word (or turns it into nothing when that is the first word). Built once per request.
struct SuggestionGuard {
    struct Rules: OptionSet, Codable, Hashable, Sendable {
        let rawValue: Int
        /// Brackets, markdown, links, "KEYWORDS:" style labels, "Your Name".
        static let markup = Rules(rawValue: 1 << 0)
        static let emoji = Rules(rawValue: 1 << 1)
        /// Numbers, weekdays, months and times that appear nowhere in the typed text or the context.
        static let specifics = Rules(rawValue: 1 << 2)
        /// Capitalised words mid-sentence that are no known name (English, French or undetected text only).
        static let unknownNames = Rules(rawValue: 1 << 3)
        /// Loops and echoes of the typed text, and words made of one short piece repeated ("1111111", "hahaha").
        static let repetition = Rules(rawValue: 1 << 4)
        /// Four words in a row copied from the context.
        static let contextCopy = Rules(rawValue: 1 << 5)
        /// The writer's own name, except where they would write it themselves ("this is Alex", "Thanks, Alex").
        static let writerName = Rules(rawValue: 1 << 6)
        /// Letters outside the alphabets of the supported languages ("zięki") that the writer has not used.
        static let foreignLetters = Rules(rawValue: 1 << 7)

        static let all: Rules = [.markup, .emoji, .specifics, .unknownNames, .repetition, .contextCopy, .writerName, .foreignLetters]
        /// What the app uses. `unknownNames` cut too many real words (job titles, "Hello", the writer's own name
        /// when none is set) for the made-up names it caught; the confidence rules already stop most of those.
        static let standard: Rules = [.markup, .emoji, .specifics, .repetition, .contextCopy, .writerName, .foreignLetters]
    }

    enum Rule: String, Codable, Sendable {
        case markup, emoji, specifics, unknownName, repetition, contextCopy, writerName, foreignLetters
    }

    struct Stop: Equatable {
        var rule: Rule
        /// The suggestion is cut before this word (0: nothing is shown).
        var beforeWord: Int
    }

    private let rules: Rules
    private let prefixTail: String
    private let prefixHasEmoji: Bool
    /// Lower-cased words of the end of the typed text, oldest first.
    private let prefixWords: [String]
    /// Lower-cased words found in the typed text, the context, the vocabulary and the writer's name.
    private let knownWords: Set<String>
    /// Words of the context, the vocabulary and the writer's name: lower-cased, and as written. Terms like "JSON",
    /// "NASA", "Q3" or "M365" from there are never taken for markup or made-up numbers.
    private let termsLower: Set<String>
    private let termsAsWritten: Set<String>
    /// Typed text and context, lower-cased, for finding weekdays, months and times.
    private let evidence: String
    /// Every number in the typed text and the context ("1/2", "2026-12-15", "10:30"), and each digit run in them.
    private let evidenceNumbers: Set<String>
    /// The same without the number or word being typed at the caret, which is no evidence for how it goes on.
    private let evidenceNumbersBeforeTyped: Set<String>
    /// Letters the writer, the screen or the vocabulary already use.
    private let evidenceLetters: Set<Character>
    private let contextGrams: Set<String>
    private let prefixGrams: Set<String>
    private let prefixGrams3: Set<String>
    private let checksNames: Bool
    /// The last word typed, when the caret is after it (not inside it).
    private let lastTypedWord: String?
    /// The same, as written ("Thanks," keeps its comma).
    private let lastTypedWordAsWritten: String?
    /// What is typed right before the caret with no space in between ("Q", "079 1" → "1"); word 0 may go on from it.
    private let typedToken: String
    /// Lower-cased words of the writer's name.
    private let writerNameWords: Set<String>
    /// The user's own details (`CompletionRequest.ownFacts`), each as its whitespace-separated pieces (`factKey`).
    /// A word is let through only as part of a whole detail (`isOwnFact`): the user's email, "Bahnhofstrasse 12" or
    /// "+41 79 123 45 67" word by word from the start. A "12" or "45" on its own is still a made-up number.
    private let ownFacts: [[String]]
    /// The pieces of the typed text before the piece at the caret (`factKey`), at most as many as the longest detail
    /// has, for a detail the writer started.
    private let typedFactKeys: [String]

    init(request: CompletionRequest, rules: Rules) {
        self.rules = rules
        let tail = String(request.prefix.suffix(600))
        prefixTail = tail
        prefixHasEmoji = tail.unicodeScalars.contains(where: Self.isEmoji)
        let typedWords = Self.words(tail)
        prefixWords = Array(typedWords.suffix(40))
        let context = request.context ?? ""
        let names = request.vocabulary + [request.writerName]
        let termWords = Self.words(context) + names.flatMap(Self.words)
        knownWords = Set(typedWords + termWords)
        termsLower = Set(termWords)
        termsAsWritten = Set((context + "\n" + names.joined(separator: "\n")).split(whereSeparator: \.isWhitespace).map {
            String($0).trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        })
        evidence = (tail + "\n" + context).lowercased()
        typedToken = String(tail.reversed().prefix { !$0.isWhitespace }.reversed())
        evidenceNumbers = Self.numberSet(tail + "\n" + context)
        evidenceNumbersBeforeTyped = Self.numberSet(String(tail.dropLast(typedToken.count)) + "\n" + context)
        evidenceLetters = Set((tail + context + request.vocabulary.joined()).lowercased().filter(\.isLetter))
        // The user's own details are not evidence for anything else: none of their digits or letters is added above.
        // The name is not among them, so the name rule stays as it is.
        ownFacts = request.ownFacts.map(Self.factKeys).filter { !$0.isEmpty }
        let longestFact = ownFacts.map(\.count).max() ?? 0
        typedFactKeys = longestFact == 0 ? []
            : Array(Self.factKeys(String(tail.dropLast(typedToken.count).suffix(200))).suffix(longestFact))
        contextGrams = Self.fourGrams(Self.words(context))
        prefixGrams = Self.fourGrams(typedWords)
        prefixGrams3 = Self.grams(Array(typedWords.suffix(40)), length: 3)
        checksNames = request.language == nil || request.language == .english || request.language == .french
        // A word known to be finished counts as typed, like one with a space after it.
        let endsInWord = !request.typedWordIsComplete && (request.prefix.last.map(PromptBuilder.isWordCharacter) ?? false)
        lastTypedWord = endsInWord ? nil : prefixWords.last
        lastTypedWordAsWritten = endsInWord ? nil : tail.split(whereSeparator: \.isWhitespace).last.map(String.init)
        writerNameWords = Set(Self.words(request.writerName).filter { $0.count >= 2 })
    }

    /// Checks `words[index]` (as written, punctuation attached). `continuesTypedWord`: word 0 finishes the word the
    /// writer is typing. `startsSentence`: word 0 opens a sentence, so a capital letter says nothing.
    func check(_ words: [String], index: Int, continuesTypedWord: Bool, startsSentence: Bool) -> Stop? {
        let word = words[index]
        let norm = Self.normalized(word)
        let typedOn = index == 0 && continuesTypedWord
        // The word as it will read: word 0 glued to what is typed before the caret.
        let whole = typedOn ? typedToken + word : word
        let wholeNorm = Self.normalized(whole)
        // The user's own email, street or phone number, as a whole: no markup, no made-up number, no foreign letter.
        let ownFact = isOwnFact(words, index: index, continuesTypedWord: continuesTypedWord)

        if rules.contains(.markup), !ownFact, let stop = markup(word, words: words, index: index) { return stop }
        if rules.contains(.emoji), !prefixHasEmoji, word.unicodeScalars.contains(where: Self.isEmoji) {
            return Stop(rule: .emoji, beforeWord: index)
        }
        if rules.contains(.specifics), !ownFact, !termsLower.contains(wholeNorm) {
            if typedOn ? madeUpNumber(continuing: whole, generatedFrom: typedToken.count) : isMadeUpSpecific(word, normalized: norm) {
                return Stop(rule: .specifics, beforeWord: index)
            }
        }
        if rules.contains(.foreignLetters), !ownFact, hasForeignLetters(whole) {
            return Stop(rule: .foreignLetters, beforeWord: index)
        }
        if rules.contains(.writerName), !typedOn, writerNameWords.contains(norm), !writesOwnName(words, index: index) {
            return Stop(rule: .writerName, beforeWord: index)
        }
        if rules.contains(.unknownNames), checksNames, !typedOn, !(index == 0 && startsSentence), !ownFact,
           isUnknownName(word, normalized: norm) {
            return Stop(rule: .unknownName, beforeWord: index)
        }
        if rules.contains(.repetition) {
            if Self.isRepeatedUnit(whole), !ownFact, !knownWords.contains(wholeNorm) {
                return Stop(rule: .repetition, beforeWord: index)
            }
            if let stop = repetition(words, index: index, continuesTypedWord: continuesTypedWord) { return stop }
        }
        if rules.contains(.contextCopy), !norm.isEmpty, copiesContext(words, index: index, continuesTypedWord: continuesTypedWord) {
            return Stop(rule: .contextCopy, beforeWord: index)
        }
        return nil
    }

    /// `words[index]` is a piece of one of the user's own details, and the pieces before it (in the suggestion, then
    /// in the typed text) are that detail's pieces before it. The first piece of a longer detail counts on its own
    /// only when it holds a letter, or is the start of a phone number ("+41", "079"): a bare "12" of "12 Elm Street"
    /// waits for evidence like any number.
    private func isOwnFact(_ words: [String], index: Int, continuesTypedWord: Bool) -> Bool {
        guard !ownFacts.isEmpty else { return false }
        var sequence = typedFactKeys
        var pieces = words[...index].map(Self.factKey)
        if continuesTypedWord {
            // Word 0 finishes the piece typed at the caret ("+41 79 1" + "23").
            pieces[0] = Self.factKey(typedToken + words[0])
        } else if !typedToken.isEmpty {
            sequence.append(Self.factKey(typedToken))
        }
        sequence += pieces
        guard let current = sequence.last, !current.isEmpty else { return false }
        for fact in ownFacts {
            for position in fact.indices where fact[position] == current {
                if position == 0 {
                    if fact.count == 1 || Self.startsOnItsOwn(fact[0]) { return true }
                    continue
                }
                guard sequence.count > position else { continue }
                if Array(sequence[(sequence.count - 1 - position)..<(sequence.count - 1)]) == Array(fact[..<position]) {
                    return true
                }
            }
        }
        return false
    }

    /// The first piece of a detail that is let through before the rest has come: a word ("Bahnhofstrasse"), or a
    /// phone number's "+41" or "079". Not a plain number ("12" of "12 Elm Street").
    private static func startsOnItsOwn(_ piece: String) -> Bool {
        piece.contains(where: \.isLetter) || piece.hasPrefix("+") || (piece.hasPrefix("0") && piece.count >= 3)
    }

    /// Lower-cased, without the punctuation around it except a leading "+" ("+41" stays, "12," is "12").
    static func factKey(_ piece: String) -> String {
        piece.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+")).inverted)
    }

    static func factKeys(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { factKey(String($0)) }.filter { !$0.isEmpty }
    }

    /// Word 0 is one of the last words typed: the next word may show the suggestion is an echo, so it is held back
    /// until then.
    func mightStartEcho(_ firstWord: String, continuesTypedWord: Bool) -> Bool {
        guard rules.contains(.repetition), !continuesTypedWord else { return false }
        let norm = Self.normalized(firstWord)
        return !norm.isEmpty && prefixWords.suffix(12).contains(norm)
    }

    // MARK: Rules

    private static let markupCharacters: Set<Character> = ["[", "]", "{", "}", "<", ">", "*", "#", "|", "_", "`"]

    private func markup(_ word: String, words: [String], index: Int) -> Stop? {
        if word.contains(where: { Self.markupCharacters.contains($0) && !prefixTail.contains($0) }) {
            return Stop(rule: .markup, beforeWord: index)
        }
        let lower = word.lowercased()
        for marker in ["http", "www.", "@"] where lower.contains(marker) && !prefixTail.lowercased().contains(marker) {
            return Stop(rule: .markup, beforeWord: index)
        }
        if index > 0, words[index - 1] == "Your", word.hasPrefix("Name") {
            return Stop(rule: .markup, beforeWord: index - 1)
        }
        let letters = word.filter(\.isLetter)
        if letters.count >= 4, letters.allSatisfy(\.isUppercase), !prefixTail.contains(letters),
           !termsAsWritten.contains(word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)) {
            return Stop(rule: .markup, beforeWord: index)
        }
        if word.count > 1, word.hasSuffix(":"), !prefixTail.contains(word) {
            return Stop(rule: .markup, beforeWord: index)
        }
        return nil
    }

    private func isMadeUpSpecific(_ word: String, normalized norm: String) -> Bool {
        if Self.numbers(in: word).contains(where: { !evidenceNumbers.contains($0.text) }) { return true }
        guard !norm.isEmpty, !evidence.contains(norm) else { return false }
        if Self.calendarWords.contains(norm) { return true }
        // "May" and "March" are months only with a capital (and the ambiguous ones are left alone otherwise).
        if Self.capitalisedCalendarWords.contains(norm), word.first?.isUppercase == true { return true }
        let bare = word.trimmingCharacters(in: .punctuationCharacters)
        if ["AM", "PM", "a.m", "p.m", "A.M", "P.M"].contains(bare) { return true }
        return false
    }

    /// Word 0 goes on from what is typed at the caret: a number it adds digits to ("079 1" + "23", "2026-0" + "01")
    /// has to be on screen or typed before, as a whole. The word itself is the writer's, so weekdays and months
    /// they started are left alone.
    private func madeUpNumber(continuing whole: String, generatedFrom offset: Int) -> Bool {
        Self.numbers(in: whole).contains { number in
            number.end > offset && number.hasDigit(after: offset, in: whole) && !evidenceNumbersBeforeTyped.contains(number.text)
        }
    }

    /// Letters none of Tabbit's languages (English, German, French, Italian, Spanish) write, unless the writer, the
    /// screen or the vocabulary already use them.
    private func hasForeignLetters(_ word: String) -> Bool {
        word.lowercased().contains { $0.isLetter && !Self.latinLetters.contains($0) && !evidenceLetters.contains($0) }
    }

    /// The writer writes their own name after "I am", "this is", "I'm", or under a sign-off ("Thanks, Alex").
    private func writesOwnName(_ words: [String], index: Int) -> Bool {
        let previous = index > 0 ? words[index - 1] : lastTypedWordAsWritten
        guard let previous else { return false }
        let norm = Self.normalized(previous)
        if Self.ownNameLeads.contains(norm) { return true }
        return previous.hasSuffix(",") && Self.signOffs.contains(norm)
    }

    private func isUnknownName(_ word: String, normalized norm: String) -> Bool {
        guard let first = word.first(where: \.isLetter), first.isUppercase, !norm.isEmpty else { return false }
        guard word.first?.isLetter == true || word.first == "\"" || word.first == "(" else { return false }
        // "I", "I'm", "I'll", "I've", "I'd".
        if norm == "i" || norm.hasPrefix("i'") || norm.hasPrefix("i’") { return false }
        return !knownWords.contains(norm)
    }

    private func repetition(_ words: [String], index: Int, continuesTypedWord: Bool) -> Stop? {
        let norms = words[...index].map(Self.normalized)
        let norm = norms[index]
        guard !norm.isEmpty else { return nil }
        if index >= 1, norms[index - 1] == norm { return Stop(rule: .repetition, beforeWord: index) }
        if index >= 3, norms[index - 3] == norms[index - 1], norms[index - 2] == norm {
            return Stop(rule: .repetition, beforeWord: index)
        }
        if norms.filter({ $0 == norm }).count >= 3 { return Stop(rule: .repetition, beforeWord: index) }
        if index == 0, !continuesTypedWord, norm == lastTypedWord { return Stop(rule: .repetition, beforeWord: 0) }
        // The suggestion so far repeats a run of the last words typed ("running a bit late, " → "running a bit").
        let start = index == 0 || continuesTypedWord ? 1 : 0
        if index - start >= 1 {
            let run = Array(norms[start...index])
            if Self.contains(Array(prefixWords.suffix(12)), run) { return Stop(rule: .repetition, beforeWord: start) }
        }
        if index >= 2, prefixGrams3.contains(norms[(index - 2)...index].joined(separator: " ")) {
            return Stop(rule: .repetition, beforeWord: index - 2)
        }
        return nil
    }

    private func copiesContext(_ words: [String], index: Int, continuesTypedWord: Bool) -> Bool {
        guard !contextGrams.isEmpty else { return false }
        var sequence = Array(prefixWords.suffix(3))
        var norms = words[...index].map(Self.normalized).filter { !$0.isEmpty }
        if continuesTypedWord, !norms.isEmpty, !sequence.isEmpty {
            sequence[sequence.count - 1] += norms.removeFirst()
        }
        sequence += norms
        guard sequence.count >= 4 else { return false }
        let gram = sequence.suffix(4).joined(separator: " ")
        return contextGrams.contains(gram) && !prefixGrams.contains(gram)
    }

    // MARK: Helpers

    private static let calendarWords: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "april", "june", "july", "august", "september", "october", "november", "december",
        "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag",
        "januar", "februar", "märz", "juni", "juli", "oktober", "dezember",
        "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche",
        "janvier", "février", "avril", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre",
        "o'clock", "uhr",
    ]
    private static let capitalisedCalendarWords: Set<String> = ["may", "march", "mai", "mars"]

    /// Lower-case letters of English, German, French, Italian and Spanish.
    static let latinLetters: Set<Character> = Set("abcdefghijklmnopqrstuvwxyzàáâäæçèéêëìíîïñòóôöœùúûüÿß")
    /// After these the writer may well write their own name.
    private static let ownNameLeads: Set<String> = ["is", "am", "i'm", "im", "bin", "suis", "sono", "soy"]
    /// Sign-offs followed by a comma ("Thanks, Alex").
    private static let signOffs: Set<String> = [
        "thanks", "regards", "best", "cheers", "greetings", "wishes", "sincerely", "love", "yours", "faithfully",
        "truly", "grüsse", "grüße", "gruss", "gruß", "dank", "merci", "cordialement", "salutations", "bises", "saluti",
        "grazie", "saludos", "gracias", "ciao",
    ]

    /// Digits joined by "/", ".", ":", "," or "-" are one number ("1/2", "2026-12-15", "10:30", "1,000").
    static let numberJoiners: Set<Character> = ["/", ".", ":", ",", "-"]

    struct Number: Equatable {
        var text: String
        /// Character offsets of the number in the text it was found in.
        var start: Int
        var end: Int

        func hasDigit(after offset: Int, in text: String) -> Bool {
            Array(text)[max(start, offset)..<end].contains(where: \.isNumber)
        }
    }

    /// The numbers in `text`, in order.
    static func numbers(in text: String) -> [Number] {
        let characters = Array(text)
        var result: [Number] = []
        var start: Int?
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isNumber {
                if start == nil { start = index }
            } else if let begin = start {
                let joins = numberJoiners.contains(character) && index + 1 < characters.count && characters[index + 1].isNumber
                if !joins {
                    result.append(Number(text: String(characters[begin..<index]), start: begin, end: index))
                    start = nil
                }
            }
            index += 1
        }
        if let begin = start { result.append(Number(text: String(characters[begin...]), start: begin, end: characters.count)) }
        return result
    }

    /// Every number in `text` and each digit run in it, so "10" counts as written where "10:30" is.
    private static func numberSet(_ text: String) -> Set<String> {
        var set = Set<String>()
        for number in numbers(in: text) {
            set.insert(number.text)
            for run in number.text.split(whereSeparator: { !$0.isNumber }) { set.insert(String(run)) }
        }
        return set
    }

    /// Five or more letters or digits made of one piece of one to three characters said at least three times over
    /// ("1111111", "lolololol", "hahaha").
    static func isRepeatedUnit(_ word: String) -> Bool {
        let characters = Array(word.lowercased().filter { $0.isLetter || $0.isNumber })
        guard characters.count >= 5 else { return false }
        for unit in 1...3 where characters.count >= unit * 3 {
            if characters.indices.allSatisfy({ characters[$0] == characters[$0 % unit] }) { return true }
        }
        return false
    }

    static func isEmoji(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x2000)
    }

    /// Lower-cased, without the punctuation around it: "Friday," → "friday".
    static func normalized(_ word: String) -> String {
        word.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { normalized(String($0)) }.filter { !$0.isEmpty }
    }

    private static func fourGrams(_ words: [String]) -> Set<String> { grams(words, length: 4) }

    private static func grams(_ words: [String], length: Int) -> Set<String> {
        guard words.count >= length else { return [] }
        return Set((0...(words.count - length)).map { words[$0..<($0 + length)].joined(separator: " ") })
    }

    private static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<(start + needle.count)]) == needle {
            return true
        }
        return false
    }
}
