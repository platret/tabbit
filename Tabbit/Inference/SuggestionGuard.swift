import Foundation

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
    let cardinals: [String: Int]
    let ordinals: [String: Int]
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
}
