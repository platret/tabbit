import Foundation
import os

/// Sentences the user keeps typing ("Thanks for the quick reply.", "Let me know if that works.") and phrases
/// they added in Settings. Once one is learned, typing its start brings up the rest at once, without the model.
/// The model is not told about them: it would steer every text towards them (`PromptBuilder`).
///
/// A sentence is learned once the user has finished the same one three times. Sightings stay in memory for the
/// session and are never written anywhere; only learned phrases are stored, in `Preferences.learnedPhrases`.
/// Learning is opt-in (`Preferences.learnPhrases`); phrases already learned or added keep working while it is off.
@MainActor
final class PhraseStore {
    static let maximumPhrases = 200
    nonisolated static let defaultRequiredSightings = 3
    /// Bounds memory if someone writes many sentences without repeating them.
    private static let maximumTrackedSightings = 1_000

    /// What `add(_:)` did, so Settings can say so.
    enum AddOutcome: Equatable {
        /// One word: added to the learned words.
        case addedWord(String)
        /// Two or more words: added to the learned phrases.
        case addedPhrase(String)
        /// Already there (in any capitalisation); the stored spelling now matches the one just typed.
        case alreadyAdded
        case empty
        /// Longer than `PhraseRules.maximumLength` characters.
        case tooLong
    }

    private let preferences: Preferences
    private let requiredSightings: Int
    /// Normalised key → how often the user finished that sentence this session.
    private var sightings: [String: Int] = [:]
    /// Keys of phrases whose instant suggestion the user took back this session.
    private var suppressed: Set<String> = []
    private let logger = Logger(subsystem: Brand.bundleID, category: "Phrases")

    init(preferences: Preferences, requiredSightings: Int = defaultRequiredSightings) {
        self.preferences = preferences
        self.requiredSightings = max(1, requiredSightings)
    }

    /// Learned and added phrases, oldest first.
    var phrases: [String] { preferences.learnedPhrases }

    /// The words inside the phrases, once each, so the typo detector leaves them alone.
    var terms: [String] {
        var seen = Set<String>()
        var terms: [String] = []
        for phrase in phrases {
            for piece in phrase.split(whereSeparator: { !TypedWordTracker.isWordCharacter($0) }) {
                let word = piece.trimmingCharacters(in: ["'", "\u{2019}", "-"])
                if !word.isEmpty, seen.insert(word.lowercased()).inserted { terms.append(word) }
            }
        }
        return terms
    }

    func contains(_ phrase: String) -> Bool {
        index(ofKey: PhraseRules.key(for: phrase)) != nil
    }

    /// Call for every sentence or line the user finished in an eligible (non-secure, not blocked) field.
    func observe(sentence: String) {
        guard preferences.learnPhrases else {
            // Sightings from before the switch went off must not count once it is back on.
            forgetSightings()
            return
        }
        guard let phrase = PhraseRules.learnableForm(of: sentence) else { return }
        let key = PhraseRules.key(for: phrase)
        guard !key.isEmpty, !suppressed.contains(key) else { return }

        if let index = index(ofKey: key) {
            // Already learned: keep the way the user writes it now.
            if preferences.learnedPhrases[index] != phrase { preferences.learnedPhrases[index] = phrase }
            return
        }
        let count = sightings[key, default: 0] + 1
        guard count >= requiredSightings else {
            if sightings.count >= Self.maximumTrackedSightings { sightings.removeAll() }
            sightings[key] = count
            return
        }
        sightings[key] = nil
        learn(phrase)
    }

    /// Drops every sentence seen so far, e.g. when the user turns learning off: a sentence only counts towards
    /// being learned while they have it on.
    func forgetSightings() {
        sightings.removeAll()
    }

    /// The user took back an instant suggestion of this phrase: stop offering it (and learning it) this session.
    func suppress(_ phrase: String) {
        let key = PhraseRules.key(for: phrase)
        suppressed.insert(key)
        sightings[key] = nil
    }

