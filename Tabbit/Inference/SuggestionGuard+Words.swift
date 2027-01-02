import Foundation

/// The word lists and text helpers behind the rules.
extension SuggestionGuard {
    // MARK: Helpers

    static let calendarWords: Set<String> = [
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
    static let capitalisedCalendarWords: Set<String> = ["may", "march", "mai", "mars", "mayo"]
    /// In their own language these are months in any case ("en mai", "en mayo"); elsewhere only with a capital.
    static let ambiguousMonths: [WritingLanguage: Set<String>] = [.french: ["mai", "mars"], .spanish: ["mayo"]]

    /// Spelled-out numbers (cardinals) and ordinals by language, with their value. Left out: words that are just as
    /// often ordinary words, so a made-up number could not be told from them: articles and pronouns ("un", "une",
    /// "ein", "eine", "eins", "one", "uno"), "first" in every language, "second" where it is also an ordinary word
    /// ("a second", "secondo me", "un segundo"), "third" where it also means a third party ("third", "Dritte",
    /// "terzo", "terzi", "tercero"; French says "tiers", so "troisième" counts), "neuf" (new), "sept" ("Sept."),
    /// "cent" (English), "elf" (English, and a football team), "acht" ("Acht geben"), "due" (English), "sei" ("you
    /// are"), "otto" (a name), "once" (English), "quarto" and "cuarto" (a quarter, a room), and round numbers people
    /// use loosely ("a hundred percent", "mille mercis"). Kept: Italian "venti", far more often twenty than winds.
    static let cardinals: [WritingLanguage: [String: Int]] = [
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
    static let ordinals: [WritingLanguage: [String: Int]] = [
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
    static let oneWords: [String: Int] = ["one": 1, "un": 1, "une": 1, "ein": 1, "eins": 1, "uno": 1, "una": 1]
    /// "Two" after these means both ("the two of us", "tous les deux", "los dos").
    static let bothLeads: Set<String> = ["the", "these", "those", "les", "ces", "los", "las", "die", "diese"]
    /// "Two" after these means a few ("a day or two", "un ou deux", "ein oder zwei", "uno o dos").
    static let orWords: Set<String> = ["or", "ou", "oder", "o"]

    /// A name may follow these in a list ("Lunch with", "present for", "send to"; "avec", "pour", "à").
    static let nameLeads: Set<String> = ["for", "with", "to", "pour", "avec", "à"]
    /// Capitalised after "for", "with" or "to", and no one's name: family, holidays, languages, teams and roles
    /// ("send it to Legal", "call with Client"), and days.
    static let ordinaryCapitalisedWords: Set<String> = [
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
    static func dropListMarker(_ line: Substring) -> Substring { listItemText(line) ?? line }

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
    static let ownNameLeads: Set<String> = ["is", "am", "i'm", "im", "bin", "suis", "sono", "soy"]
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
    static func numberSet(_ text: String) -> Set<String> {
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

    static func grams(_ words: [String], length: Int) -> Set<String> {
        guard words.count >= length else { return [] }
        return Set((0...(words.count - length)).map { words[$0..<($0 + length)].joined(separator: " ") })
    }

    static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<(start + needle.count)]) == needle {
            return true
        }
        return false
    }
}
