import Foundation

/// The line after a sign-off ("Best regards,", "Liebe Grüsse"): the writer's name, from Settings › About me. At the
/// start of that line, or the rest of it once its start is typed. No model is involved; the engine asks only in mail
/// (`AppCatalog.isMail`).
enum SignOffName {
    /// The most characters before the caret looked at: the line being written and the sign-off above it.
    static let window = 400
    /// The lines with text below the caret's line that are checked for the name (a signature right under it). A "-- "
    /// line above a signature is not one of them.
    static let linesBelow = 2

    /// How a line closes a mail.
    enum Closing: Equatable {
        /// "Best regards,", "Liebe Grüsse aus Zürich", "Cheers!"
        case signOff
        /// "Thanks,", "Merci": closes a mail, but opens a reply right under the greeting.
        case thanks
        /// "Thanks!": closes a mail only after a blank line.
        case exclaimedThanks
    }

    /// What is left of `name` to offer, or nil. Needs: the caret on the line right after a sign-off line, with text
    /// above that line (a first line "Thanks," opens a mail rather than closing it); nothing after the caret on its
    /// line; the line so far empty or a start of the name (one character at a time, case ignored, as `AboutMeText`);
    /// and the name not already in a signature below the caret (`isNamed`).
    static func rest(of name: String, prefix: String, suffix: String) -> String? {
        guard !name.isEmpty, suffix.prefix(while: { !$0.isNewline }).allSatisfy(\.isWhitespace) else { return nil }
        let window = prefix.suffix(Self.window)
        guard let lineBreak = window.lastIndex(where: \.isNewline) else { return nil }
        let typed = String(window[window.index(after: lineBreak)...])
        guard let count = AboutMeText.matchedStart(of: name, typed: typed), count < name.count else { return nil }

        let above = window[..<lineBreak]
        let signOffStart = above.lastIndex(where: \.isNewline).map { above.index(after: $0) } ?? above.startIndex
        guard let closing = closing(above[signOffStart...]) else { return nil }
        // The lines with text above the sign-off; more of the field than the window holds counts as more of them.
        let isCut = window.startIndex != prefix.startIndex
        let earlier = above[..<signOffStart].split(whereSeparator: \.isNewline)
            .filter { $0.contains { !$0.isWhitespace } }
        guard isCut || !earlier.isEmpty else { return nil }
        if closing != .signOff {
            // A thank-you right under the greeting starts the reply ("Hi Anna,⏎⏎Thanks!").
            guard isCut || earlier.count > 1 || !isGreeting(earlier[0]) else { return nil }
            // "Thanks!" ends a line of the text as often as it closes the mail: only after a blank line.
            let lineAbove = lastLine(of: above[..<signOffStart].dropLast())
            if closing == .exclaimedThanks, !lineAbove.allSatisfy(\.isWhitespace) { return nil }
        }
        guard !isNamed(name, below: suffix) else { return nil }
        return String(name.dropFirst(count))
    }

    /// The caret is at the end of a sign-off line: Return there leads to the name.
    static func isAtEndOfSignOff(_ prefix: String) -> Bool {
        closing(lastLine(of: prefix.suffix(window))) != nil
    }

    /// How a whole line closes a mail, or nil. In any case, with or without accents ("Gruesse", "Grüße" and "Grüsse"
    /// alike), alone or with a comma, a full stop or "!" after it.
    static func closing<S: StringProtocol>(_ line: S) -> Closing? {
        var text = folded(line)
        var isExclaimed = false
        if text.hasSuffix(",") || text.hasSuffix(".") {
            text.removeLast()
        } else if text.hasSuffix("!") {
            while text.last == "!" { text.removeLast() }
            isExclaimed = true
        }
        text = folded(text)
        if signOffs.contains(text) || isGreetingsFromAPlace(text) { return .signOff }
        if thanks.contains(text) { return isExclaimed ? .exclaimedThanks : .thanks }
        return nil
    }

    /// "Liebe Grüsse aus Zürich", "Sonnige Grüsse aus Bad Ragaz", "Es Grüessli us Bern": greetings from a place of
    /// one or two words. `text` is folded.
    private static func isGreetingsFromAPlace(_ text: String) -> Bool {
        let words = text.split(separator: " ")
        guard let from = words.firstIndex(where: { $0 == "aus" || $0 == "us" }), from > 0,
              (1...2).contains(words.count - from - 1), words[from - 1].hasPrefix("gru") else { return false }
        return signOffs.contains(words[..<from].joined(separator: " "))
    }