    /// The rest of a phrase the text before the caret is heading into, or nil. See `PhraseMatcher`.
    func continuation(forPrefix prefix: String) -> PhraseMatch? {
        PhraseMatcher.match(prefix: prefix, phrases: phrases, excluding: suppressed)
    }

    /// Adds a word or phrase the user typed in Settings. See `add(_:to:)`.
    @discardableResult
    func add(_ text: String) -> AddOutcome {
        let outcome = Self.add(text, to: preferences)
        if case .addedPhrase(let phrase) = outcome {
            let key = PhraseRules.key(for: phrase)
            sightings[key] = nil
            suppressed.remove(key)
        }
        return outcome
    }

    func remove(_ phrase: String) {
        let key = PhraseRules.key(for: phrase)
        preferences.learnedPhrases.removeAll { PhraseRules.key(for: $0) == key }
        sightings[key] = nil
    }

    func clear() {
        preferences.learnedPhrases = []
        sightings.removeAll()
    }

    /// Routes text the user adds by hand: one word goes to the learned words (like a name Tabbit picked up),
    /// two or more go to the learned phrases. Trims and collapses whitespace, ignores empty text and text over
    /// `PhraseRules.maximumLength` characters, and never adds the same thing twice in different capitalisation.
    /// Unlike learning, nothing else is filtered out: the user asked for exactly this. A single word only loses
    /// the punctuation around it ("Priyanka," → "Priyanka"), so it matches the word the typo detector sees.
    @discardableResult
    static func add(_ text: String, to preferences: Preferences) -> AddOutcome {
        let text = PhraseRules.collapsingWhitespace(text)
        guard !text.isEmpty else { return .empty }
        guard text.count <= PhraseRules.maximumLength else { return .tooLong }

        if !text.contains(" ") {
            guard let word = PhraseRules.addableWord(text) else { return .empty }
            if let index = preferences.learnedWords.firstIndex(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
                if preferences.learnedWords[index] != word { preferences.learnedWords[index] = word }
                return .alreadyAdded
            }
            preferences.learnedWords = Self.appending(word, to: preferences.learnedWords, limit: VocabularyStore.maximumWords)
            return .addedWord(word)
        }

        let key = PhraseRules.key(for: text)
        // Like a single word, a phrase needs at least one letter or digit: "- -" or "* *" is not a phrase.
        guard key.contains(where: { $0.isLetter || $0.isNumber }) else { return .empty }
        if let index = preferences.learnedPhrases.firstIndex(where: { PhraseRules.key(for: $0) == key }) {
            if preferences.learnedPhrases[index] != text { preferences.learnedPhrases[index] = text }
            return .alreadyAdded
        }
        preferences.learnedPhrases = Self.appending(text, to: preferences.learnedPhrases, limit: maximumPhrases)
        return .addedPhrase(text)
    }

    private func index(ofKey key: String) -> Int? {
        preferences.learnedPhrases.firstIndex { PhraseRules.key(for: $0) == key }
    }

    private func learn(_ phrase: String) {
        preferences.learnedPhrases = Self.appending(phrase, to: preferences.learnedPhrases, limit: Self.maximumPhrases)
        logger.debug("Learned a new phrase (\(self.preferences.learnedPhrases.count) in total)")
    }

    /// Adds at the end and drops the oldest entries beyond `limit`.
    private static func appending(_ item: String, to list: [String], limit: Int) -> [String] {
        var list = list
        list.append(item)
        if list.count > limit { list.removeFirst(list.count - limit) }
        return list
    }
}

/// Which sentences are worth learning, and when two spellings are the same phrase.
enum PhraseRules {
    static let minimumWords = 3
    static let maximumWords = 12
    static let maximumLength = 80

    /// Characters that mean code, markup or a path rather than prose.
    private static let codeCharacters: Set<Character> = ["{", "}", "<", ">", "=", "_", "\\", "/", "|", "`", "@"]
    /// Ignored at the end when comparing, so "Sounds good to me." and "sounds good to me" are one phrase.
    private static let trailingPunctuation: Set<Character> = [".", "!", "?", "\u{2026}", ",", ";", ":"]

