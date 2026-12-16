import Foundation

/// A form field holding the start of a value.
enum AboutMeFill {
    /// What is left of `value` for a field holding `before` with the caret at its end: all of it when `before` is
    /// empty, the rest when `before` is a start of it (characters compared after `TextRules.normalized` and
    /// lower-casing, one by one), nil when anything is after the caret (`after` not empty), when the field holds
    /// something else, or when it already holds all of it.
    static func rest(of value: String, before: String, after: String) -> String? {
        guard after.isEmpty, !value.isEmpty else { return nil }
        guard let count = AboutMeText.matchedStart(of: value, typed: before), count < value.count else { return nil }
        return String(value.dropFirst(count))
    }
}

/// Comparing what is typed with a stored value: one character at a time, smart quotes and no-break spaces as typed
/// on a keyboard, case ignored, accents kept ("Zur" is no start of "Zürich").
enum AboutMeText {
    /// The number of characters of `value` that `typed` covers when it is a start of it; nil when it is not.
    static func matchedStart(of value: String, typed: String) -> Int? {
        guard typed.count <= value.count else { return nil }
        for (typedCharacter, valueCharacter) in zip(typed, value) where key(typedCharacter) != key(valueCharacter) {
            return nil
        }
        return typed.count
    }

    static func key(_ character: Character) -> String {
        TextRules.normalized(String(character)).lowercased()
    }
}

struct AboutMeMatch: Equatable {
    var kind: FieldKind
    /// Goes right after the caret; starts with a space when the cue ended without one.
    var rest: String
}

/// Free text: a cue at the end of the text ("my email is", "Tel.:"), or the start of the email, website or phone
/// number. No model is involved; the name is offered only after a name cue.
enum AboutMeMatcher {
    struct Cue: Equatable {
        /// Folded (lower case, no accents, straight apostrophes, "x :" written "x:").
        var text: String
        /// The first of these with a value wins ("reach me at": the email, else the phone number).
        var kinds: [FieldKind]

        var endsWithColon: Bool { text.hasSuffix(":") }
    }

    /// The most characters of the current line looked at.
    static let lineWindow = 200
    /// The fewest characters of an email, or of a website's host (after any "https://" and "www."), typed before the
    /// rest is offered without a cue.
    static let minimumEmailStart = 3
    static let minimumWebsiteStart = 3
    /// The fewest digits of a phone number typed before the rest is offered without a cue: past the country and area
    /// code ("+41 79" is every Swiss mobile number), and at least half of the stored number.
    static let minimumPhoneDigits = 6

    // MARK: Matching

    /// `isKnownWord`: a dictionary word in the user's languages (the engine passes its spell checker).
    static func match(prefix: String, facts: AboutMeFacts, isKnownWord: (String) -> Bool) -> AboutMeMatch? {
        guard facts.hasAny else { return nil }
        let line = Array(currentLine(of: prefix))
        guard !line.isEmpty else { return nil }
        if let match = cueMatch(line: line, facts: facts) { return match }
        return prefixMatch(line: line, facts: facts, isKnownWord: isKnownWord)
    }

    /// The text after the last line break, at most `lineWindow` characters.
    static func currentLine(of prefix: String) -> Substring {
        let window = prefix.suffix(lineWindow)
        guard let newline = window.lastIndex(where: \.isNewline) else { return window }
        return window[window.index(after: newline)...]
    }

    /// One folded character and the index of the typed character it came from.
    private struct Folded {
        var key: Character
        var origin: Int
    }

    /// Lower case, no accents, smart quotes straight, whitespace runs as one space (none at the start), and a space
    /// right before ":" dropped (French "Tél. :"). "ß" folds to "ss".
    private static func fold(_ line: [Character]) -> [Folded] {
        var folded: [Folded] = []
        folded.reserveCapacity(line.count)
        for (index, character) in line.enumerated() {
            if character.isWhitespace {
                if let last = folded.last, last.key != " " { folded.append(Folded(key: " ", origin: index)) }
                continue
            }
            if character == ":", folded.last?.key == " " { folded.removeLast() }
            let text = TextRules.normalized(String(character))
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .lowercased()
            for key in text { folded.append(Folded(key: key, origin: index)) }
        }
        return folded
    }

    private struct CueHit {
        var cue: Cue
        /// Index in the folded line where the cue ends.
        var end: Int
    }

