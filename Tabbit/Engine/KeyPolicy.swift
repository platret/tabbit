import AppKit

/// What a key press means, independent of whether a suggestion is showing.
enum KeyIntent: Equatable {
    case acceptWord
    case acceptAll
    /// → with no modifiers while arrow accepts are on: the rest of the sentence, but only at the end of a line.
    case acceptSentence
    /// ⌥→ while arrow accepts are on: one word like Tab, but only at the end of a line.
    case acceptWordAtLineEnd
    /// ⌃1 to ⌃9: the numbered next word with this index (from 0). A shortcut like any other while none are listed.
    /// A plain number is `.text`; `KeyPolicy` decides whether it takes a word.
    case choice(Int)
    case escape
    /// Any key with ⌘ or ⌃ held: a shortcut, not text.
    case shortcut
    case deleteBackward
    /// Printable text the key types (respecting the keyboard layout).
    case text(String)
    /// Arrows (unless an arrow accept), Return, function keys and anything else that is not plain text.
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
    /// Tab (`KeyCombo.tab`). Shift-Tab arrives as `.other` with this key code; plain Tab as `.acceptWord` (or `.other`
    /// when another key accepts a word). Either moves focus while nothing is shown.
    static let tabKeyCode: UInt16 = 48
    /// → (`kVK_RightArrow`).
    static let rightArrowKeyCode: UInt16 = 124
    /// The top row's 1 to 9 by position, so they work on layouts that type digits with Shift (French).
    static let choiceKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    /// - Parameter arrowAccepts: Settings › Keyboard › Accept with arrow keys is on, and this key is not the undo key.
    ///   The accept keys are matched first, so an arrow the user gave to one of them keeps that meaning.
    static func intent(of key: KeyStroke, acceptWord: KeyCombo, acceptAll: KeyCombo, arrowAccepts: Bool = false) -> KeyIntent {
        let modifiers = key.modifiers.intersection(relevantModifiers)
        if matches(key.keyCode, modifiers, acceptWord) { return .acceptWord }
        if matches(key.keyCode, modifiers, acceptAll) { return .acceptAll }
        if let index = choiceIndex(of: key) { return .choice(index) }
        if !modifiers.isDisjoint(with: [.command, .control]) { return .shortcut }
        // Real arrow events also carry Fn and the numeric pad flag; they are not in `modifiers`. ⇧→ and ⌥⇧→ select
        // text, so they fall through to `.other` like any arrow.
        if arrowAccepts, key.keyCode == rightArrowKeyCode {
            if modifiers.isEmpty { return .acceptSentence }
            if modifiers == .option { return .acceptWordAtLineEnd }
        }
        switch key.keyCode {
        case escapeKeyCode: return .escape
        case deleteKeyCode: return .deleteBackward
        default: break
        }
        guard let characters = key.characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy(isTypable) else { return .other }
        return .text(characters)
    }

    /// ⌃1 to ⌃9: the index of the numbered word (from 0).
    static func choiceIndex(of key: KeyStroke) -> Int? {
        guard key.modifiers.intersection(relevantModifiers) == .control else { return nil }
        return choiceKeyCodes.firstIndex(of: key.keyCode)
    }

    /// A key that types 1 to 9, on the top row (with Shift on a French keyboard) or the keypad: the index of the
    /// numbered word (from 0). Not while the key is held down: that is typing. Not with an input method (Pinyin,
    /// Japanese) either: its own candidates are picked with numbers. Nor with VoiceOver, which does not read the list out:
    /// the number would turn into a word nobody heard.
    static func plainChoiceIndex(of key: KeyStroke, isVoiceOverOn: Bool = NSWorkspace.shared.isVoiceOverEnabled) -> Int? {
        guard !key.isRepeat, !isVoiceOverOn, key.modifiers.isDisjoint(with: [.command, .control, .option]),
              let characters = key.characters, let index = plainNumbers.firstIndex(of: characters),
              !KeyboardLayout.isInputMethodActive else { return nil }
        return index
    }

    private static let plainNumbers = (1...9).map(String.init)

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
    /// The caret is known to be at the end of its line (`FieldSnapshot.isKnownToBeAtLineEnd`) and the field was read
    /// since the user last typed: where → and ⌥→ accept.
    var isAtLineEnd = false
    /// How many numbered next words are listed.
    var choiceCount = 0
}

/// What the engine does with a key. Decided synchronously inside the event tap.
enum KeyPlan: Equatable {
    case acceptNextWord
    /// The suggestion up to and including its next sentence end (→ at the end of a line).
    case acceptSentence
    case acceptAll
    /// The numbered next word with this index.
    case acceptChoice(Int)
    /// The typed text matches the start of the suggestion (`SuggestionProgress.continues`): shorten it, no new model call.
    case advance(String)
    /// Hide and stop pending work without asking again (Escape, ⌘/⌃ shortcuts).
    case dismiss
    /// Hide, stop pending work and ask again after the trigger delay.
    case restart
    /// Take back the most recent accept. A completion is not offered there again; a typo fix or text shortcut shows again.
    case undo

    var decision: KeyDecision {
        switch self {
        case .acceptNextWord, .acceptSentence, .acceptAll, .acceptChoice, .undo: return .swallow
        case .advance, .dismiss, .restart: return .passThrough
        }
    }
}

enum KeyPolicy {
    /// - Parameter undoRequested: the key is the undo key *and* an accept can be taken back right now.
    ///   Without a pending undo the undo key keeps its normal meaning (Esc just hides the suggestion).
    /// - Parameter plainChoice: the row a typed number stands for (`KeyClassifier.plainChoiceIndex`), nil while numbers only type.
    static func plan(for intent: KeyIntent, showing shown: ShownSuggestion?, undoRequested: Bool = false,
                     plainChoice: Int? = nil) -> KeyPlan {
        if undoRequested { return .undo }
        guard let shown, !shown.remaining.isEmpty else {
            // Nothing to accept: every key reaches the app untouched.
            switch intent {
            case .escape, .shortcut, .choice: return .dismiss
            case .acceptWord, .acceptAll, .acceptSentence, .acceptWordAtLineEnd, .deleteBackward, .text, .other:
                return .restart
            }
        }
        switch intent {
        case .acceptWord: return .acceptNextWord
        case .acceptAll: return .acceptAll
        // Mid-line the arrows move the caret as always: `.restart` is what any arrow (`.other`) gets.
        case .acceptSentence: return shown.isAtLineEnd ? .acceptSentence : .restart
        case .acceptWordAtLineEnd: return shown.isAtLineEnd ? .acceptNextWord : .restart
        case .choice(let index): return index < shown.choiceCount ? .acceptChoice(index) : .dismiss
        case .escape, .shortcut: return .dismiss
        case .text(let typed):
            // Typing along comes first: in "at 10" the 1 is the suggestion's own.
            if !shown.isTypo, SuggestionProgress.continues(shown.remaining, with: typed) { return .advance(typed) }
            if let plainChoice, plainChoice < shown.choiceCount { return .acceptChoice(plainChoice) }
            return .restart
        case .deleteBackward, .other: return .restart
        }
    }
}