    /// The phrase as it would be stored (whitespace collapsed, the user's own spelling), or nil when the
    /// sentence is too short or long, or looks like a link, an address, a number or code.
    static func learnableForm(of sentence: String) -> String? {
        let text = collapsingWhitespace(sentence)
        guard !text.isEmpty, text.count <= maximumLength else { return nil }
        let words = text.split(separator: " ")
        guard (minimumWords...maximumWords).contains(words.count),
              words.filter({ $0.contains(where: \.isLetter) }).count >= minimumWords else { return nil }

        let lowercased = text.lowercased()
        if lowercased.contains("http") || lowercased.contains("www.") || lowercased.contains("://") { return nil }
        if text.contains(where: codeCharacters.contains) { return nil }

        let digits = text.filter(\.isNumber).count
        let letters = text.filter(\.isLetter).count
        if digits > 4 || digits * 3 > letters { return nil }

        if words.contains(where: { TextRules.endsInLinkOrAddress(String($0)) || looksLikeDomainOrFile($0) }) { return nil }
        return text
    }

    /// What two spellings of the same phrase have in common: case, smart quotes, runs of whitespace and
    /// closing punctuation do not count.
    static func key(for phrase: String) -> String {
        var key = TextRules.normalized(collapsingWhitespace(phrase)).lowercased()
        while let last = key.last, trailingPunctuation.contains(last) || last.isWhitespace {
            key.removeLast()
        }
        return key
    }

    /// A single word typed in Settings without the quotes, brackets and sentence punctuation around it, or nil
    /// when no letter or digit is left ("...", "-"). Dots inside a word stay ("tabbit.app", "e.g."); a lone
    /// closing dot goes ("Inc." → "Inc"), because the typo detector compares the word without it.
    static func addableWord(_ text: String) -> String? {
        var word = Substring(text)
        while let first = word.first, leadingWordMarks.contains(first) { word.removeFirst() }
        while let last = word.last,
              trailingWordMarks.contains(last) || (last == "." && !word.dropLast().contains(".")) {
            word.removeLast()
        }
        guard word.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return String(word)
    }

    private static let leadingWordMarks: Set<Character> = ["\"", "'", "(", "[", "\u{201C}", "\u{2018}", "\u{00AB}", "\u{00BF}", "\u{00A1}"]
    private static let trailingWordMarks: Set<Character> = [",", ";", ":", "!", "?", "\u{2026}", "\"", ")", "]", "\u{201D}", "\u{00BB}"]

    /// Trims and turns every run of whitespace (line breaks too) into one space.
    static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "example.com", "notes.txt": a dot with letters on both sides and two or more letters after it.
    /// "e.g." and "a.m." are fine.
    private static func looksLikeDomainOrFile(_ word: Substring) -> Bool {
        let characters = Array(word)
        for index in characters.indices.dropFirst().dropLast() where characters[index] == "." {
            guard characters[index - 1].isLetter || characters[index - 1].isNumber else { continue }
            let after = characters[(index + 1)...].prefix { $0.isLetter }
            if after.count >= 2 { return true }
        }
        return false
    }
}

/// The rest of a learned phrase, offered as a suggestion.
struct PhraseMatch: Equatable {
    /// The learned phrase, as stored.
    var phrase: String
    /// What follows the typed part, in the phrase's own spelling. Starts mid-word when the user is in the middle
    /// of a word ("…the qu" → "ick reply."), with a space when they stopped at a word's end ("…the" → " quick reply.").
    var rest: String
}