    private static func cueMatch(line: [Character], facts: AboutMeFacts) -> AboutMeMatch? {
        let folded = fold(line)
        let keys = folded.map(\.key)
        var best: CueHit?
        for cue in cuesByCharacters {
            guard let end = lastCueEnd(cue, in: keys) else { continue }
            // The cue closest to the caret wins; at the same place, the longest ("e-mail-adresse:" over "adresse:").
            if let current = best, current.end > end || (current.end == end && current.cue.text.count >= cue.text.count) {
                continue
            }
            best = CueHit(cue: cue, end: end)
        }
        guard let hit = best else { return nil }

        // What follows the cue: nothing, one space, or a space and the start of the value (colon cues: also the start
        // right after the colon).
        let typed: String
        let needsSpace: Bool
        if hit.end == keys.count {
            typed = ""
            needsSpace = true
        } else if keys[hit.end] == " " {
            typed = hit.end + 1 < folded.count ? String(line[folded[hit.end + 1].origin...]) : ""
            needsSpace = false
        } else if hit.cue.endsWithColon {
            typed = String(line[folded[hit.end].origin...])
            needsSpace = false
        } else {
            return nil
        }
        guard !typed.contains(where: \.isNewline) else { return nil }

        for kind in hit.cue.kinds {
            guard let value = facts.value(for: kind) else { continue }
            guard let count = AboutMeText.matchedStart(of: value, typed: typed), count < value.count else { continue }
            let rest = String(value.dropFirst(count))
            return AboutMeMatch(kind: kind, rest: needsSpace ? " " + rest : rest)
        }
        return nil
    }

    /// Where the last occurrence of `cue` that starts a word ends, when only a space and typed text may follow it
    /// ("my email isn't" is no cue). A label cue ("Name:", "Email:") also has to start the line or follow punctuation
    /// ("- Email:", "Alex, Email:"): "File name:" or "Project name:" is not about the user.
    private static func lastCueEnd(_ cue: Cue, in keys: [Character]) -> Int? {
        let pattern = Array(cue.text)
        guard keys.count >= pattern.count else { return nil }
        for start in stride(from: keys.count - pattern.count, through: 0, by: -1) {
            guard keys[start..<(start + pattern.count)].elementsEqual(pattern),
                  start == 0 || !isWordCharacter(keys[start - 1]) else { continue }
            if cue.endsWithColon, let previous = keys[..<start].last(where: { $0 != " " }), isWordCharacter(previous) {
                return nil
            }
            let end = start + pattern.count
            return end == keys.count || keys[end] == " " || cue.endsWithColon ? end : nil
        }
        return nil
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    // MARK: Prefixes

    private static let openingMarks: Set<Character> = ["(", "[", "\"", "'", "\u{00AB}", "\u{201C}", "\u{2018}"]
    private static let phoneCharacters: Set<Character> = Set("+0123456789 ()-/.")

    private static func prefixMatch(line: [Character], facts: AboutMeFacts, isKnownWord: (String) -> Bool) -> AboutMeMatch? {
        guard line.last.map({ !$0.isWhitespace }) == true else { return nil }
        let rawToken = line.reversed().prefix { !$0.isWhitespace }.reversed()
        let token = String(rawToken.drop(while: openingMarks.contains))

        let email = emailRest(token: token, facts: facts, isKnownWord: isKnownWord)
        let website = websiteRest(token: token, facts: facts, isKnownWord: isKnownWord)
        if email != nil, website != nil, token.allSatisfy(\.isLetter) { return nil }
        if let email { return AboutMeMatch(kind: .email, rest: email) }
        if let website { return AboutMeMatch(kind: .website, rest: website) }
        if let phone = phoneRest(line: line, facts: facts) { return AboutMeMatch(kind: .phone, rest: phone) }
        return nil
    }

    /// Marks that tell an address part anywhere in the word ("info@", "alex_", "alex79").
    private static let strongEmailMarks: Set<Character> = ["@", "_"]
    /// Marks that tell one only with more after them: "Alex." ends a sentence, "alex.m" is an address.
    private static let innerEmailMarks: Set<Character> = [".", "-", "+"]
    /// Punctuation that may end a sentence right after a word.
    private static let sentencePunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "\"", "'",
                                                               "\u{201D}", "\u{2019}", "\u{00BB}"]

