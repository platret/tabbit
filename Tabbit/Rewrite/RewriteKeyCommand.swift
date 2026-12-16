import AppKit

/// What a key press means while the rewrite panel is key. Pure mapping, unit-tested.
enum RewriteKeyCommand: Equatable {
    case chooseTone(RewriteTone)
    /// The Translate chip's number key: shows the language row, or the tones again.
    case toggleLanguages
    case chooseLanguage(WritingLanguage)
    case replace
    case copy
    case retry
    case close
    /// Printable characters typed outside the instruction field start a custom instruction.
    case typeInstruction(String)

    private enum KeyCode {
        static let escape: UInt16 = 53
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
    }

    /// - Parameters:
    ///   - isEditingText: the instruction field has focus; it then gets every key except Esc.
    ///   - hasResult: a finished rewrite is showing, so Replace and Copy are available.
    ///   - canRetry: an instruction has run before.
    ///   - languages: the language chips in order while they show; nil while the tones show.
    static func command(
        keyCode: UInt16,
        characters: String?,
        modifiers: NSEvent.ModifierFlags,
        isEditingText: Bool,
        hasResult: Bool,
        canRetry: Bool,
        languages: [WritingLanguage]? = nil
    ) -> RewriteKeyCommand? {
        if keyCode == KeyCode.escape { return .close }
        if isEditingText { return nil }

        let flags = modifiers.intersection([.command, .option, .control, .shift])
        if flags == .command {
            switch characters?.lowercased() {
            case "c": return hasResult ? .copy : nil
            case "r": return canRetry ? .retry : nil
            default: return nil
            }
        }
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return nil }

        if keyCode == KeyCode.returnKey || keyCode == KeyCode.keypadEnter {
            return hasResult ? .replace : nil
        }
        guard let characters, !characters.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        if let number = Int(characters) {
            if number == RewriteTranslation.shortcutNumber { return .toggleLanguages }
            if let languages {
                // The tones are hidden: their numbers pick languages, or type like any other key.
                if languages.indices.contains(number - 1) { return .chooseLanguage(languages[number - 1]) }
            } else if let tone = RewriteTone(shortcutNumber: number) {
                return .chooseTone(tone)
            }
        }
        let isPrintable = characters.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value)
        }
        return isPrintable ? .typeInstruction(characters) : nil
    }
}
