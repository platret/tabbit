import ApplicationServices
import Foundation

/// Decides whether a field holds a password, one-time code or card data.
/// Tabbit must never read or suggest in such fields, so this errs on the side of "secure".
enum SecureFieldDetector {
    /// Everything about a field that can hint at its purpose (`FieldHints`). The label is not looked at here.
    typealias Signals = FieldHints

    static func isSecure(_ signals: Signals) -> Bool {
        if signals.subrole == kAXSecureTextFieldSubrole { return true }
        return signals.texts.contains(where: containsSensitiveHint)
    }

    /// Matched against the text with separators and spaces removed ("Mot de passe" -> "motdepasse").
    static let sensitivePhrases: [String] = [
        "password", "passwort", "kennwort", "motdepasse", "contrasena", "wachtwoord",
        "passcode", "passphrase", "securetext", "seedphrase", "recoveryphrase",
        "verificationcode", "verifizierungscode", "bestatigungscode",
        "codedeverification", "codigodeverificacion",
        "codicediverifica", "codigodeverificacao", "verificatiecode", "authenticationcode",
        "einmalcode", "tannummer", "tancode", "smstan", "pushtan", "phototan", "codeausageunique",
        "securitycode", "cardnumber", "ccnumber", "creditcardnumber", "cardverification",
        "sicherheitscode", "kartennummer", "kartenprufnummer",
        "codedesecurite", "numerodecarte", "cryptogrammevisuel",
        "codicedisicurezza", "numerodicarta", "numerocarta", "numerodellacarta",
        "codigodeseguridad", "numerodetarjeta", "codigodeseguranca", "numerodocartao",
        "beveiligingscode", "kaartnummer",
    ]

    /// Matched inside one word only: across words they turn up in ordinary text ("Hansen, Hanna", "Simone Time").
    static let sensitiveWordParts: [String] = ["senha", "onetime"]

    /// Matched only as whole words, because they are short enough to hide inside harmless words.
    static let sensitiveWords: Set<String> = ["otp", "totp", "2fa", "mfa", "cvc", "cvv", "cvn", "csc", "pin", "mtan"]

    static func containsSensitiveHint(_ text: String) -> Bool {
        let words = normalizedWords(text)
        if words.contains(where: sensitiveWords.contains) { return true }
        if words.contains(where: { word in sensitiveWordParts.contains(where: word.contains) }) { return true }
        if zip(words, words.dropFirst()).contains(where: { $0 == "one" && $1.hasPrefix("time") }) { return true }
        let compact = words.joined()
        return sensitivePhrases.contains(where: compact.contains)
    }

    /// Lower-cased, diacritic-free words, splitting camelCase and any non-alphanumeric separator.
    static func normalizedWords(_ text: String) -> [String] {
        var spaced = ""
        var previous: Character?
        for character in text {
            if let previous, previous.isLowercase, character.isUppercase { spaced.append(" ") }
            spaced.append(character)
            previous = character
        }
        let folded = spaced.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        return folded
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }
}
