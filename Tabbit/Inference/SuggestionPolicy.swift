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

    static func classify(prefix: String, suffix: String) -> CaretPosition {
        let midLine = suffix.prefix { !$0.isNewline }.contains { $0.isLetter || $0.isNumber }
        guard let last = prefix.last else { return CaretPosition(kind: .sentenceStart, midLine: midLine) }
        if PromptBuilder.isWordCharacter(last) {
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
            for _ in chunk.split(whereSeparator: { $0.isWhitespace || isHorizontalSpace($0) }) {
                words += 1
                if words >= limit { return words }
            }
        }
        return words
    }

    /// Also the characters without any width that web editors keep on lines that are empty (Obsidian, Slack).
    static func isHorizontalSpace(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\u{00A0}" || character == "\u{200B}" || character == "\u{FEFF}"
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
        var afterSpace: Float = 0.65
        var afterClause: Float = 0.80
        var sentenceStart: Float = 0.90
        /// Added to the first-word threshold when text follows the caret on the same line. Below zero: the model writes left
        /// to right, so its first word is less sure there, and `midLineFit` checks the whole suggestion against the text
        /// after the caret instead.
        var midLineExtra: Float = -0.1
        /// Mid-line, nothing is shown at these positions, however sure the model is.
        var midLineSilent: Set<CaretPosition.Kind> = [.sentenceStart]
        /// Word k ≥ 2: its own score, the running product over all tokens so far, its weakest token and its first
        /// token's margin must all reach these.
        var nextWord: Float = 0.85
        /// Word 2, when word 1 is a function word ("the", "pour") that would dangle on its own (`relaxingWords`): its
        /// score needs only this much (the other later-word rules still apply), so a sure "the" is not lost to a
        /// slightly unsure noun.
        var afterDanglingWord: Float = 0.55
        var runningProduct: Float = 0.50
        var minimumToken: Float = 0.25
        var firstTokenMargin: Float = 0.10
        /// After two or more words, the word after a ", ; : —" must be at least this sure, or the suggestion ends at the mark.
        var clauseCrossing: Float = 0.75
        /// The average score (geometric mean) of all tokens so far that a suggestion may end on. A word below it is held
        /// back until the words after it lift the average again. 0 = off (`loosened(forLength:)` turns it on).
        var phraseMean: Float = 0
        /// The chance that everything after the first word is right (product of those tokens' p) has to stay at least this
        /// high. 0 = off. Base models only (`base`): their scores say how often a phrase is right, a chat model's don't.
        var restChance: Float = 0
        /// Give up once this many words in a row were held back.
        var maxHeldWords = 3
        /// So many words in a row copied from the context end the suggestion (`SuggestionGuard.Rules.contextCopy`).
        var maxCopiedWords = 4
        /// Healing steps whose allowed tokens hold less of the distribution than this give nothing. 0 = off.
        var allowedMass: Float = 0
        var sentenceStartCap = 3
        var midLineCap = 4
        /// How much likelier the text after the caret has to become with the suggestion in front of it (`MidLineFit`, the
        /// average log chance per token). nil = not checked. Measured on 164 sentences with words taken out and 164 whole ones
        /// (`FeatureEvalTests.testMidLine`, plain Gemma 4 E2B): 41 suggestions in the gaps instead of 23, and none instead of
        /// 6 where nothing was missing. The first word was the one taken out in 17 of the 41 (13 of the 23 before).
        var midLineFit: Float? = 0.5
        /// Backends without scores show at most this many words.
        var unscoredCap = 3
        var maxCharacters = 48
        /// Overrides every word cap (the shadow evaluation records long continuations once and cuts them offline).
        var maxWordsOverride: Int? = nil
        var guards: SuggestionGuard.Rules = .standard
        /// Drop trailing "the", "for", "und", … when the suggestion was cut rather than finished.
        var trimDanglingWords = true

        static let `default` = Thresholds()

        /// For base models (`ModelEntry.isBase`), whose scores are lower than a chat model's and mean more. From a shadow
        /// run of Gemma 4 E2B on 24 texts the limits had not been tuned on (`scripts/tune_phrase_limits.py`): at these
        /// first-word limits the first word is right about 88 % (inside a word), 52 % (after a finished one) and 61 %
        /// (after a space) of the time. After a clause mark and at a sentence start only a few cases show at 0.35. On 12 more
        /// texts, written after the limit was set, the first word was right in 8 of 11 and 2 of 3 of them (E4B: 9 of 13 and
        /// 1 of 2). A lower limit adds mostly wrong words at a sentence start.
        /// `restChance`: half of all shown words match what was typed at 0.05, 42 % at 0.01, which only finishing the
        /// sentence allows. Read by hand, nearly all phrases of 3 or more words from 0.05 to 0.10 were something the writer
        /// could have meant, and about three in four from 0.02 to 0.05.
        static let base = Thresholds(
            midWord: 0.2, afterWord: 0.35, afterSpace: 0.25, afterClause: 0.35, sentenceStart: 0.35, nextWord: 0,
            afterDanglingWord: 0, runningProduct: 0, minimumToken: 0, firstTokenMargin: 0, clauseCrossing: 0, restChance: 0.05
        )

        /// Lets everything through (structural stops only, up to a sentence), for recording what the model would say.
        static let permissive = Thresholds(
            midWord: 0, afterWord: 0, afterSpace: 0, afterClause: 0, sentenceStart: 0, midLineExtra: 0, midLineSilent: [],
            nextWord: 0, afterDanglingWord: 0, runningProduct: 0, minimumToken: 0, firstTokenMargin: 0, clauseCrossing: 0, allowedMass: 0,
            sentenceStartCap: 8, midLineCap: 8, midLineFit: nil, unscoredCap: 8, maxCharacters: 400, maxWordsOverride: fullSentenceWords,
            guards: [], trimDanglingWords: false
        )

        /// The suggestion length that finishes the sentence: the top of the slider.
        static let fullSentenceLength = 10
        /// A sentence that has not ended after this many words is cut.
        static let fullSentenceWords = 20

        /// The limits for a suggestion length the user picked. Up to 4 words nothing changes. For more
        /// words, one unsure word ("a dedicated", 0.45) says little about whether the phrase is a good one, so the
        /// later words are judged together (`phraseMean`) instead of one by one. The first word's limits stay, so
        /// Tabbit shows up in almost the same places.
        func loosened(forLength length: Int) -> Thresholds {
            guard length > 4, nextWord > 0 || restChance > 0 else { return self }
            let finishesSentence = length >= Self.fullSentenceLength
            let words = finishesSentence ? Self.fullSentenceWords : length
            var loosened = self
            // Read by hand on the tuning texts: of the phrases of 4 or more words with an average of 0.80 or more, 78 %
            // read as something the writer could have meant, from 0.75 to 0.80 about half, from 0.70 to 0.75 one in nine.
            if phraseMean == 0, restChance == 0 { loosened.phraseMean = finishesSentence ? 0.75 : 0.80 }
            if finishesSentence { loosened.restChance = min(restChance, 0.01) }
            // A reply says the words of the message again ("yes, I can bring the printed handouts to the workshop").
            loosened.maxCopiedWords = max(maxCopiedWords, 8)
            loosened.nextWord = 0
            loosened.afterDanglingWord = 0
            loosened.runningProduct = 0
            loosened.minimumToken = 0
            loosened.firstTokenMargin = 0
            loosened.clauseCrossing = 0
            loosened.maxCharacters = max(maxCharacters, words * 12)
            if finishesSentence { loosened.sentenceStartCap = max(sentenceStartCap, words) }
            return loosened
        }

        func showThreshold(_ kind: CaretPosition.Kind) -> Float {
            switch kind {
            case .midWord: return midWord
            case .afterWord: return afterWord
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
        /// The same up to and including the first word.
        var firstWordProduct: Float = 1
        /// How many tokens `runningProduct` covers.
        var tokenCount = 1
        var minimumAllowedMass: Float?
        /// Word 0 only: the model started a new word rather than finishing the typed one.
        var startsNewWord: Bool
        /// The word before this one ends in ", ; : —".
        var followsClauseMark: Bool
        /// Word 1 only: word 0 is one of `relaxingWords`.
        var followsDanglingWord = false
    }

    let thresholds: Thresholds
    let position: CaretPosition
    /// Scores are fed (llama.cpp). Without them only the structural and content rules apply.
    let scored: Bool
    let wordCap: Int

    init(thresholds: Thresholds, position: CaretPosition, scored: Bool, userCap: Int) {
        // Text put in the middle of a line has to fit both sides, so its later words stay as sure as before.
        let thresholds = position.midLine ? thresholds : thresholds.loosened(forLength: userCap)
        self.thresholds = thresholds
        self.position = position
        self.scored = scored
        var cap = userCap >= Thresholds.fullSentenceLength ? Thresholds.fullSentenceWords : max(1, userCap)
        if position.kind == .sentenceStart { cap = min(cap, thresholds.sentenceStartCap) }
        if position.midLine { cap = min(cap, scored ? thresholds.midLineCap : min(thresholds.midLineCap, 2)) }
        if position.openingWord { cap = 1 }
        if !scored { cap = min(cap, thresholds.unscoredCap) }
        wordCap = max(1, thresholds.maxWordsOverride ?? cap)
    }

    /// Without scores there is no telling a good sentence start from a guess, so nothing is shown there.
    var showsNothing: Bool { !scored && position.kind == .sentenceStart && thresholds.maxWordsOverride == nil }

    func firstWordThreshold(startsNewWord: Bool) -> Float {
        let kind: CaretPosition.Kind = position.kind == .midWord && startsNewWord ? .afterWord : position.kind
        let threshold = thresholds.showThreshold(kind)
        guard position.midLine else { return threshold }
        // No score reaches it: nothing is shown here.
        if thresholds.midLineSilent.contains(kind) { return .infinity }
        return threshold + thresholds.midLineExtra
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
        if word.runningProduct < thresholds.restChance * word.firstWordProduct { return false }
        if let margin = word.firstTokenMargin, margin < thresholds.firstTokenMargin { return false }
        if word.index >= 2, word.followsClauseMark, word.score < thresholds.clauseCrossing { return false }
        return true
    }

    /// Whether the suggestion may end on this word, as far as the average of the whole phrase goes.
    func isSurePhrase(_ word: WordEvidence) -> Bool {
        guard scored, thresholds.phraseMean > 0, word.index > 0 else { return true }
        return pow(word.runningProduct, 1 / Float(max(word.tokenCount, 1))) >= thresholds.phraseMean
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
    static let danglingItalian: Set<String> = [
        "il", "lo", "la", "i", "gli", "le", "un", "una", "di", "del", "della", "dello", "dei", "degli", "delle", "a",
        "al", "alla", "allo", "ai", "agli", "alle", "da", "dal", "dalla", "in", "nel", "nella", "sul", "sulla", "per",
        "con", "tra", "fra", "e", "o", "ma", "che", "se", "non", "ogni",
    ]
    static let danglingSpanish: Set<String> = [
        "el", "la", "los", "las", "lo", "le", "se", "un", "una", "unos", "unas", "de", "del", "a", "al", "en", "para",
        "por", "con", "sin", "hasta", "desde", "hacia", "y", "e", "o", "u", "pero", "que", "porque", "mi", "mis",
        "tus", "su", "sus", "muy", "cada",
    ]
    /// More words a cut suggestion should not end on ("the steps were not", "the fifth day of each", "Je te réponds
    /// concernant"). Kept out of `shortFunctionWords`: many begin longer words ("not" + "ice", "par" + "fois").
    static let moreDanglingEnglish: Set<String> = [
        "not", "each", "every", "its", "their", "very", "were", "per", "via", "until", "unless", "whether", "although",
    ]
    static let moreDanglingGerman: Set<String> = [
        "zum", "zur", "vom", "beim", "ins", "oder", "jede", "jeden", "jedes", "einem", "während", "weil", "wenn", "ob",
        "als", "sobald", "bevor", "nachdem", "obwohl",
    ]
    static let moreDanglingFrench: Set<String> = [
        "concernant", "par", "chez", "vers", "sans", "selon", "ce", "cet", "cette", "ces", "mon", "ma", "mes", "ta",
        "tes", "sa", "ses", "notre", "votre", "nos", "vos", "ou", "chaque", "très", "lorsque", "puisque", "parce",
    ]

    /// English, German and French short function words: a chat reply is never glued to one of them ("for" +
    /// "getting", `CompletionEngine`).
    static let shortFunctionWords = danglingEnglish.union(danglingGerman).union(danglingFrench)

    private static let danglingByLanguage: [WritingLanguage: Set<String>] = [
        .english: danglingEnglish.union(moreDanglingEnglish),
        .german: danglingGerman.union(moreDanglingGerman),
        .french: danglingFrench.union(moreDanglingFrench),
        .italian: danglingItalian,
        .spanish: danglingSpanish,
    ]
    /// While the language is unknown: English, German and French. The Italian and Spanish lists wait for the language,
    /// because many of their words end a phrase in German or Swiss German ("bin gleich da", "frög mi", "ich gseh di").
    /// So do French words that end phrases elsewhere: Bernese "ou" ("mir göh ou"), "up to par", "ma", "ta".
    private static let danglingUnknownLanguage = danglingByLanguage[.english, default: []]
        .union(danglingByLanguage[.german, default: []])
        .union(danglingByLanguage[.french, default: []])
        .subtracting(["ou", "par", "ma", "ta"])

    static func danglingWords(for language: WritingLanguage?) -> Set<String> {
        guard let language else { return danglingUnknownLanguage }
        return danglingByLanguage[language, default: []]
    }

    /// Word 1 after one of these needs only `afterDanglingWord`. These are the lists that bar was tuned with; the
    /// longer lists above only trim, as lowering the bar after "not", "zum" or "per" is not measured. Italian and
    /// Spanish keep the English list here, as before.
    static func relaxingWords(for language: WritingLanguage?) -> Set<String> {
        switch language {
        case .english, .italian, .spanish: return danglingEnglish
        case .german: return danglingGerman
        case .french: return danglingFrench
        case nil: return shortFunctionWords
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
        /// Numbers (in digits or spelled out, "quatre", "fifth"), weekdays, months and times that appear nowhere in the
        /// typed text or the context.
        static let specifics = Rules(rawValue: 1 << 2)
        /// Capitalised words mid-sentence that are no known name (English, French or undetected text only).
        static let unknownNames = Rules(rawValue: 1 << 3)
        /// Loops and echoes of the typed text, and words made of one short piece repeated ("1111111", "hahaha").
        static let repetition = Rules(rawValue: 1 << 4)
        /// Words in a row copied from the context (`Thresholds.maxCopiedWords`).
        static let contextCopy = Rules(rawValue: 1 << 5)
        /// The writer's own name, except where they would write it themselves ("this is Alex", "Thanks, Alex").
        static let writerName = Rules(rawValue: 1 << 6)
        /// Letters outside the alphabets of the supported languages ("zięki") that the writer has not used.
        static let foreignLetters = Rules(rawValue: 1 << 7)
        /// The narrow form of `unknownNames`: in a list or notes (`readsAsList`), a word shaped like a first name
        /// right after "for", "with" or "to" ("pour", "avec", "à") that is no known name ("Buy a present for Sarah").
        /// English, French or undetected text only.
        static let namesInLists = Rules(rawValue: 1 << 8)

        static let all: Rules = [.markup, .emoji, .specifics, .unknownNames, .repetition, .contextCopy, .writerName, .foreignLetters,
                                 .namesInLists]
        /// What the app uses. `unknownNames` cut too many real words (job titles, "Hello", the writer's own name
        /// when none is set) for the made-up names it caught; the confidence rules already stop most of those.
        static let standard: Rules = [.markup, .emoji, .specifics, .repetition, .contextCopy, .writerName, .foreignLetters,
                                      .namesInLists]
    }

    enum Rule: String, Codable, Sendable {
        case markup, emoji, specifics, unknownName, repetition, contextCopy, writerName, foreignLetters, nameInList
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
    private let copiedWords: Int
    private let contextGrams: Set<String>
    /// Runs of `copiedNoteWords` words in a note that holds an example (`WritingInstructions`): the model should write
    /// like the example, not what it says. A note of one line is about the writer, so its words may come.
    private let noteGrams: Set<String>
    private static let copiedNoteWords = 4
    /// The first one, two and three words of each of them.
    private let noteStarts: Set<String>
    /// Runs of `copiedWords` words, like `contextGrams`.
    private let prefixGrams: Set<String>
    private let prefixGrams3: Set<String>
    private let checksNames: Bool
    /// The typed text reads as a list or notes (`readsAsList`).
    private let typesList: Bool
    /// The words typed on the caret's line, as written, without a list marker.
    private let caretLineWords: [String]
    /// Spelled-out numbers and ordinals of the text's language, with their value (`numberWords(for:)`).
    private let cardinals: [String: Int]
    private let ordinals: [String: Int]
    /// The values of the spelled-out numbers in the typed text and the context ("four" → "4"), so a number written
    /// there one way may be suggested the other way.
    private let evidenceNumberWordValues: Set<String>
    /// Months that are ordinary words elsewhere ("mayo" in English, "mai" in Italian) but months in this text's
    /// language, where they count in lower case too.
    private let monthsInAnyCase: Set<String>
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

    init(request: CompletionRequest, rules: Rules, copiedWords: Int = 4) {
        self.rules = rules
        self.copiedWords = copiedWords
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
        contextGrams = Self.grams(Self.words(context), length: copiedWords)
        // Phrase by phrase, so a greeting and a sign-off ("Hey Tom,", "All the best,⏎Sam") stay free to come.
        noteGrams = request.instructions.contains("\n")
            ? Set(request.instructions.split { $0.isNewline || ",.;:!?".contains($0) }
                .flatMap { Self.grams(Self.words(String($0)), length: Self.copiedNoteWords) })
            : []
        noteStarts = Set(noteGrams.flatMap { gram -> [String] in
            let words = gram.split(separator: " ")
            return (1..<Self.copiedNoteWords).map { words.prefix($0).joined(separator: " ") }
        })
        prefixGrams = Self.grams(typedWords, length: copiedWords)
        prefixGrams3 = Self.grams(Array(typedWords.suffix(40)), length: 3)
        checksNames = request.language == nil || request.language == .english || request.language == .french
        typesList = Self.readsAsList(tail)
        let caretLine = tail.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? ""
        caretLineWords = Self.dropListMarker(caretLine).split(whereSeparator: \.isWhitespace).map(String.init)
        let numberWords = Self.numberWords(for: request.language)
        cardinals = numberWords.cardinals
        ordinals = numberWords.ordinals
        evidenceNumberWordValues = Set((typedWords + Self.words(context)).compactMap { word in
            (numberWords.cardinals[word] ?? numberWords.ordinals[word]).map(String.init)
        })
        monthsInAnyCase = request.language.flatMap { Self.ambiguousMonths[$0] } ?? []
        let endsInWord = request.prefix.last.map(PromptBuilder.isWordCharacter) ?? false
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
            let madeUp = typedOn ? madeUpNumber(continuing: whole, generatedFrom: typedToken.count)
                : isMadeUpSpecific(word, normalized: norm, after: wordBefore(words, index: index, continuesTypedWord: continuesTypedWord))
            if madeUp { return Stop(rule: .specifics, beforeWord: index) }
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
        if rules.contains(.namesInLists), checksNames, typesList, !typedOn, !ownFact,
           isMadeUpNameInList(words, index: index, continuesTypedWord: continuesTypedWord, normalized: norm) {
            return Stop(rule: .nameInList, beforeWord: index)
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
        // Only the suggestion's own words count, and the whole phrase goes: its first words alone would be as wrong.
        let first = index + 1 - Self.copiedNoteWords
        if rules.contains(.contextCopy), !noteGrams.isEmpty, first >= 0,
           noteGrams.contains(words[first...index].map(Self.normalized).joined(separator: " ")) {
            return Stop(rule: .contextCopy, beforeWord: first)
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

    /// How many of the last words could be the start of a phrase copied from the user's note. They are held back until the
    /// next word tells, or they would stay on screen when the phrase is cut.
    func possibleNoteCopy(_ words: [String]) -> Int {
        guard rules.contains(.contextCopy), !noteStarts.isEmpty else { return 0 }
        let norms = words.suffix(Self.copiedNoteWords - 1).map(Self.normalized)
        return (1...max(1, norms.count)).reversed().first { noteStarts.contains(norms.suffix($0).joined(separator: " ")) } ?? 0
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

    /// `previous`: the word before, as it will read (`wordBefore`).
    private func isMadeUpSpecific(_ word: String, normalized norm: String, after previous: String?) -> Bool {
        // "4" is written where "four" is.
        if Self.numbers(in: word).contains(where: { !evidenceNumbers.contains($0.text) && !evidenceNumberWordValues.contains($0.text) }) {
            return true
        }
        // A spelled-out number counts as written only as a whole word ("often" holds no "ten"), or as digits.
        if let value = cardinals[norm] ?? ordinals[norm], !knownWords.contains(norm), !evidenceNumbers.contains(String(value)) {
            let loose = cardinals[norm] != nil && isLooseNumber(value, after: previous)
            if !loose { return true }
        }
        guard !norm.isEmpty, !evidence.contains(norm) else { return false }
        if Self.calendarWords.contains(norm) || monthsInAnyCase.contains(norm) { return true }
        // "May" and "March" are months only with a capital (and the ambiguous ones are left alone otherwise).
        if Self.capitalisedCalendarWords.contains(norm), word.first?.isUppercase == true { return true }
        let bare = word.trimmingCharacters(in: .punctuationCharacters)
        if ["AM", "PM", "a.m", "p.m", "A.M", "P.M"].contains(bare) { return true }
        return false
    }

    /// A spelled-out number that states no fact: "two" meaning both or a few ("the two of us", "tous les deux",
    /// "los dos", "a day or two", "ein oder zwei"), and counting ("one two three", "ein, zwei Tage").
    private func isLooseNumber(_ value: Int, after previous: String?) -> Bool {
        guard let previous else { return false }
        let before = Self.normalized(previous)
        if value == 2, Self.bothLeads.contains(before) || Self.orWords.contains(before) { return true }
        guard let previousValue = cardinals[before] ?? Self.oneWords[before] else { return false }
        return previousValue + 1 == value
    }

    /// The word before `words[index]` as it will read: the suggestion's word before it, the typed word that word 0
    /// finishes ("wit" + "h"), or the last word typed. Nil for word 0 when it finishes the typed word.
    private func wordBefore(_ words: [String], index: Int, continuesTypedWord: Bool) -> String? {
        if index == 0 { return continuesTypedWord ? nil : lastTypedWordAsWritten ?? typedToken }
        if index == 1, continuesTypedWord { return typedToken + words[0] }
        return words[index - 1]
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

    /// `words[index]` follows "for", "with" or "to" ("pour", "avec", "à") and reads as a first name: a capital and
    /// then only small letters, three or more ("Sarah", "Sarah's"), unknown to the typed text, the screen and the
    /// learned terms. Acronyms ("HR"), product-style names ("GitHub"), weekdays, months, holidays, languages, family
    /// words ("Mom"), teams ("Legal") and "Today" are left alone, and so is a line in Title Case ("Weekly Sync with
    /// Marketing"), where a capital says nothing.
    private func isMadeUpNameInList(_ words: [String], index: Int, continuesTypedWord: Bool, normalized norm: String) -> Bool {
        // The lead word is typed ("for " + "Sarah", "for" + " Sarah"), finished by word 0 ("fo" + "r Sarah") or
        // suggested ("for Sarah").
        guard let previous = wordBefore(words, index: index, continuesTypedWord: continuesTypedWord),
              previous.last?.isLetter == true, Self.nameLeads.contains(Self.normalized(previous)) else {
            return false
        }
        let word = words[index]
        let letters = word.filter(\.isLetter)
        guard word.first?.isLetter == true, letters.count >= 3, letters.first?.isUppercase == true,
              letters.dropFirst().allSatisfy(\.isLowercase) else { return false }
        let name = norm.hasSuffix("'s") ? String(norm.dropLast(2)) : norm
        // "Lena's birthday" on screen knows "Lena".
        if [name, norm, name + "'s"].contains(where: { knownWords.contains($0) }) { return false }
        if Self.calendarWords.contains(name) || Self.capitalisedCalendarWords.contains(name) { return false }
        if Self.ordinaryCapitalisedWords.contains(name) { return false }
        // The words of the line before the lead word: typed, then suggested (word 0 that finishes the typed word is
        // part of it).
        let suggested = words[..<index].dropFirst(continuesTypedWord ? 1 : 0)
        return !Self.readsAsTitle(Array((caretLineWords + suggested).dropLast()))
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
        var sequence = Array(prefixWords.suffix(copiedWords - 1))
        var norms = words[...index].map(Self.normalized).filter { !$0.isEmpty }
        if continuesTypedWord, !norms.isEmpty, !sequence.isEmpty {
            sequence[sequence.count - 1] += norms.removeFirst()
        }
        sequence += norms
        guard sequence.count >= copiedWords else { return false }
        let gram = sequence.suffix(copiedWords).joined(separator: " ")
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
        "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "lunedi", "martedi", "mercoledi", "giovedi", "venerdi",
        "sabato", "domenica",
        "gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre",
        "dicembre",
        "lunes", "martes", "miércoles", "miercoles", "jueves", "viernes", "sábado", "sabado", "domingo",
        "enero", "febrero", "abril", "junio", "julio", "septiembre", "setiembre", "octubre", "noviembre", "diciembre",
        "o'clock", "uhr",
    ]
    private static let capitalisedCalendarWords: Set<String> = ["may", "march", "mai", "mars", "mayo"]
    /// In their own language these are months in any case ("en mai", "en mayo"); elsewhere only with a capital.
    private static let ambiguousMonths: [WritingLanguage: Set<String>] = [.french: ["mai", "mars"], .spanish: ["mayo"]]

    /// Spelled-out numbers (cardinals) and ordinals by language, with their value. Left out: words that are just as
    /// often ordinary words, so a made-up number could not be told from them: articles and pronouns ("un", "une",
    /// "ein", "eine", "eins", "one", "uno"), "first" in every language, "second" where it is also an ordinary word
    /// ("a second", "secondo me", "un segundo"), "third" where it also means a third party ("third", "Dritte",
    /// "terzo", "terzi", "tercero"; French says "tiers", so "troisième" counts), "neuf" (new), "sept" ("Sept."),
    /// "cent" (English), "elf" (English, and a football team), "acht" ("Acht geben"), "due" (English), "sei" ("you
    /// are"), "otto" (a name), "once" (English), "quarto" and "cuarto" (a quarter, a room), and round numbers people
    /// use loosely ("a hundred percent", "mille mercis"). Kept: Italian "venti", far more often twenty than winds.
    private static let cardinals: [WritingLanguage: [String: Int]] = [
        .english: [
            "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
            "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
            "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
            "seventy": 70, "eighty": 80, "ninety": 90,
        ],
        .german: [
            "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "neun": 9, "zehn": 10, "zwölf": 12,
            "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18,
            "neunzehn": 19, "zwanzig": 20, "dreissig": 30, "dreißig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60,
            "siebzig": 70, "achtzig": 80, "neunzig": 90,
        ],
        .french: [
            "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "huit": 8, "dix": 10, "onze": 11, "douze": 12,
            "treize": 13, "quatorze": 14, "quinze": 15, "seize": 16, "vingt": 20, "trente": 30, "quarante": 40,
            "cinquante": 50, "soixante": 60,
        ],
        .italian: [
            "tre": 3, "quattro": 4, "cinque": 5, "sette": 7, "nove": 9, "dieci": 10, "undici": 11, "dodici": 12,
            "tredici": 13, "quattordici": 14, "quindici": 15, "sedici": 16, "diciassette": 17, "diciotto": 18,
            "diciannove": 19, "venti": 20, "trenta": 30, "quaranta": 40, "cinquanta": 50, "sessanta": 60,
            "settanta": 70, "ottanta": 80, "novanta": 90,
        ],
        .spanish: [
            "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10,
            "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "dieciséis": 16, "dieciseis": 16, "diecisiete": 17,
            "dieciocho": 18, "diecinueve": 19, "veinte": 20, "treinta": 30, "cuarenta": 40, "cincuenta": 50,
            "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90,
        ],
    ]
    private static let ordinals: [WritingLanguage: [String: Int]] = [
        .english: [
            "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "eleventh": 11,
            "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15, "sixteenth": 16, "seventeenth": 17,
            "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30,
        ],
        // "am fünften", "der zweite": every ending.
        .german: {
            let stems: [String: Int] = [
                "zweit": 2, "viert": 4, "fünft": 5, "sechst": 6, "siebt": 7, "neunt": 9, "zehnt": 10, "elft": 11,
                "zwölft": 12, "dreizehnt": 13, "vierzehnt": 14, "fünfzehnt": 15, "sechzehnt": 16, "siebzehnt": 17,
                "achtzehnt": 18, "neunzehnt": 19, "zwanzigst": 20, "dreissigst": 30, "dreißigst": 30,
            ]
            var words: [String: Int] = [:]
            for (stem, value) in stems {
                for ending in ["e", "en", "er", "es", "em"] { words[stem + ending] = value }
            }
            return words
        }(),
        .french: [
            "deuxième": 2, "troisième": 3, "quatrième": 4, "cinquième": 5, "sixième": 6, "septième": 7, "huitième": 8,
            "neuvième": 9, "dixième": 10, "onzième": 11, "douzième": 12, "treizième": 13, "quatorzième": 14,
            "quinzième": 15, "seizième": 16, "vingtième": 20, "trentième": 30,
        ],
        .italian: [
            "quinto": 5, "quinta": 5, "sesto": 6, "sesta": 6, "settimo": 7, "settima": 7, "ottavo": 8, "ottava": 8,
            "nono": 9, "nona": 9, "decimo": 10, "decima": 10,
        ],
        .spanish: [
            "quinto": 5, "quinta": 5, "sexto": 6, "sexta": 6, "séptimo": 7, "séptima": 7, "octavo": 8, "octava": 8,
            "noveno": 9, "novena": 9, "décimo": 10, "décima": 10,
        ],
    ]
    /// Only in their own language: "dos" (French: back), "tres" (French "très" typed without the accent), "ten"
    /// (Spanish: have), "quince" and "seize" (English words). While the language is unknown, every other number word
    /// counts.
    private static let numberWordsOfOneLanguage: Set<String> = ["dos", "tres", "ten", "quince", "seize"]
    private static let cardinalsUnknownLanguage = mergedForUnknownLanguage(cardinals)
    private static let ordinalsUnknownLanguage = mergedForUnknownLanguage(ordinals)

    private static func mergedForUnknownLanguage(_ byLanguage: [WritingLanguage: [String: Int]]) -> [String: Int] {
        byLanguage.values.reduce(into: [String: Int]()) { $0.merge($1) { first, _ in first } }
            .filter { !numberWordsOfOneLanguage.contains($0.key) }
    }

    static func numberWords(for language: WritingLanguage?) -> (cardinals: [String: Int], ordinals: [String: Int]) {
        guard let language else { return (cardinalsUnknownLanguage, ordinalsUnknownLanguage) }
        return (cardinals[language, default: [:]], ordinals[language, default: [:]])
    }

    /// Words for one, which are left out above, for counting ("one two three", "ein, zwei Tage").
    private static let oneWords: [String: Int] = ["one": 1, "un": 1, "une": 1, "ein": 1, "eins": 1, "uno": 1, "una": 1]
    /// "Two" after these means both ("the two of us", "tous les deux", "los dos").
    private static let bothLeads: Set<String> = ["the", "these", "those", "les", "ces", "los", "las", "die", "diese"]
    /// "Two" after these means a few ("a day or two", "un ou deux", "ein oder zwei", "uno o dos").
    private static let orWords: Set<String> = ["or", "ou", "oder", "o"]

    /// A name may follow these in a list ("Lunch with", "present for", "send to"; "avec", "pour", "à").
    private static let nameLeads: Set<String> = ["for", "with", "to", "pour", "avec", "à"]
    /// Capitalised after "for", "with" or "to", and no one's name: family, holidays, languages, teams and roles
    /// ("send it to Legal", "call with Client"), and days.
    private static let ordinaryCapitalisedWords: Set<String> = [
        "mom", "mum", "mommy", "mummy", "dad", "daddy", "mama", "mamma", "papa", "grandma", "grandpa", "granny",
        "grandad", "granddad", "nana", "maman", "mamie", "papi", "papy", "god",
        "christmas", "xmas", "easter", "halloween", "thanksgiving", "noël", "noel", "pâques", "paques",
        "english", "french", "german", "italian", "spanish", "swiss",
        "team", "client", "clients", "customer", "customers", "legal", "support", "sales", "marketing", "finance",
        "accounting", "engineering", "design", "product", "management", "operations", "security", "compliance",
        "procurement", "admin", "reception", "office", "staff", "boss", "manager", "board", "everyone", "everybody",
        "équipe", "direction", "comptabilité", "compta",
        "today", "tomorrow", "tonight", "yesterday", "aujourd'hui", "demain",
    ]

    private static let bullets: Set<Character> = ["-", "*", "•", "–", "·", "◦", "▪", "‣"]

    /// The text reads as a list or notes, where a name has nothing to go on: the caret's line is a list item
    /// (`isListItem`), or three lines or more and none reads as prose: none is longer than 60 characters, ends a
    /// sentence or ends in a comma ("Hi Tom,"). One or two short lines may be the start of a message ("Can you
    /// forward the invoice to"), so they are no list.
    static func readsAsList(_ text: String) -> Bool {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if let caretLine = lines.last, isListItem(caretLine) { return true }
        let filled = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard filled.count >= 3 else { return false }
        return filled.allSatisfy { line in
            guard line.count <= 60, line.last != "," else { return false }
            if let last = line.last, CaretPosition.sentenceEnders.contains(last) { return false }
            return !zip(line, line.dropFirst()).contains { CaretPosition.sentenceEnders.contains($0) && $1 == " " }
        }
    }

    /// Two or more words of four letters or more before the lead word, all of them capitalised: an event title or a
    /// heading ("Weekly Sync with", "Team Lunch at Mario's with").
    static func readsAsTitle(_ words: [String]) -> Bool {
        let long = words.filter { $0.filter(\.isLetter).count >= 4 }
        return long.count >= 2 && long.allSatisfy { $0.first(where: \.isLetter)?.isUppercase == true }
    }

    /// "- milk", "• milk", "* milk", "[ ] milk", "1. milk", "2) milk", "a) milk" (and "- [ ] milk", a bullet).
    static func isListItem(_ line: Substring) -> Bool { listItemText(line) != nil }

    /// The line without its list marker, or the line itself when it is no list item.
    private static func dropListMarker(_ line: Substring) -> Substring { listItemText(line) ?? line }

    /// What follows the list marker of a list item (`isListItem`); nil for any other line.
    private static func listItemText(_ line: Substring) -> Substring? {
        var item = line.drop(while: CaretPosition.isHorizontalSpace)
        guard let first = item.first else { return nil }
        if bullets.contains(first) {
            item = item.dropFirst()
        } else if first == "[" {
            guard item.count >= 3, item.dropFirst(2).first == "]" else { return nil }
            item = item.dropFirst(3)
        } else {
            let marker = item.prefix(while: \.isNumber)
            if !marker.isEmpty, marker.count <= 3, let mark = item.dropFirst(marker.count).first, mark == "." || mark == ")" {
                item = item.dropFirst(marker.count + 1)
            } else if first.isLetter, item.dropFirst().first == ")" {
                item = item.dropFirst(2)
            } else {
                return nil
            }
        }
        return item.first.map(CaretPosition.isHorizontalSpace) == true ? item : nil
    }

    /// Lower-case letters of English, German, French, Italian and Spanish.
    static let latinLetters: Set<Character> = Set("abcdefghijklmnopqrstuvwxyzàáâäæçèéêëìíîïñòóôöœùúûüÿß")
    /// After these the writer may well write their own name.
    private static let ownNameLeads: Set<String> = ["is", "am", "i'm", "im", "bin", "suis", "sono", "soy"]
    /// Sign-offs followed by a comma ("Thanks, Alex").
    static let signOffs: Set<String> = [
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
