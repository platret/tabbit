import Foundation

/// Swiss German spelling: ss everywhere German elsewhere writes ß.
enum SwissSpelling {
    /// `text` with every ß written as "ss" and every capital ẞ as "SS". Character by character, so a longer
    /// text that starts like a shorter one still starts like its result (suggestions that grow while streaming).
    static func applied(to text: String) -> String {
        guard text.contains(where: { $0 == "ß" || $0 == "ẞ" }) else { return text }
        var result = ""
        result.reserveCapacity(text.count + 4)
        for character in text {
            switch character {
            case "ß": result += "ss"
            case "ẞ": result += "SS"
            default: result.append(character)
            }
        }
        return result
    }

    /// Swiss spelling starts on when the Mac's region is Switzerland.
    static func isDefault(regionCode: String?) -> Bool {
        regionCode?.uppercased() == "CH"
    }

    /// True when the two words differ only in ß written as ss (either way round), case aside: "Strasse" and
    /// "Straße". Words that differ in anything else, or not at all, are not variants.
    static func isEszettVariant(_ word: String, of other: String) -> Bool {
        let word = word.lowercased(), other = other.lowercased()
        guard word != other else { return false }
        return applied(to: word) == applied(to: other)
    }

    /// Every spelling of `word` with exactly one of its "ss" written as ß ("strasse" → ["straße"]). Overlapping
    /// runs count once each ("sss" → ["ßs", "sß"]).
    static func eszettVariants(of word: String) -> [String] {
        let characters = Array(word)
        guard characters.count >= 2 else { return [] }
        var variants: [String] = []
        for index in 0..<(characters.count - 1) where characters[index] == "s" && characters[index + 1] == "s" {
            var variant = characters
            variant.replaceSubrange(index...(index + 1), with: ["ß"])
            variants.append(String(variant))
        }
        return variants
    }
}
