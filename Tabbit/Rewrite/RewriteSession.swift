import Foundation
import Observation
import os

/// One rewrite (or translation) of one selection: the chosen instruction and the streamed result. Drives the panel.
@MainActor
@Observable
final class RewriteSession {
    enum Phase: Equatable {
        case choosing
        case streaming(String)
        case done(String)
        case failed(String)
    }

    let originalText: String
    let sourceAppName: String?
    /// The user's name, so the model keeps their sign-off right (empty when unknown).
    let writerName: String
    /// The Translate row's languages in chip order (number keys 1…). Fixed for the session, so the number keys never
    /// point at another language while the panel is open.
    let offeredLanguages: [WritingLanguage]
    /// Settings › Swiss spelling: a translation into German is written with ss, never ß.
    let swissSpelling: Bool
    /// The language row shows instead of the tone chips.
    private(set) var isPickingLanguage = false
    private(set) var phase: Phase
    private(set) var lastInstruction: RewriteInstruction?
    /// Text of the "Describe a change…" field.
    var customInstruction = ""
    /// Bumped when the instruction field should take keyboard focus (the user started typing in the panel).
    private(set) var instructionFocusRequest = 0

    @ObservationIgnored private let backend: () -> CompletionBackend?
    @ObservationIgnored private let rememberLanguage: @MainActor (WritingLanguage) -> Void
    @ObservationIgnored private var generation: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Rewrite")

    /// `phase` and `lastInstruction` let previews and tests start from any state.
    /// - Parameters:
    ///   - sourceLanguage: the selection's language (`LanguageDetection.detect(selection:)`); its chip is left out. nil
    ///     offers all five.
    ///   - lastLanguage: the language translated into last time (`Preferences.translateLanguage`); its chip comes first.
    ///   - rememberLanguage: saves a chosen language for the next panel.
    init(
        originalText: String,
        sourceAppName: String?,
        backend: @escaping () -> CompletionBackend?,
        writerName: String,
        sourceLanguage: WritingLanguage? = nil,
        lastLanguage: WritingLanguage? = nil,
        swissSpelling: Bool = false,
        rememberLanguage: @escaping @MainActor (WritingLanguage) -> Void = { _ in },
        phase: Phase = .choosing,
        lastInstruction: RewriteInstruction? = nil
    ) {
        self.originalText = originalText
        self.sourceAppName = sourceAppName
        self.writerName = writerName
        self.offeredLanguages = RewriteTranslation.offeredLanguages(source: sourceLanguage, last: lastLanguage)
        self.swissSpelling = swissSpelling
        self.rememberLanguage = rememberLanguage
        self.backend = backend
        self.phase = phase
        self.lastInstruction = lastInstruction
    }

    var activeTone: RewriteTone? { lastInstruction?.tone }
    /// The language of the translation showing, if it is one.
    var activeLanguage: WritingLanguage? { lastInstruction?.translation }

    var result: String? {
        if case .done(let text) = phase { return text }
        return nil
    }

    var isStreaming: Bool {
        if case .streaming = phase { return true }
        return false
    }

    // MARK: Actions

    /// Runs a tone, with the text of the instruction field applied on top when there is any.
    func choose(_ tone: RewriteTone) {
        run(RewriteInstruction(tone: tone, custom: customInstruction))
    }

    /// Shows the language row, or the tones again.
    func toggleLanguages() {
        isPickingLanguage.toggle()
    }

    /// Translates into `language`, with the instruction field's text applied on top when there is any. The language
    /// row stays, so another language is one key away; the language is saved for the next panel.
    func translate(into language: WritingLanguage) {
        rememberLanguage(language)
        isPickingLanguage = true
        run(RewriteInstruction(translation: language, custom: customInstruction))
    }

    /// Runs the instruction field on its own.
    func submitCustomInstruction() {
        run(RewriteInstruction(tone: nil, custom: customInstruction))
    }

    func retry() {
        run(lastInstruction)
    }

    func typeIntoInstruction(_ characters: String) {
        customInstruction += characters
        instructionFocusRequest += 1
    }

    func cancel() {
        generation?.cancel()
        generation = nil
    }

    // MARK: Generation

    private func run(_ instruction: RewriteInstruction?) {
        guard let instruction else { return }
        cancel()
        lastInstruction = instruction
        guard let backend = backend(), backend.isReady else {
            phase = .failed("No model is loaded. Pick one in Settings › Models.")
            return
        }
        phase = .streaming("")
        let original = originalText
        let stream = backend.generate(
            system: RewritePrompts.system(for: instruction, writerName: writerName, swissSpelling: swissSpelling),
            user: RewritePrompts.user(text: original, instruction: instruction),
            maxTokens: RewritePrompts.maxTokens(forOriginal: original, instruction: instruction)
        )
        let translation = instruction.translation
        // Character by character, so it is safe on partial output too.
        let respell: (String) -> String = instruction.usesSwissSpelling(swissSpelling) ? SwissSpelling.applied(to:) : { $0 }
        generation = Task { [weak self] in
            var raw = ""
            do {
                for try await piece in stream {
                    raw += piece
                    guard let self, !Task.isCancelled else { return }
                    phase = .streaming(respell(RewriteOutputCleaner.clean(raw, original: original, isFinal: false,
                                                                          translation: translation)))
                }
                guard let self, !Task.isCancelled else { return }
                let text = respell(RewriteOutputCleaner.clean(raw, original: original, isFinal: true, translation: translation))
                if !text.isEmpty {
                    phase = .done(text)
                } else if RewriteOutputCleaner.isOnlyThinking(raw, original: original) {
                    phase = .failed(LocalServerError.thinkingOnly(.ollama).localizedDescription)
                } else {
                    phase = .failed(RewriteInstruction.emptyResultMessage(translating: translation != nil))
                }
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError) else { return }
                logger.error("Rewrite generation failed: \(error.localizedDescription, privacy: .public)")
                let verb = RewriteInstruction.verb(translating: translation != nil)
                phase = .failed("Couldn’t \(verb) this time. \(error.localizedDescription)")
            }
        }
    }
}
