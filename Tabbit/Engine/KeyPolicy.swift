import AppKit

/// What a key press means, independent of whether a suggestion is showing.
enum KeyIntent: Equatable {
    case acceptWord
    case acceptAll
    case escape
    /// Any key with ⌘ or ⌃ held: a shortcut, not text.
    case shortcut
    case deleteBackward
    /// Printable text the key types (respecting the keyboard layout).
    case text(String)
    /// Arrows, Return, function keys and anything else that is not plain text.
    case other

    var typedText: String? {
        if case .text(let text) = self { return text }
        return nil
    }
}

enum KeyClassifier {
    static let escapeKeyCode: UInt16 = 53
    static let deleteKeyCode: UInt16 = 51
    static let returnKeyCode: UInt16 = 36
    static let keypadEnterKeyCode: UInt16 = 76
    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    static func intent(of key: KeyStroke, acceptWord: KeyCombo, acceptAll: KeyCombo) -> KeyIntent {
        let modifiers = key.modifiers.intersection(relevantModifiers)
        if matches(key.keyCode, modifiers, acceptWord) { return .acceptWord }
        if matches(key.keyCode, modifiers, acceptAll) { return .acceptAll }
        if !modifiers.isDisjoint(with: [.command, .control]) { return .shortcut }
        switch key.keyCode {
        case escapeKeyCode: return .escape
        case deleteKeyCode: return .deleteBackward
        default: break
        }
        guard let characters = key.characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy(isTypable) else { return .other }
        return .text(characters)
    }

    /// Return or keypad Enter, with or without modifiers: the end of a line (or a sent message).
    static func endsLine(_ key: KeyStroke) -> Bool {
        key.keyCode == returnKeyCode || key.keyCode == keypadEnterKeyCode
    }

    /// Delete with ⌥ (the word before the caret) or ⌘ (the line) held: takes out more than one character.
    static func deletesMoreThanOneCharacter(_ key: KeyStroke) -> Bool {
        key.keyCode == deleteKeyCode && !key.modifiers.isDisjoint(with: [.option, .command])
    }

    /// True when the key is exactly `combo` (Caps Lock and Fn are ignored), e.g. the undo key.
    static func matches(_ key: KeyStroke, _ combo: KeyCombo) -> Bool {
        matches(key.keyCode, key.modifiers.intersection(relevantModifiers), combo)
    }

    private static func matches(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags, _ combo: KeyCombo) -> Bool {
        keyCode == combo.keyCode && modifiers == combo.modifierFlags.intersection(relevantModifiers)
    }

    private static func isTypable(_ scalar: Unicode.Scalar) -> Bool {
        // AppKit reports arrows, F-keys, Home, End… as private-use characters in U+F700–U+F8FF.
        if (0xF700...0xF8FF).contains(scalar.value) { return false }
        return !CharacterSet.controlCharacters.contains(scalar)
    }
}

/// The part of the visible suggestion the key policy needs.
struct ShownSuggestion {
    var remaining: Substring
    var isTypo: Bool
}

/// What the engine does with a key. Decided synchronously inside the event tap.
enum KeyPlan: Equatable {
    case acceptNextWord
    case acceptAll
    /// The typed text matches the start of the suggestion: shorten it, no new model call.
    case advance(String)
    /// Hide and stop pending work without asking again (Escape, ⌘/⌃ shortcuts).
    case dismiss
    /// Hide, stop pending work and ask again after the trigger delay.
    case restart
    /// Take back the most recent accept and show that text as ghost text again.
    case undo

    var decision: KeyDecision {
        switch self {
        case .acceptNextWord, .acceptAll, .undo: return .swallow
        case .advance, .dismiss, .restart: return .passThrough
        }
    }
}

enum KeyPolicy {
    /// - Parameter undoRequested: the key is the undo key *and* an accept can be taken back right now.
    ///   Without a pending undo the undo key keeps its normal meaning (Esc just hides the suggestion).
    static func plan(for intent: KeyIntent, showing shown: ShownSuggestion?, undoRequested: Bool = false) -> KeyPlan {
        if undoRequested { return .undo }
        guard let shown, !shown.remaining.isEmpty else {
            // Nothing to accept: every key reaches the app untouched.
            switch intent {
            case .escape, .shortcut: return .dismiss
            case .acceptWord, .acceptAll, .deleteBackward, .text, .other: return .restart
            }
        }
        switch intent {
        case .acceptWord: return .acceptNextWord
        case .acceptAll: return .acceptAll
        case .escape, .shortcut: return .dismiss
        case .text(let typed):
            return !shown.isTypo && shown.remaining.hasPrefix(typed) ? .advance(typed) : .restart
        case .deleteBackward, .other: return .restart
        }
    }
}
