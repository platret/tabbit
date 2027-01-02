import AppKit
import ApplicationServices

// Interfaces between modules. Keep these stable: every module codes against them,
// and App/AppServices.swift wires the concrete implementations together.

/// Global keyboard watcher (CGEventTap). Calls `onKey` synchronously on the main thread for every key down.
@MainActor
protocol KeyMonitoring: AnyObject {
    var onKey: ((KeyStroke) -> KeyDecision)? { get set }
    /// Mouse clicks, scrolls, app switches and a change of window: the caret may have moved, so the engine hides suggestions.
    var onCaretMayHaveMoved: (() -> Void)? { get set }
    /// A left click, delivered right after `onCaretMayHaveMoved` for the same click: focus may have moved to another field.
    var onClick: (() -> Void)? { get set }
    var isRunning: Bool { get }
    /// Returns false if the tap could not be created (missing permission).
    @discardableResult func start() -> Bool
    func stop()
}

/// Reads the focused text field through the Accessibility API.
@MainActor
protocol FocusReading: AnyObject {
    /// nil when no editable text element is focused. On a site Tabbit is turned off for it comes back without text or caret.
    func snapshot() -> FieldSnapshot?
    /// The same with the text, on a blocked site too: only for what the user asks for there, a rewrite of the selection.
    func requestedSnapshot() -> FieldSnapshot?
    /// The same read right after a key, when the app may not have applied it yet: what it does not find then says nothing
    /// about later reads.
    func earlySnapshot() -> FieldSnapshot?
    func frontmostApp() -> (bundleID: String, name: String)?
    /// Host of the frontmost browser tab, if the frontmost app is a browser.
    func frontmostBrowserHost() -> String?
    /// The app in front was asked for its text boxes a moment ago, so a missing caret may still come.
    var isCaretComing: Bool { get }
    /// The caret may have moved without typing (click, scroll, app switch): drop any caret estimate.
    func forgetCaretEstimate()
    /// The text of a field's visible label, read only when asked; nil when it has none. Never logged or stored.
    func fieldLabel(of element: AXUIElement) -> String?
    /// A cheap look at the focused field (one batched read: its hints and how many characters it holds), for a
    /// click that may have put the caret in an empty form field. nil when no editable text element is focused.
    func glance() -> FieldGlance?
}

extension FocusReading {
    func earlySnapshot() -> FieldSnapshot? { snapshot() }
    func requestedSnapshot() -> FieldSnapshot? { snapshot() }
    var isCaretComing: Bool { false }
    func forgetCaretEstimate() {}
    func fieldLabel(of element: AXUIElement) -> String? { nil }
    func glance() -> FieldGlance? {
        snapshot().map { field in
            FieldGlance(element: field.element, hints: field.hints,
                        characterCount: (field.textBeforeCaret + field.selectedText + field.textAfterCaret).count,
                        isSecure: field.isSecure)
        }
    }
}

/// Puts text into the focused field.
@MainActor
protocol TextInserting: AnyObject {
    @discardableResult func insert(_ text: String, into field: FieldSnapshot) -> Bool
    @discardableResult func deleteBackward(_ count: Int, in field: FieldSnapshot) -> Bool
    @discardableResult func replaceSelection(with text: String, in field: FieldSnapshot) -> Bool
}

/// Draws suggestions next to the caret.
@MainActor
protocol SuggestionPresenting: AnyObject {
    var isVisible: Bool { get }
    func show(_ suggestion: Suggestion, for field: FieldSnapshot)
    /// Update after the user typed characters that match the start of the suggestion (no new model call).
    func update(remainingText: String, for field: FieldSnapshot)
    /// Lists numbered next words with the suggestion on screen, or on their own at the caret of `field`; an empty list
    /// takes them away. `show`, `update` and `hide` take them away too. False when the user cannot see them.
    @discardableResult func showChoices(_ words: [String], for field: FieldSnapshot?) -> Bool
    /// The numbered next words are where the user can see them.
    var areChoicesVisible: Bool { get }
    func hide()
}

extension SuggestionPresenting {
    var areChoicesVisible: Bool { false }
    @discardableResult func showChoices(_ words: [String], for field: FieldSnapshot?) -> Bool { false }
    @discardableResult func showChoices(_ words: [String]) -> Bool { showChoices(words, for: nil) }
}

/// A local language model.
protocol CompletionBackend: AnyObject {
    var kind: ProviderKind { get }
    var isReady: Bool { get }
    /// Requests carry the text under the caret's line in the same field (`ContextAssembler.adding(textBelowCaret:to:)`).
    var readsTextBelowCaret: Bool { get }
    /// Load the selected model. Safe to call repeatedly.
    func prepare() async throws
    /// Continue the text. Streams text pieces; finishes at the word limit, a newline or end of sentence.
    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error>
    /// The likeliest next words, likeliest first, each as it would be inserted at the caret. None when the
    /// chance that one of them is right is below `minChance`, or when a number is likely.
    func wordChoices(_ request: CompletionRequest, minChance: Float) -> AsyncThrowingStream<String, Error>
    /// Synonyms for a word in its sentence, as one line of text for `Synonyms.parse`.
    func synonyms(_ request: SynonymRequest) -> AsyncThrowingStream<String, Error>
    /// Chat-style generation (used for rewriting).
    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error>
    func cancelAll()
    func unload()
}

extension CompletionBackend {
    /// Only for the models it was measured with (`ModelCatalog.modelsReadingBelowCaret`).
    var readsTextBelowCaret: Bool { false }

    /// None: only the built-in models tell how likely each word is.
    func wordChoices(_ request: CompletionRequest, minChance: Float) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func synonyms(_ request: SynonymRequest) -> AsyncThrowingStream<String, Error> {
        generate(system: Synonyms.system, user: Synonyms.question(request), maxTokens: Synonyms.maxTokens)
    }
}

/// Extra context for the model: page text, on-screen text, window title.
@MainActor
protocol ContextProviding: AnyObject {
    func context(for field: FieldSnapshot) async -> ContextAnswer
}

/// What a context lookup found in its time box.
struct ContextAnswer: Equatable, Sendable {
    var text: String?
    /// False when a source (page text or the screen) missed the time box and is still loading: asking again a
    /// little later may bring more.
    var isComplete = true
}

/// Counts only. Never stores text.
@MainActor
protocol StatsRecording: AnyObject {
    func recordSuggestionShown(words: Int, app: String)
    func recordAccepted(words: Int, keystrokesSaved: Int, app: String)
    func recordTypedWords(_ count: Int, app: String)
    func recordTypoOffered(app: String)
    func recordTypoAccepted(app: String)
}
