import Foundation

/// Finds the likeliest next words in order, for the numbered choices under the caret.
///
/// Models predict word pieces, so the likeliest pieces are not yet the likeliest words ("some" may become "something").
/// This follows the likeliest path first and lists a word once the model would start the next one, so the words come
/// out in order of their probability. Words are only compared with each other, not with a limit that depends on how sure
/// a particular model tends to be; `maxNumberChance` is the exception.
struct WordChoiceSearch {
    /// One possible next token.
    struct Next {
        var token: Int32
        /// Empty for control tokens.
        var bytes: [UInt8]
        var probability: Float
        /// The model would end the text here.
        var endsText = false
    }

    static let maxWords = 5
    /// How many next tokens are looked at after each path.
    static let breadth = 12
    /// Bounds the work: each step is one model call.
    var maxSteps = 16
    /// A word this much less likely than the best one is not worth a place in the list.
    var minShareOfBest: Float = 0.02
    var maxWordLength = 20
    /// The words found have to be this likely together, or none is listed.
    var minChance: Float = 0
    /// Nothing is listed when a number is this likely to come next: its digit would take a row instead of being typed.
    var maxNumberChance = Self.numberChance

    /// Measured on 24 places before a number and 48 before a word that were not used to pick it. With the plain Gemma 4 E2B
    /// the list was gone at 20 of 23 numbers and lost at 7 of 48 words, with the chat model at 15 of 22 and 4 of 41. The aim
    /// (90 % gone, 5 % lost) is out of reach: many of the lost ones could go on with a number too ("He was born in").
    static let numberChance: Float = 0.25

    /// Chat models like to spell numbers out where people type digits ("Our daughter turned"). Without "one", which is also
    /// "a" in most languages, and without words that mean something else in another one ("once", "due", "sei", "neuf").
    private static let numberWords: Set<String> = [
        "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "fifteen", "twenty", "thirty",
        "forty", "fifty", "hundred", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf",
        "fünfzehn", "zwanzig", "dreissig", "dreißig", "vierzig", "fünfzig", "hundert", "deux", "trois", "quatre", "cinq", "sept",
        "huit", "dix", "onze", "douze", "quinze", "vingt", "trente", "tre", "quattro", "cinque", "sette", "otto", "nove", "dieci",
        "undici", "dodici", "quindici", "venti", "trenta", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve",
        "diez", "doce", "quince", "veinte", "treinta",
    ]

    private struct Path {
        var tokens: [Int32] = []
        var bytes: [UInt8] = []
        var healing: HealingConstraint
        var probability: Float = 1
        /// Set once the word is complete.
        var word: String?
        /// Only spaces so far (some models have a token for the space before a digit), so a number may still come.
        var isBlank = true
    }

    private enum Reading: Equatable {
        /// Nothing yet, or a word that may go on.
        case open
        /// A word with something after it.
        case word(String)
        case number
        case unusable
    }

    /// - Parameters:
    ///   - healing: text the model has to repeat first (`PromptBuilder.CompletionPrompt.healing`); not part of the words.
    ///   - next: the likeliest tokens after the prompt and the given tokens, only ones that agree with the constraint.
    /// - Returns: what would be inserted for each word, likeliest first: with a leading space when it starts a new word,
    ///   without one when it finishes the typed word.
    func words(healing: String, next: ([Int32], HealingConstraint) throws -> [Next]) rethrows -> [String] {
        let healingLength = healing.utf8.count
        var paths = [Path(healing: HealingConstraint(healing))]
        var found: [String] = []
        var seen = Set<String>()
        var best: Float?
        var chance: Float = 0
        var numberChance: Float = 0
        var steps = 0

        // A space that may lead to a number goes first, so the list is not full before the number is seen.
        while found.count < Self.maxWords,
              let index = paths.firstIndex(where: { $0.isBlank && numberChance + $0.probability >= maxNumberChance })
                ?? paths.indices.max(by: { paths[$0].probability < paths[$1].probability }) {
            let path = paths.remove(at: index)
            if let best, path.probability < best * minShareOfBest { break }
            if let word = path.word {
                if best == nil { best = path.probability }
                chance += path.probability
                if seen.insert(word.lowercased()).inserted { found.append(word) }
                continue
            }
            guard steps < maxSteps else { continue }
            steps += 1

            var finished: [String: Float] = [:]
            for candidate in try next(path.tokens, path.healing) {
                let probability = path.probability * candidate.probability
                if candidate.endsText {
                    if let word = Self.wholeWord(in: Self.text(path.bytes, after: healingLength)) {
                        finished[word, default: 0] += probability
                    }
                    continue
                }
                guard !candidate.bytes.isEmpty else { continue }
                var longer = path
                longer.tokens.append(candidate.token)
                longer.bytes += candidate.bytes
                longer.healing.consume(candidate.bytes)
                longer.probability = probability
                switch read(longer.bytes, healingLength: healingLength) {
                case .open:
                    longer.isBlank = Self.text(longer.bytes, after: healingLength).allSatisfy { $0 == " " }
                    paths.append(longer)
                case .word(let word): finished[word, default: 0] += probability
                case .number: numberChance += probability
                case .unusable: break
                }
            }
            for (word, probability) in finished {
                if Self.numberWords.contains(word.trimmingCharacters(in: .whitespaces).lowercased()) { numberChance += probability }
                paths.append(Path(healing: path.healing, probability: probability, word: word, isBlank: false))
            }
            if numberChance >= maxNumberChance { return [] }
        }
        return chance >= minChance ? found : []
    }

    private func read(_ bytes: [UInt8], healingLength: Int) -> Reading {
        // Wait for the rest of a character that is split over two tokens.
        guard bytes.count > healingLength, UTF8StreamDecoder.completePrefixLength(of: bytes) == bytes.count else { return .open }
        let text = Self.text(bytes, after: healingLength)
        let body = text.drop { $0 == " " }
        guard let first = body.first else { return .open }
        if first.isNumber { return .number }
        guard first.isLetter else { return .unusable }
        let word = body.prefix(while: Self.isWordCharacter)
        guard word.count <= maxWordLength else { return .unusable }
        if word.endIndex == body.endIndex { return .open }
        // "3rd", "h2o": a digit inside the word makes it no plain word.
        guard !body[word.endIndex].isNumber, let whole = Self.wholeWord(in: String(text[..<word.endIndex])) else { return .unusable }
        return .word(whole)
    }

    private static func text(_ bytes: [UInt8], after healingLength: Int) -> String {
        String(decoding: bytes.dropFirst(healingLength), as: UTF8.self)
    }

    /// `text` (a word, perhaps after a space) when it is a word that can stand on its own.
    private static func wholeWord(in text: String) -> String? {
        text.last?.isLetter == true ? text : nil
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character == "'" || character == "’" || character == "-"
    }
}
