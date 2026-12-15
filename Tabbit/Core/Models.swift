import AppKit
import ApplicationServices

// MARK: - Focused text field

/// A snapshot of the focused text field, read through the Accessibility API.
/// All rects are in **Quartz global coordinates** (origin at the top-left of the primary display, y grows down),
/// exactly as AX returns them. Use `CGRect.appKitRect(fromQuartz:)` to convert for AppKit windows.
struct FieldSnapshot {
    var appBundleID: String
    var appName: String
    var pid: pid_t
    var element: AXUIElement
    /// Text before the caret (may be truncated to the last few thousand characters).
    var textBeforeCaret: String
    /// Text after the caret, up to the end of the field (may be truncated).
    var textAfterCaret: String
    /// Currently selected text ("" when the selection is empty).
    var selectedText: String
    /// Caret position as a thin rect (height = line height), Quartz coordinates. nil when unknown.
    /// May be an approximate anchor (see `caretSource`) in apps that report no exact caret.
    var caretRect: CGRect?
    /// How `caretRect` was found. Meaningless while `caretRect` is nil.
    var caretSource: CaretSource = .exact
    /// Frame of the focused text element, Quartz coordinates.
    var fieldFrame: CGRect?
    /// Best guess of the field's font point size (from AX attributed string or caret height).
    var fontSize: CGFloat?
    /// True for password / one-time-code / card fields, or while secure input is on. Never read or suggest there.
    var isSecure: Bool
    /// Host of the page when the field is inside a browser (e.g. "mail.google.com").
    var browserHost: String?
    var windowTitle: String?

    var isCaretAtLineEnd: Bool {
        guard let next = textAfterCaret.first else { return true }
        return next.isNewline
    }
}

/// How the caret anchor was found, from most to least exact. Decides whether grey text can be drawn
/// right at the caret or must float in a bubble under the line.
enum CaretSource: String, Equatable, CaseIterable {
    /// `AXBoundsForRange` of the empty range at the caret.
    case exact
    /// `AXBoundsForTextMarkerRange` of the caret marker (WebKit, Chromium and Electron rich editors).
    case textMarker
    /// Right edge of the character before the caret.
    case previousCharacter
    /// Left edge of the character after the caret; may be on the next line when that character is a newline.
    case nextCharacter
    /// The caret's line from `AXRangeForLine`; x estimated by measuring the line's text before the caret.
    case line
    /// The last exact caret in the same field, moved by the width of what was typed since.
    case lastKnown
    /// The frame of a small (one to three line) field. Only says which field, not where in it.
    case elementFrame

    /// Exact enough to draw grey text at the caret and the mascot at the start of the line.
    var isPrecise: Bool {
        switch self {
        case .exact, .textMarker, .previousCharacter: return true
        case .nextCharacter, .line, .lastKnown, .elementFrame: return false
        }
    }

    /// The rect's height is the height of one text line (true for all but the element frame).
    var hasLineHeight: Bool { self != .elementFrame }
}

extension CGRect {
    /// Converts a Quartz (top-left origin) global rect to AppKit (bottom-left origin) global coordinates.
    static func appKitRect(fromQuartz r: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}

// MARK: - Suggestions

struct TypoFix: Equatable {
    /// The misspelled word as typed, immediately before the caret.
    var original: String
    /// The corrected word.
    var corrected: String
}

struct Suggestion: Equatable {
    enum Kind: Equatable {
        case completion
        case typo(TypoFix)
    }

    var id = UUID()
    var kind: Kind
    /// For `.completion`: the text that would be inserted at the caret (may start with a space).
    /// For `.typo`: the corrected word.
    var text: String

    static func == (a: Suggestion, b: Suggestion) -> Bool { a.id == b.id }
}

// MARK: - Keys

struct KeyStroke {
    var keyCode: UInt16
    /// Characters produced by the key, if any (respecting the keyboard layout).
    var characters: String?
    var modifiers: NSEvent.ModifierFlags
    var isRepeat: Bool
}

enum KeyDecision {
    /// Let the key reach the app.
    case passThrough
    /// Eat the key (e.g. Tab when accepting a suggestion).
    case swallow
}

/// A key plus modifiers, used for the accept keys that are handled inside the event tap.
struct KeyCombo: Codable, Hashable {
    var keyCode: UInt16
    /// `NSEvent.ModifierFlags.deviceIndependentFlagsMask`-filtered raw value.
    var modifiers: UInt

    static let tab = KeyCombo(keyCode: 48, modifiers: 0)
    static let grave = KeyCombo(keyCode: 50, modifiers: 0)

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
}

// MARK: - Inference

enum ProviderKind: String, Codable, CaseIterable, Identifiable {
    case llama, mlx, apple
    var id: String { rawValue }
    var title: String {
        switch self {
        case .llama: return "Local (Llama / GGUF)"
        case .mlx: return "Local (MLX)"
        case .apple: return "Apple Intelligence"
        }
    }
}

struct CompletionRequest {
    /// Text before the caret.
    var prefix: String
    /// Text after the caret (for mid-line suggestions).
    var suffix: String
    /// Optional extra context (app name, window title, page text, on-screen text).
    var context: String?
    /// Learned names and acronyms the model should prefer.
    var vocabulary: [String]
    /// Learned and added phrases (`PhraseStore`), oldest first. The prompt names the newest few.
    var phrases: [String] = []
    /// Maximum number of words to suggest.
    var maxWords: Int
    var appName: String
    /// The user's name from Preferences (may be empty). Filled in where requests are built, so inference code
    /// never reads settings itself; `PromptBuilder` sanitizes it before it goes into a prompt. No default on
    /// purpose: every place that builds a request has to say whose text it is.
    var writerName: String
}

// MARK: - Blocklist

struct BlockedApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}