/// Finds the learned phrase the user is typing.
///
/// Only the current sentence (or line) counts. The typed text has to end with the start of a phrase, beginning
/// at a word boundary and compared without regard to case, smart quotes or repeated spaces. The start has to
/// cover at least two whole words or eight characters, so a single short word never pulls up a phrase. The
/// longest match wins; between equally long ones, the phrase learned last.
enum PhraseMatcher {
    static let minimumMatchedWords = 2
    static let minimumMatchedCharacters = 8

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "\u{2026}"]
    private static let closingMarks: Set<Character> = ["\"", "'", ")", "]", "\u{201D}", "\u{2019}", "\u{00BB}"]
    private static let openingMarks: Set<String> = ["(", "[", "\"", "'", "\u{00AB}", "\u{00BF}", "\u{00A1}", "\u{2014}", "\u{2013}"]

    /// One character of folded text: `key` for comparing, `original` for showing.
    private struct Folded {
        var key: String
        var original: Character
    }

    static func match(prefix: String, phrases: [String], excluding excluded: Set<String> = []) -> PhraseMatch? {
        let (sentence, startsAtSentence) = currentSentence(of: prefix)
        let typed = fold(sentence)
        guard !typed.isEmpty else { return nil }

        var best: (match: PhraseMatch, length: Int)?
        for phrase in phrases.reversed() where !excluded.contains(PhraseRules.key(for: phrase)) {
            let folded = fold(Substring(phrase))
            guard folded.count > 1 else { continue }
            // The typed part must leave something to come.
            let lowest = max(0, typed.count - (folded.count - 1))
            for start in lowest..<typed.count {
                let length = typed.count - start
                if let best, length <= best.length { break }
                guard isWordStart(typed, at: start, startsAtSentence: startsAtSentence),
                      (0..<length).allSatisfy({ typed[start + $0].key == folded[$0].key }),
                      coversEnough(folded, length: length) else { continue }
                let rest = String(folded[length...].map(\.original))
                guard rest.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                best = (PhraseMatch(phrase: phrase, rest: rest), length)
                break
            }
        }
        return best?.match
    }

    /// The end of `prefix` after the last line break or finished sentence, and whether that is where the
    /// sentence really starts (false when only its tail was looked at).
    static func currentSentence(of prefix: String) -> (text: Substring, startsAtSentence: Bool) {
        // Phrases are short; a generous tail is plenty and keeps long documents cheap.
        let window = prefix.suffix(PhraseRules.maximumLength * 4)
        var start = window.startIndex
        var startsAtSentence = window.count == prefix.count
        var lastMeaningful: Character?
        for index in window.indices {
            let character = window[index]
            if character.isNewline || (character.isWhitespace && lastMeaningful.map(sentenceEnds.contains) == true) {
                start = window.index(after: index)
                startsAtSentence = true
            }
            if !closingMarks.contains(character) { lastMeaningful = character }
        }
        return (window[start...], startsAtSentence)
    }

    /// Lowercased, smart quotes and no-break spaces folded, whitespace runs turned into one space, leading
    /// whitespace dropped. One entry per character of the shown text, so a match length maps straight back.
    private static func fold(_ text: Substring) -> [Folded] {
        var folded: [Folded] = []
        folded.reserveCapacity(text.count)
        for character in text {
            if character.isWhitespace {
                if let last = folded.last, last.key != " " { folded.append(Folded(key: " ", original: " ")) }
            } else {
                folded.append(Folded(key: TextRules.normalized(String(character)).lowercased(), original: character))
            }
        }
        return folded
    }

    private static func isWordStart(_ typed: [Folded], at index: Int, startsAtSentence: Bool) -> Bool {
        guard typed[index].key != " " else { return false }
        if index == 0 { return startsAtSentence }
        let before = typed[index - 1].key
        return before == " " || openingMarks.contains(before)
    }

    /// At least two whole words, or at least eight characters, of the phrase are already typed.
    private static func coversEnough(_ phrase: [Folded], length: Int) -> Bool {
        if length >= minimumMatchedCharacters { return true }
        let typed = phrase[..<length]
        // A word followed by a comma ("Hi Sam" of "Hi Sam, how are you?") is a whole word.
        let endsInsideWord = length < phrase.count && TypedWordTracker.isWordCharacter(phrase[length].original)
            && TypedWordTracker.isWordCharacter(phrase[length - 1].original)
        let words = typed.split { $0.key == " " }.count - (endsInsideWord ? 1 : 0)
        return words >= minimumMatchedWords
    }
}
