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