    /// A short line that greets: "Hi Anna,", "Liebe Frau Meier", "Bonjour à tous !".
    private static func isGreeting<S: StringProtocol>(_ line: S) -> Bool {
        let lineWords = words(of: line)
        guard let first = lineWords.first, lineWords.count <= 6 else { return false }
        return greetings.contains(String(first))
            || (lineWords.count > 1 && greetings.contains("\(first) \(lineWords[1])"))
    }

    /// Whether a signature below the caret already holds the name: its first name as the first word of one of the
    /// next `linesBelow` lines with text ("Alex Muster", "alex@example.com"), or anywhere in a line under a "-- "
    /// line. The look stops where a quoted message starts (`isQuoteStart`): it greets the user by name ("Hi Alex,")
    /// without being their signature.
    private static func isNamed(_ name: String, below suffix: String) -> Bool {
        guard let firstName = words(of: UserName.firstName(of: name)).first else { return false }
        let lines = suffix.prefix(window).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .dropFirst()
            .filter { $0.contains { !$0.isWhitespace } }
        var isUnderDelimiter = false
        var looked = 0
        for line in lines where looked < linesBelow {
            if line.trimmingCharacters(in: .whitespaces) == "--" {
                isUnderDelimiter = true
                continue
            }
            if isQuoteStart(line) { return false }
            let lineWords = words(of: line)
            if lineWords.first == firstName || (isUnderDelimiter && lineWords.contains(firstName)) { return true }
            looked += 1
        }
        return false
    }

