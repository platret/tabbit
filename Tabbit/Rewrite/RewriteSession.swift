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
    /// Settings › Swiss spelling: translations into German and rewrites get ss (`RewriteInstruction.respelled`).
    let swissSpelling: Bool
    /// Settings › British spelling: a translation into English is spelled the British way.
    let britishSpelling: Bool
    /// The presets that show, in chip order, as they were when the panel opened. Fixed for the session like the
    /// languages, so a preset saved meanwhile never moves the number keys.
    let presets: [RewritePreset]
    /// The language row shows instead of the preset chips.
    private(set) var isPickingLanguage = false
    private(set) var phase: Phase
    private(set) var lastInstruction: RewriteInstruction?
    /// What the finished rewrite changed. nil while there is no result, for a translation (every word is new) and for
    /// texts too long to compare.
    private(set) var changes: RewriteChanges?
    /// The Changes / Result switch as the user left it.
    private var prefersChanges: Bool
    /// The switch for a rewrite that is mostly new. It starts on the plain result every time and is not remembered.
    private var showsMostlyNewChanges = false
    /// Text of the "Describe a change…" field.
    var customInstruction = ""
    /// Bumped when the instruction field should take keyboard focus (the user started typing in the panel, or is done
    /// naming a preset).
    private(set) var instructionFocusRequest = 0
    /// The preset being named from the instruction field ("Save as preset"); nil while the name row is closed.
    private var presetDraft: RewritePresetEditing.Draft?
    /// A preset was just saved: the panel says so for a moment.
    private(set) var showsPresetSaved = false

    @ObservationIgnored private let backend: () -> CompletionBackend?
    @ObservationIgnored private let loadBackend: (@MainActor () async throws -> CompletionBackend)?
    @ObservationIgnored private let rememberLanguage: @MainActor (WritingLanguage) -> Void
    @ObservationIgnored private let rememberShowChanges: @MainActor (Bool) -> Void
    @ObservationIgnored private let savedPresets: @MainActor () -> [RewritePreset]
    @ObservationIgnored private let savePresets: @MainActor ([RewritePreset]) -> Void
    @ObservationIgnored private var generation: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Rewrite")

    /// `phase` and `lastInstruction` let previews and tests start from any state.
    /// - Parameters:
    ///   - backend: the model to use right now, nil while none is ready.
    ///   - loadBackend: waits for the model when none is ready; nil fails at once instead.
    ///   - sourceLanguage: the selection's language (`LanguageDetection.detect(selection:)`); its chip is left out. nil
    ///     offers all five.
    ///   - lastLanguage: the language translated into last time (`Preferences.translateLanguage`); its chip comes first.
    ///   - rememberLanguage: saves a chosen language for the next panel.
    ///   - showChanges: the Changes / Result switch as it was last time (`Preferences.showRewriteChanges`).
    ///   - rememberShowChanges: saves the switch for the next panel.
    ///   - savedPresets: the user's whole list (`Preferences.rewritePresets`), hidden ones included.
    ///   - savePresets: stores that list after "Save as preset".
    init(
        originalText: String,
        sourceAppName: String?,
        backend: @escaping () -> CompletionBackend?,
        loadBackend: (@MainActor () async throws -> CompletionBackend)? = nil,
        writerName: String,
        sourceLanguage: WritingLanguage? = nil,
        lastLanguage: WritingLanguage? = nil,
        swissSpelling: Bool = false,
        britishSpelling: Bool = false,
        rememberLanguage: @escaping @MainActor (WritingLanguage) -> Void = { _ in },
        showChanges: Bool = true,
        rememberShowChanges: @escaping @MainActor (Bool) -> Void = { _ in },
        savedPresets: @escaping @MainActor () -> [RewritePreset] = { RewritePreset.defaults },
        savePresets: @escaping @MainActor ([RewritePreset]) -> Void = { _ in },
        phase: Phase = .choosing,
        lastInstruction: RewriteInstruction? = nil
    ) {
        self.originalText = originalText
        self.sourceAppName = sourceAppName
        self.writerName = writerName
        self.offeredLanguages = RewriteTranslation.offeredLanguages(source: sourceLanguage, last: lastLanguage)
        self.swissSpelling = swissSpelling
        self.britishSpelling = britishSpelling
        self.rememberLanguage = rememberLanguage
        self.prefersChanges = showChanges
        self.rememberShowChanges = rememberShowChanges
        self.presets = savedPresets().filter { !$0.isHidden }
        self.savedPresets = savedPresets
        self.savePresets = savePresets
        self.backend = backend
        self.loadBackend = loadBackend
        self.phase = phase
        self.lastInstruction = lastInstruction
        if case .done(let text) = phase { compare(with: text) }
    }

    /// The chip the result showing came from, if it is one.
    var activePreset: RewritePreset.ID? { lastInstruction?.presetID }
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

    // MARK: Changes

    /// There is something to switch between: a finished rewrite that differs from the selection.
    var canShowChanges: Bool { changes?.isEmpty == false }

    /// The result shows with its changes marked instead of plain.
    var showsChanges: Bool {
        get {
            guard let changes, !changes.isEmpty else { return false }
            return changes.isMostlyNew ? showsMostlyNewChanges : prefersChanges
        }
        set {
            guard let changes, !changes.isEmpty else { return }
            if changes.isMostlyNew {
                showsMostlyNewChanges = newValue
            } else {
                prefersChanges = newValue
                rememberShowChanges(newValue)
            }
        }
    }

    private func compare(with text: String) {
        changes = lastInstruction?.translation == nil ? RewriteChanges(from: originalText, to: text) : nil
        showsMostlyNewChanges = false
    }

    // MARK: Actions

    /// Runs a preset, with the text of the instruction field applied on top when there is any. Translate shows its
    /// languages instead.
    func choose(_ id: RewritePreset.ID) {
        guard let preset = presets.first(where: { $0.id == id }) else { return }
        guard id != .translate else { return toggleLanguages() }
        run(RewriteInstruction(preset: preset, custom: customInstruction))
    }

    /// Shows the language row, or the presets again.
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

    // MARK: Save as preset

    /// The instruction field holds something to save.
    var canSaveAsPreset: Bool { !RewritePresetRules.cleanPrompt(customInstruction).isEmpty && !isNamingPreset && !showsPresetSaved }

    var isNamingPreset: Bool { presetDraft != nil }

    /// Text of the name field.
    var presetName: String {
        get { presetDraft?.name ?? "" }
        set { presetDraft?.name = newValue }
    }

    /// What stands in the way of saving, as far as it is worth saying already.
    var presetProblem: RewritePresetRules.Problem? {
        presetToSave?.visibleProblems(in: savedPresets()).first
    }

    /// The prompt is only ever the instruction field's text, never the selection.
    private var presetToSave: RewritePresetEditing.Draft? {
        guard var draft = presetDraft else { return nil }
        draft.prompt = customInstruction
        return draft
    }

    func startNamingPreset() {
        guard canSaveAsPreset else { return }
        presetDraft = RewritePresetEditing.Draft()
    }

    func cancelNamingPreset() {
        endNamingPreset()
    }

    /// Adds the instruction under the typed name at the end of the user's list. It shows the next time the panel opens.
    func saveAsPreset() {
        guard let draft = presetToSave else { return }
        guard let saved = RewritePresetEditing.saving(draft, into: savedPresets()) else {
            presetDraft?.triedToSave = true
            return
        }
        savePresets(saved)
        endNamingPreset()
        showsPresetSaved = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.showsPresetSaved = false
        }
    }

    /// Closes the name row. The keyboard goes back to the instruction, or Return would replace the selection with an
    /// older result instead of running the instruction.
    private func endNamingPreset() {
        presetDraft = nil
        instructionFocusRequest += 1
    }

    // MARK: Generation

    private func run(_ instruction: RewriteInstruction?) {
        guard let instruction else { return }
        cancel()
        lastInstruction = instruction
        changes = nil
        let ready = backend().flatMap { $0.isReady ? $0 : nil }
        guard ready != nil || loadBackend != nil else {
            phase = .failed("No model is loaded. Pick one in Settings › Models.")
            return
        }
        phase = .streaming("")
        let original = originalText
        let generate = { [writerName, swissSpelling] (backend: CompletionBackend) in
            backend.generate(
                system: RewritePrompts.system(for: instruction, writerName: writerName, swissSpelling: swissSpelling),
                user: RewritePrompts.user(text: original, instruction: instruction),
                maxTokens: RewritePrompts.maxTokens(forOriginal: original, instruction: instruction)
            )
        }
        let started = ready.map(generate)
        let translation = instruction.translation
        // Safe on partial output too: the whole text is drawn again each time.
        let respell: (String) -> String = { [swissSpelling, britishSpelling] in
            instruction.respelled($0, original: original, swiss: swissSpelling, british: britishSpelling)
        }
        generation = Task { [weak self, loadBackend] in
            var raw = ""
            do {
                let stream: AsyncThrowingStream<String, Error>
                if let started {
                    stream = started
                } else if let loadBackend {
                    let backend = try await loadBackend()
                    try Task.checkCancellation()
                    stream = generate(backend)
                } else {
                    return
                }
                for try await piece in stream {
                    raw += piece
                    guard let self, !Task.isCancelled else { return }
                    phase = .streaming(respell(RewriteOutputCleaner.clean(raw, original: original, isFinal: false,
                                                                          translation: translation)))
                }
                guard let self, !Task.isCancelled else { return }
                let text = respell(RewriteOutputCleaner.clean(raw, original: original, isFinal: true, translation: translation))
                if !text.isEmpty {
                    compare(with: text)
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
