import Foundation

/// The line after a sign-off ("Best regards,", "Liebe Grüsse"): the writer's name, from Settings › About me. At the
/// start of that line, or the rest of it once its start is typed. No model is involved; the engine asks only in mail
/// (`AppCatalog.isMail`).
enum SignOffName {
    /// The most characters before the caret looked at: the line being written and the sign-off above it.
    static let window = 400
    /// The lines with text below the caret's line that are checked for the name (a signature right under it).
    static let linesBelow = 2

    /// What is left of `name` to offer, or nil. Needs: the caret on the line right after a sign-off line, with text
    /// above that line (a first line "Thanks," opens a mail rather than closing it); nothing after the caret on its
    /// line; the line so far empty or a start of the name (one character at a time, case ignored, as `AboutMeText`);
    /// and the name not already in the next lines (a signature below the caret holds it).
    static func rest(of name: String, prefix: String, suffix: String) -> String? {
        guard !name.isEmpty, suffix.prefix(while: { !$0.isNewline }).allSatisfy(\.isWhitespace) else { return nil }
        let window = prefix.suffix(Self.window)
        guard let lineBreak = window.lastIndex(where: \.isNewline) else { return nil }
        let typed = String(window[window.index(after: lineBreak)...])
        guard let count = AboutMeText.matchedStart(of: name, typed: typed), count < name.count else { return nil }

        let above = window[..<lineBreak]
        let signOffStart = above.lastIndex(where: \.isNewline).map { above.index(after: $0) } ?? above.startIndex
        guard isSignOff(above[signOffStart...]) else { return nil }
        // Text above the sign-off, or more of the field than the window holds.
        guard window.startIndex != prefix.startIndex || above[..<signOffStart].contains(where: { !$0.isWhitespace })
        else { return nil }
        guard !isNamed(name, below: suffix) else { return nil }
        return String(name.dropFirst(count))
    }

    /// A whole line that is a sign-off, in any case, with or without accents ("Gruesse", "Grüße" and "Grüsse" alike),
    /// alone or with a comma or "!" after it. A thank-you takes no "!": "Thanks!" on its own line often opens a reply.
    static func isSignOff<S: StringProtocol>(_ line: S) -> Bool {
        var text = folded(line)
        if text.hasSuffix(",") {
            text.removeLast()
            text = folded(text)
            return signOffs.contains(text) || thanks.contains(text)
        }
        if text.hasSuffix("!") {
            while text.last == "!" { text.removeLast() }
            text = folded(text)
            return signOffs.contains(text)
        }
        return signOffs.contains(text) || thanks.contains(text)
    }

    /// The first name, as a word, in the first `linesBelow` lines with text after the caret's line.
    private static func isNamed(_ name: String, below suffix: String) -> Bool {
        guard let firstName = words(of: UserName.firstName(of: name)).first else { return false }
        let lines = suffix.prefix(window).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .dropFirst()
            .filter { $0.contains { !$0.isWhitespace } }
            .prefix(linesBelow)
        return lines.contains { words(of: $0).contains(firstName) }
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

    /// Thank-yous that close a mail with a comma after them, or alone on their line.
    private static let thanks: Set<String> = foldedSet([
        "thanks", "thank you", "many thanks", "thanks again", "thanks so much", "thank you so much", "thanks a lot",
        "thanks in advance", "with thanks", "thx",
        "danke", "vielen dank", "herzlichen dank", "besten dank", "danke vielmals",
        "merci", "merci beaucoup", "merci d'avance", "merci encore", "un grand merci", "merci vielmal",
        "grazie", "grazie mille", "grazie ancora", "molte grazie",
        "gracias", "muchas gracias", "mil gracias",
    ])
}
