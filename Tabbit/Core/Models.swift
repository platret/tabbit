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
    /// PostScript name of the field's font, when Accessibility reports it.
    var fontName: String?
    /// Left edge of the first letter of the caret's paragraph, Quartz coordinates. Only asked for when the font is not
    /// known here, so the text before the caret cannot be measured. nil when unknown.
    var lineStartX: CGFloat?
    /// True for password / one-time-code / card fields, or while secure input is on. Never read or suggest there.
    var isSecure: Bool
    /// Host of the page when the field is inside a browser (e.g. "mail.google.com").
    var browserHost: String?
    var windowTitle: String?
    /// What the field says about itself (placeholder, label, ids). See `FieldHints`.
    var hints = FieldHints()
    /// False when the app gave no text at all: the text above is then empty, not the field's. An About me offer
    /// needs to know the field is really empty (or holds the start of the value).
    var isTextReadable = true

    /// Nothing at all between the caret and the end of its line: the overlay draws the suggestion as ghost text there,
    /// and the floating pill anywhere else (a space after the caret counts as mid-line).
    var isCaretAtLineEnd: Bool {
        guard let next = textAfterCaret.first else { return true }
        return next.isNewline
    }

    /// Where → and ⌥→ accept: `isCaretAtLineEnd`, the overlay's own rule, so they accept exactly where the end-of-line
    /// ghost text can show and never under the mid-line pill. False when the app gave no text, since what follows the
    /// caret is unknown then.
    var isKnownToBeAtLineEnd: Bool {
        isTextReadable && isCaretAtLineEnd
    }
}

/// Everything a field says about its purpose. Read in the same batched Accessibility call as the field (the label
/// only when asked, `FocusReading.fieldLabel(of:)`), used to spot secure fields and what a form field asks for.
/// Never logged, stored or put in a report.
struct FieldHints: Equatable, Sendable {
    var subrole: String?
    var roleDescription: String?
    var identifier: String?
    var placeholder: String?
    var title: String?
    var description: String?
    var domIdentifier: String?
    var domClasses: [String] = []
    /// The text of the field's visible label (`AXTitleUIElement`). Not part of `texts`: the secure check never uses it.
    var label: String?
    /// A multi-line text area or a rich-text editor: free text, never a form detail.
    var isTextArea = false

    /// The texts the secure-field check looks at.
    var texts: [String] {
        [roleDescription, identifier, placeholder, title, description, domIdentifier].compactMap { $0 } + domClasses
    }
}

/// A quick look at the focused field for a click: what it says about itself and how much text it holds. One
/// batched Accessibility read, no text and no caret (`FocusReading.glance()`).
struct FieldGlance {
    var element: AXUIElement
    var hints: FieldHints
    /// Characters in the field; nil when the app does not say.
    var characterCount: Int?
    var isSecure: Bool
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
    /// The caret's line from `AXRangeForLine`, or the one-line piece of text or empty line a text marker is in; x
    /// estimated by measuring the text before the caret.
    case line
    /// The last exact caret in the same field, moved by the width of what was typed since.
    case lastKnown
    /// The frame of a small (one to three line) field or paragraph. Only says which one, not where in it.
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
        /// A text shortcut: the trigger before the caret becomes the expansion (`TextShortcut`).
        case shortcut(ShortcutExpansion)
    }

    var id = UUID()
    var kind: Kind
    /// For `.completion`: the text that would be inserted at the caret (may start with a space).
    /// For `.typo`: the corrected word.
    /// For `.shortcut`: the whole expansion that replaces the trigger (placeholders filled in).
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
    case llama, apple
    /// A model the user already runs in Ollama, reached over HTTP on this Mac only (`LocalServerBackend`).
    case ollama
    /// A model loaded in LM Studio's local server, reached over HTTP on this Mac only.
    case lmStudio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .llama: return tr("Local (Llama / GGUF)")
        case .apple: return "Apple Intelligence"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        }
    }

    /// Runs in another app on this Mac (Ollama, LM Studio) rather than inside Tabbit.
    var isLocalServer: Bool { self == .ollama || self == .lmStudio }

    /// Reads a stored raw value. Unknown values (a newer build's provider, a damaged setting) fall back to the
    /// built-in llama.cpp model instead of failing.
    init(storedValue: String?) {
        self = storedValue.flatMap(ProviderKind.init(rawValue:)) ?? .llama
    }

    init(from decoder: Decoder) throws {
        self.init(storedValue: try? decoder.singleValueContainer().decode(String.self))
    }
}

/// A model picked in Settings › Models.
struct ModelChoice: Codable, Hashable {
    var provider: ProviderKind
    /// The catalog (or "custom:") ID, or the server's name for an Ollama or LM Studio model.
    var modelID: String
}

struct CompletionRequest: Equatable {
    /// Text before the caret.
    var prefix: String
    /// Text after the caret (for mid-line suggestions).
    var suffix: String
    /// Optional extra context (app name, window title, page text, on-screen text).
    var context: String?
    /// Learned names and acronyms the model should prefer.
    var vocabulary: [String]
    /// Learned and added phrases (`PhraseStore`), oldest first. Not put into the prompt: the model would steer every
    /// text towards them, and a typed phrase start is offered without the model (`PhraseMatcher`).
    var phrases: [String] = []
    /// The language detected before the caret (`LanguageDetector`); nil or English adds nothing to the prompt.
    var language: WritingLanguage? = nil
    /// Swiss spelling is on: German is written with ss, never ß.
    var swissSpelling = false
    /// Maximum number of words to suggest.
    var maxWords: Int
    var appName: String
    /// The user's name from Preferences (may be empty). Filled in where requests are built, so inference code
    /// never reads settings itself; `PromptBuilder` sanitizes it before it goes into a prompt. No default on
    /// purpose: every place that builds a request has to say whose text it is.
    var writerName: String
    /// The tone the user picked for this app or site (`WritingStyle`). Automatic adds nothing to the prompt.
    var writingStyle: WritingStyle = .automatic
    /// The user's own notes on how they write, ready for the prompt (`WritingInstructions.combined`). Empty adds nothing.
    var instructions = ""
    /// The user's own details from About me (never the name), only so the content rules (`SuggestionGuard`) and the
    /// word checks do not cut them. Never put into a prompt or sent anywhere: `PromptBuilder` and
    /// `ChatCompletionAdapter` must not read it.
    var ownFacts: [String] = []
}

// MARK: - Blocklist

struct BlockedApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}
