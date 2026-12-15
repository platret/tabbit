import Foundation

/// A just-finished word that may be checked for a typo.
struct TypoCandidate: Equatable {
    var word: String
    /// What ended the word: a space, a punctuation mark, or a mark followed by a space.
    var separator: String
    /// The word opens a sentence, so a capital letter does not make it a name.
    var isSentenceStart: Bool
}

/// When to look for a typo, and which words to leave alone.
///
/// Trigger: the user has just finished a word by typing a space or a punctuation mark, and the caret sits
/// right after that separator. Checking only finished words avoids "fixing" a word that is still being typed.
/// The fix replaces the word *and* its separator, so `TypoFix.original` is e.g. `"teh "` and the correction `"the "`.
enum TypoTrigger {
    static let minimumWordLength = 3
    private static let closingMarks: Set<Character> = [",", ".", "!", "?", ";", ":"]
    private static let openingMarks: Set<Character> = ["(", "[", "{", "\"", "'", "\u{201C}", "\u{2018}", "\u{00AB}", "\u{00BF}", "\u{00A1}", "\u{2014}", "\u{2013}"]
    private static let sentenceEnds: Set<Character> = [".", "!", "?"]

    static func candidate(prefix: String, suffix: String) -> TypoCandidate? {
        if let next = suffix.first, next.isLetter || next.isNumber { return nil }

        var end = prefix.endIndex
        var separator = ""
        if end > prefix.startIndex, prefix[prefix.index(before: end)] == " " {
            end = prefix.index(before: end)
            separator = " "
        }
        if end > prefix.startIndex, closingMarks.contains(prefix[prefix.index(before: end)]) {
            end = prefix.index(before: end)
            separator = String(prefix[end]) + separator
        }
        guard !separator.isEmpty else { return nil }

        var start = end
        while start > prefix.startIndex, TypedWordTracker.isWordCharacter(prefix[prefix.index(before: start)]) {
            start = prefix.index(before: start)
        }
        let word = prefix[start..<end]
        guard let first = word.first, let last = word.last, first.isLetter, last.isLetter,
              !word.contains(where: \.isNumber) else { return nil }

        // Anything glued to the word (a dot, slash, underscore, @, a digit) means a URL, path or code: leave it alone.
        if start > prefix.startIndex {
            let before = prefix[prefix.index(before: start)]
            guard before.isWhitespace || openingMarks.contains(before) else { return nil }
        }
        return TypoCandidate(word: String(word), separator: separator, isSentenceStart: isSentenceStart(prefix[..<start]))
    }

    /// Whether a word is plain lowercase prose (or a capitalised sentence opener) worth spell-checking.
    /// Names, acronyms and camelCase product names are never "fixed".
    static func shouldCheck(_ candidate: TypoCandidate) -> Bool {
        let word = candidate.word
        guard word.count >= minimumWordLength else { return false }
        let tail = word.dropFirst()
        if tail.contains(where: \.isUppercase) { return false }
        if word.first?.isUppercase == true, !candidate.isSentenceStart { return false }
        return true
    }

    private static func isSentenceStart(_ textBefore: Substring) -> Bool {
        for character in textBefore.reversed() {
            if character.isNewline { return true }
            if character.isWhitespace || openingMarks.contains(character) { continue }
            return sentenceEnds.contains(character)
        }
        return true
    }
}

struct TypoMatch: Equatable {
    var fix: TypoFix
    /// The misspelled word without its separator.
    var word: String
}

/// Finds a misspelled word right before the caret and proposes the spell checker's best guess.
@MainActor
final class TypoDetector {
    /// Also checks that a suggestion finishes the typed word into a real one (`CompletionEngine`).
    let spellChecker: SpellChecking
    /// How much text before the word is used to tell the language.
    private let languageSampleLength = 300

    init(spellChecker: SpellChecking) {
        self.spellChecker = spellChecker
    }

    /// - Parameters:
    ///   - vocabulary: learned and added words, plus the words inside learned phrases; never corrected.
    ///   - declined: lower-cased words whose fix the user already dismissed this session.
    ///   - language: the language detected before the caret (`LanguageDetector`); nil lets the spell checker tell.
    ///   - swissSpelling: ss is right where German elsewhere writes ß, so a word with ss is never "fixed" to ß
    ///     and no fix brings a ß in.
    func fix(prefix: String, suffix: String, vocabulary: [String], declined: Set<String>,
             language detected: WritingLanguage? = nil, swissSpelling: Bool = false) -> TypoMatch? {
        guard let candidate = TypoTrigger.candidate(prefix: prefix, suffix: suffix),
              TypoTrigger.shouldCheck(candidate) else { return nil }
        let word = candidate.word
        guard !BrandWord.isBrandName(word), !declined.contains(word.lowercased()),
              !vocabulary.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) else { return nil }

        let language = Self.spellingLanguage(for: detected, preferred: spellChecker.preferredLanguages)
            ?? spellChecker.language(of: String(prefix.suffix(languageSampleLength)))
        guard !spellChecker.isKnownWord(word, language: language) else { return nil }
        // "Strasse" is right in Switzerland when the dictionary knows "Straße".
        if swissSpelling, SwissSpelling.eszettVariants(of: word).contains(where: {
            spellChecker.isKnownWord($0, language: language)
        }) { return nil }

        let limit = word.count <= 4 ? 1 : 2
        guard let guess = spellChecker.guesses(for: word, language: language).first(where: { guess in
            guess.lowercased() != word.lowercased()
                && EditDistance.optimalAlignment(guess.lowercased(), word.lowercased()) <= limit
                && !(swissSpelling && Self.bringsInEszett(guess, for: word))
        }) else { return nil }

        let corrected = Self.matchingCase(of: word, applied: guess)
        let fix = TypoFix(original: word + candidate.separator, corrected: corrected + candidate.separator)
        return TypoMatch(fix: fix, word: word)
    }

    /// The user's own spelling language for the detected language: "en" becomes "en_GB" for someone who spells
    /// the British way, so "colour" is never "fixed" to "color". Nil when nothing was detected or the detected
    /// language is not one of the user's spelling languages; the spell checker then tells from the text.
    static func spellingLanguage(for detected: WritingLanguage?, preferred: [String]) -> String? {
        guard let detected else { return nil }
        return preferred.first { SpellingLanguage.base(of: $0) == detected.spellCheckerLanguage }
    }

    /// With Swiss spelling, a guess that writes ß (or only swaps ss for ß) is never offered.
    private static func bringsInEszett(_ guess: String, for word: String) -> Bool {
        guess.contains(where: { $0 == "ß" || $0 == "ẞ" }) || SwissSpelling.isEszettVariant(word, of: guess)
    }

    /// Carries a leading capital over from what the user typed ("Teh" → "The").
    static func matchingCase(of original: String, applied correction: String) -> String {
        guard original.first?.isUppercase == true, let first = correction.first else { return correction }
        return first.uppercased() + correction.dropFirst()
    }
}

enum EditDistance {
    /// Levenshtein distance that also counts swapping two neighbouring letters as one edit ("teh" → "the" is 1).
    static func optimalAlignment(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var distances = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { distances[i][0] = i }
        for j in 0...b.count { distances[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var best = min(distances[i - 1][j] + 1, distances[i][j - 1] + 1, distances[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    best = min(best, distances[i - 2][j - 2] + 1)
                }
                distances[i][j] = best
            }
        }
        return distances[a.count][b.count]
    }
}