    /// "alex.m" → "uster@example.com". At least three characters, and either a mark or digit in them, or four
    /// letters that are no dictionary word and no word of the user's name. A full stop at the end is no mark: "See
    /// you soon, Alex." is the name ending a sentence.
    private static func emailRest(token: String, facts: AboutMeFacts, isKnownWord: (String) -> Bool) -> String? {
        guard let email = facts.value(for: .email), token.count >= minimumEmailStart,
              let count = AboutMeText.matchedStart(of: email, typed: token), count < email.count else { return nil }
        let word = String(token.reversed().drop(while: sentencePunctuation.contains).reversed())
        let hasMark = token.contains { strongEmailMarks.contains($0) || $0.isNumber }
            || word.dropLast().contains(where: innerEmailMarks.contains)
        guard hasMark || isUnusualWord(word, facts: facts, isKnownWord: isKnownWord) else { return nil }
        return String(email.dropFirst(count))
    }

    /// Four letters or more that are no dictionary word and no word of the user's name ("alexmu").
    private static func isUnusualWord(_ word: String, facts: AboutMeFacts, isKnownWord: (String) -> Bool) -> Bool {
        word.count >= 4 && word.allSatisfy(\.isLetter) && !isKnownWord(word) && !facts.nameWords.contains(word.lowercased())
    }

    /// "www.alexm" → "uster.ch", also when the website is stored with "https://". After any "https://" and "www."
    /// typed, at least three characters of the host, and either that scheme or "www." or a dot inside them. A bare
    /// "https://" or "www." is any link; "Alex." ending a sentence is the name, as for the email.
    private static func websiteRest(token: String, facts: AboutMeFacts, isKnownWord: (String) -> Bool) -> String? {
        guard let website = facts.value(for: .website) else { return nil }
        var host = Substring(token.lowercased())
        var typedPrefix = false
        if let scheme = ["https://", "http://"].first(where: { host.hasPrefix($0) }) {
            host = host.dropFirst(scheme.count)
            typedPrefix = true
        }
        if host.hasPrefix("www.") {
            host = host.dropFirst(4)
            typedPrefix = true
        }
        let word = String(host.reversed().drop(while: sentencePunctuation.contains).reversed())
        guard word.count >= minimumWebsiteStart else { return nil }
        if !typedPrefix {
            guard word.contains(".") || (host.last == "." && isUnusualWord(word, facts: facts, isKnownWord: isKnownWord))
            else { return nil }
        }
        for candidate in websiteCandidates(website) {
            if let count = AboutMeText.matchedStart(of: candidate, typed: token), count < candidate.count {
                return String(candidate.dropFirst(count))
            }
        }
        return nil
    }

    /// The website as stored, without "https://" or "http://", and without "www." too.
    private static func websiteCandidates(_ website: String) -> [String] {
        var candidates = [website]
        var bare = website
        for scheme in ["https://", "http://"] where bare.lowercased().hasPrefix(scheme) {
            bare = String(bare.dropFirst(scheme.count))
            candidates.append(bare)
        }
        if bare.lowercased().hasPrefix("www.") { candidates.append(String(bare.dropFirst(4))) }
        return candidates
    }

    /// "+41 79 12" → "3 45 67", "+417912" → "34567": the run of phone characters at the end of the line, starting a
    /// word with "+", "(" or a digit, with at least six digits and half of the stored ones.
    private static func phoneRest(line: [Character], facts: AboutMeFacts) -> String? {
        guard let phone = facts.value(for: .phone) else { return nil }
        let run = line.reversed().prefix(while: phoneCharacters.contains).reversed()
        let token = Array(run.drop(while: { $0 == " " }))
        let typedDigits = token.filter(\.isNumber).count
        guard let first = token.first, first == "+" || first == "(" || first.isNumber,
              typedDigits >= minimumPhoneDigits, 2 * typedDigits >= phone.filter(\.isNumber).count else { return nil }
        // The run has to start a word: at the line start or after a space (dropped above).
        let startIndex = line.count - token.count
        guard startIndex == 0 || line[startIndex - 1].isWhitespace else { return nil }
        let typed = String(token)
        for candidate in [phone, phone.filter { $0 != " " }] {
            if let count = AboutMeText.matchedStart(of: candidate, typed: typed), count < candidate.count {
                return String(candidate.dropFirst(count))
            }
        }
        return nil
    }

    // MARK: Cues

