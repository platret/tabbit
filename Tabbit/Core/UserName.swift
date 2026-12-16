import Foundation

/// The name the user gave Tabbit (onboarding, Settings › About me). Pure helpers, so they are easy to test.
/// The name stays in UserDefaults on this Mac; it is only ever put into prompts for the local model.
enum UserName {
    /// Longest name we store, in characters.
    static let maxLength = 40
    /// A character may carry a few accents, not thousands: past this many code points a character is cut.
    static let maxScalarsPerCharacter = 6
    /// The whole name never has more code points than this, however its characters are built.
    static let maxScalars = 120

    /// What gets stored: surrounding whitespace trimmed, inner runs of whitespace (newlines too) collapsed to
    /// one space, at most `maxLength` characters and `maxScalars` code points.
    static func normalized(_ raw: String) -> String {
        normalized(raw, maxLength: maxLength, maxScalars: maxScalars)
    }

    /// The same rules with other limits (`AboutMe.normalized`): at most `maxLength` characters and `maxScalars`
    /// code points, each character cut to `maxScalarsPerCharacter`.
    static func normalized(_ raw: String, maxLength: Int, maxScalars: Int) -> String {
        let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var scalars = String.UnicodeScalarView()
        for character in collapsed.prefix(maxLength) {
            let kept = character.unicodeScalars.prefix(maxScalarsPerCharacter)
            guard scalars.count + kept.count <= maxScalars else { break }
            scalars.append(contentsOf: kept)
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    /// Words that are a form of address, not a name ("Dr.", "Mr", "Prof."). Lower case, without the period.
    static let titles: Set<String> = [
        "mr", "mrs", "ms", "miss", "mx", "dr", "prof", "sir", "dame", "madam", "herr", "frau", "mme", "mlle",
        "dipl", "ing", "mag", "rev",
    ]

    static func isTitle(_ word: Substring) -> Bool {
        titles.contains(word.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased())
    }

    /// The name to greet with ("Nice to meet you, Maya!"): the first word that has a letter and is not a title,
    /// so "Dr. Maya Rossi" and "🐰 Maya" both give "Maya". Falls back to the whole name; empty without one.
    static func firstName(of name: String) -> String {
        let full = normalized(name)
        let words = full.split(separator: " ")
        let word = words.first { word in word.contains(where: \.isLetter) && !isTitle(word) }
        return word.map(String.init) ?? full
    }

    /// The name as it may appear inside a model prompt: only letters, marks, digits, spaces, apostrophes,
    /// hyphens and periods survive, so it cannot start a new line, close a quote or write a chat-template
    /// marker such as `<|turn>`. Empty when nothing usable is left.
    static func promptSafe(_ name: String) -> String {
        var cleaned = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            cleaned.append(isNameScalar(scalar) ? scalar : " ")
        }
        let result = normalized(String(cleaned))
        // A name made only of punctuation is no name.
        return result.contains(where: { $0.isLetter || $0.isNumber }) ? result : ""
    }

    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        if properties.isAlphabetic || properties.numericType != nil { return true }
        switch properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: break
        }
        return "'’-. ".unicodeScalars.contains(scalar)
    }

    /// Account names that are not a person's name; never offered as a guess.
    static let genericAccountNames: Set<String> = [
        "admin", "administrator", "apple", "default", "demo", "guest", "home", "mac", "macbook", "me", "office",
        "owner", "root", "staff", "student", "test", "tester", "user",
    ]

    /// A first name to offer in onboarding, from the macOS account's full name (`NSFullUserName()`).
    /// "Maya Rossi" → "Maya", "Dr. Maya Rossi" → "Maya", "maya" → "Maya", "山田 太郎" → "太郎". Nil when
    /// the guess would likely be wrong: empty, digits ("user01"), symbols or emoji in the name, a generic
    /// account ("admin"), only initials ("J. R. R. Tolkien") or only a title and a surname ("Mr Smith").
    static func suggestion(fromFullName fullName: String) -> String? {
        let full = normalized(fullName)
        guard !full.isEmpty, full.unicodeScalars.allSatisfy({ isNameScalar($0) }) else { return nil }

        // Leading titles go first; a title followed by a single word ("Mr Smith") is a surname.
        var words = full.split(separator: " ")
        var hadTitle = false
        while let first = words.first, isTitle(first) {
            words.removeFirst()
            hadTitle = true
        }
        if hadTitle && words.count < 2 { return nil }
        guard !words.isEmpty else { return nil }

        // The system's name parser knows which part is the given name (family-name-first order included).
        let rest = words.joined(separator: " ")
        let given = PersonNameComponentsFormatter().personNameComponents(from: rest)?.givenName ?? rest
        let isInitial: (Substring) -> Bool = { word in
            word.filter(\.isLetter).count <= 1 && (word.hasSuffix(".") || word.count == 1)
        }
        guard let word = given.split(separator: " ").first(where: { !isInitial($0) && !isTitle($0) }) else {
            return nil
        }
        let name = word.trimmingCharacters(in: CharacterSet(charactersIn: "'’-."))
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }),
              !genericAccountNames.contains(name.lowercased()) else {
            return nil
        }
        // A login-style lower-case name gets a capital first letter (in the user's own language rules).
        if name == name.lowercased(), let first = name.first {
            return String(first).uppercased(with: .current) + name.dropFirst()
        }
        return name
    }
}