    /// Where a quoted or forwarded message starts: a "> " line, a line of dashes or underscores ("-----Original
    /// Message-----", "_____"), a header ("From:", "Von:", "De :", "Da:") or an attribution ending in a colon ("On
    /// Monday, Sandra wrote:", "Am … schrieb Sandra …:", "Le … a écrit :", "Begin forwarded message:").
    private static func isQuoteStart<S: StringProtocol>(_ line: S) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix(">") || trimmed.hasPrefix("-----") || trimmed.hasPrefix("_____") { return true }
        let text = folded(trimmed)
        if headers.contains(where: { text.hasPrefix($0) }) { return true }
        return text.hasSuffix(":") && attributions.contains(where: { text.contains($0) })
    }

    /// The text after the last line break.
    private static func lastLine<S: StringProtocol>(of text: S) -> S.SubSequence {
        text.lastIndex(where: \.isNewline).map { text[text.index(after: $0)...] } ?? text[...]
    }

    /// Folded words: runs of letters and digits ("Anne-Marie" is "anne" and "marie", "alex@example.com" holds "alex").
    private static func words<S: StringProtocol>(of text: S) -> [Substring] {
        folded(text).split { !$0.isLetter && !$0.isNumber }
    }

    /// Lower case, no accents, "ß" as "ss", smart quotes straight, whitespace runs as one space, none at either end.
    static func folded<S: StringProtocol>(_ text: S) -> String {
        TextRules.normalized(text)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Each phrase folded, and with "ue", "oe" and "ae" for the umlauts too (typed where a keyboard has none).
    private static func foldedSet(_ phrases: [String]) -> Set<String> {
        var set: Set<String> = []
        for phrase in phrases {
            set.insert(folded(phrase))
            let spelledOut = phrase.replacingOccurrences(of: "ü", with: "ue").replacingOccurrences(of: "ö", with: "oe")
                .replacingOccurrences(of: "ä", with: "ae")
            set.insert(folded(spelledOut))
        }
        return set
    }

    // MARK: Phrases

    private static let signOffs: Set<String> = foldedSet([
        // English
        "best", "all best", "all the best", "best regards", "best wishes", "kind regards", "kindest regards",
        "warm regards", "warmest regards", "warm wishes", "regards", "many regards", "with best regards",
        "with kind regards", "thanks and regards", "thanks & regards", "thanks and best regards", "cheers",
        "sincerely", "yours sincerely", "sincerely yours", "yours faithfully", "yours truly", "yours", "take care",
        "talk soon", "speak soon", "love", "much love", "lots of love", "have a great day", "have a nice day",
        "have a good day", "have a great weekend", "have a nice weekend", "br",
        // German, Swiss German
        "liebe grüsse", "lieben gruss", "viele grüsse", "beste grüsse", "freundliche grüsse", "freundlicher gruss",
        "mit freundlichen grüssen", "mit freundlichem gruss", "herzliche grüsse", "herzlichen gruss",
        "schöne grüsse", "sonnige grüsse", "mit besten grüssen", "mit lieben grüssen", "mit herzlichen grüssen",
        "danke und liebe grüsse", "danke und gruss", "danke und freundliche grüsse", "vielen dank und liebe grüsse",
        "vielen dank und freundliche grüsse", "gruss", "grüsse", "lg", "vg", "mfg", "bis bald", "herzlichst",
        "alles liebe", "alles gute", "en gruess", "liebi grüess", "liebe gruess", "grüessli", "es grüessli",
        // French
        "cordialement", "bien cordialement", "très cordialement", "bien à vous", "bien à toi", "amicalement",
        "bien amicalement", "amitiés", "salutations", "meilleures salutations", "sincères salutations",
        "salutations distinguées", "avec mes meilleures salutations", "meilleurs messages", "bonne journée",
        "bonne fin de journée", "belle journée", "bonne soirée", "belle soirée", "bon week-end", "bon weekend",
        "bonne semaine", "à bientôt", "bises", "grosses bises", "je t'embrasse", "merci et bonne journée",
        "merci et belle journée",
        // Italian
        "cordiali saluti", "distinti saluti", "saluti", "un saluto", "un caro saluto", "cari saluti",
        "tanti saluti", "un cordiale saluto", "saluti cordiali", "cordialmente", "buona giornata", "buona serata",
        "buon weekend", "a presto", "un abbraccio", "baci",
        // Spanish
        "un saludo", "saludos", "saludos cordiales", "un cordial saludo", "muchos saludos", "un abrazo",
        "un fuerte abrazo", "abrazos", "atentamente", "hasta pronto", "besos",
    ])

    /// Thank-yous that close a mail with a comma or full stop after them, or alone on their line.
    private static let thanks: Set<String> = foldedSet([
        "thanks", "thank you", "many thanks", "thanks again", "thanks so much", "thank you so much", "thanks a lot",
        "thanks in advance", "with thanks", "thx",
        "danke", "vielen dank", "herzlichen dank", "besten dank", "danke vielmals",
        "merci", "merci beaucoup", "merci d'avance", "merci encore", "un grand merci", "merci vielmal",
        "grazie", "grazie mille", "grazie ancora", "molte grazie",
        "gracias", "muchas gracias", "mil gracias",
    ])

    /// First words (or first two) of a greeting line.
    private static let greetings: Set<String> = foldedSet([
        "hi", "hello", "hey", "hiya", "dear", "good morning", "good afternoon", "good evening",
        "hallo", "hoi", "sali", "salü", "grüezi", "grüessech", "guten morgen", "guten tag", "guten abend", "liebe",
        "lieber", "liebes", "sehr geehrte", "sehr geehrter", "sehr geehrtes", "geschätzte", "geschätzter", "moin",
        "servus",
        "bonjour", "bonsoir", "salut", "coucou", "cher", "chère", "chers", "chères", "madame", "monsieur",
        "ciao", "buongiorno", "buonasera", "salve", "gentile", "gentili", "caro", "cara", "cari", "care",
        "hola", "buenos días", "buenas tardes", "buenas noches", "estimado", "estimada", "estimados", "querido",
        "querida",
    ])

    /// How a quoted mail's header starts (Outlook): "From:", "Von:", "De :", "Da:", "Van:".
    private static let headers = ["from:", "von:", "de:", "de :", "da:", "van:"]

    /// Words in the line above a quoted or forwarded mail, folded.
    private static let attributions = [
        "wrote", "schrieb", "ecrit", "scritto", "escribio", "skrev", "schreef", "forwarded message",
        "weitergeleitet", "reexpedie", "transfere", "inoltrato", "reenviado",
    ]
}