    static let cues: [Cue] = {
        var list: [Cue] = []
        func add(_ kinds: [FieldKind], _ texts: [String]) {
            for text in texts { list.append(Cue(text: text, kinds: kinds)) }
        }
        add([.email], [
            // English
            "my email is", "my e-mail is", "my email address is", "my e-mail address is", "email me at",
            "e-mail me at", "write to me at", "email:", "e-mail:", "mail:", "email address:", "e-mail address:",
            // German
            "meine e-mail ist", "meine email ist", "meine e-mail-adresse ist", "meine e-mail adresse ist",
            "meine emailadresse ist", "meine mailadresse ist", "meine mail ist", "schreib mir an",
            "schreiben sie mir an", "e-mail-adresse:", "mailadresse:",
            // French
            "mon adresse e-mail est", "mon adresse email est", "mon adresse mail est", "mon e-mail est",
            "mon email est", "mon mail est", "mon courriel est", "ecrivez-moi a", "courriel:", "adresse e-mail:",
            "adresse email:",
            // Italian
            "la mia email e", "la mia e-mail e", "la mia mail e", "il mio indirizzo email e",
            "il mio indirizzo e-mail e", "il mio indirizzo di posta elettronica e", "scrivimi a", "indirizzo email:",
            // Spanish
            "mi correo es", "mi correo electronico es", "mi email es", "mi e-mail es", "mi mail es", "escribeme a",
            "correo:", "correo electronico:",
        ])
        add([.email, .phone], ["reach me at", "contact me at"])
        add([.phone, .email], ["erreichbar unter"])
        add([.phone], [
            // English
            "my number is", "my phone number is", "my phone is", "my mobile is", "my mobile number is", "my cell is",
            "my cell number is", "call me on", "call me at", "text me on", "text me at", "phone:", "phone number:",
            "tel:", "tel.:", "mobile:", "mob:", "cell:",
            // German
            "meine nummer ist", "meine telefonnummer ist", "meine handynummer ist", "meine natelnummer ist",
            "meine natel-nummer ist", "ruf mich an unter", "rufen sie mich an unter", "telefon:", "telefonnummer:",
            "handy:", "natel:", "mobil:",
            // French
            "mon numero est", "mon numero de telephone est", "mon numero de portable est", "mon portable est",
            "mon natel est", "appelez-moi au", "telephone:", "portable:",
            // Italian
            "il mio numero e", "il mio numero di telefono e", "il mio cellulare e", "chiamami al", "chiamami allo",
            "telefono:", "cellulare:", "cell.:",
            // Spanish
            "mi numero es", "mi numero de telefono es", "mi telefono es", "mi movil es", "mi celular es",
            "llamame al", "movil:", "celular:",
        ])
        add([.website], [
            "my website is", "my site is", "website:", "web:", "homepage:",
            "meine website ist", "meine webseite ist", "webseite:",
            "mon site est", "mon site web est", "mon site internet est", "site web:", "site internet:",
            "il mio sito e", "il mio sito web e", "sito web:", "sito:",
            "mi web es", "mi sitio web es", "mi pagina web es", "sitio web:", "pagina web:",
        ])
        add([.address], [
            "my address is", "my home address is", "i live at", "address:", "home address:", "postal address:",
            "meine adresse ist", "meine anschrift ist", "ich wohne an der", "adresse:", "anschrift:",
            "mon adresse est", "j'habite au",
            "il mio indirizzo e", "indirizzo:",
            "mi direccion es", "direccion:",
        ])
        add([.fullName], [
            "my name is", "name:",
            "ich heisse", "mein name ist",
            "je m'appelle", "mon nom est",
            "mi chiamo", "il mio nome e",
            "me llamo", "mi nombre es", "nombre:",
        ])
        // A French "Nom" is the family name and an Italian "Nome" the first name, here as in `FieldKindClassifier`.
        add([.lastName], ["nom:"])
        add([.firstName], ["nome:"])
        add([.company], ["company:", "firma:", "unternehmen:", "entreprise:", "societe:", "azienda:", "societa:", "empresa:"])
        add([.jobTitle], ["job title:", "beruf:", "fonction:", "professione:", "cargo:"])
        add([.city], ["city:", "town:", "ort:", "ville:", "localite:", "citta:", "ciudad:"])
        add([.postalCode], ["zip:", "zip code:", "postcode:", "postal code:", "plz:", "npa:", "code postal:", "cap:",
                            "codigo postal:"])
        add([.country], ["country:", "land:", "pays:", "paese:", "pais:"])
        return list
    }()

    /// Longest first, so a longer cue is tried before one it ends with.
    private static let cuesByCharacters: [Cue] = cues.sorted { $0.text.count > $1.text.count }
}
