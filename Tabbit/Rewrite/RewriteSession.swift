import Foundation
import Observation
import os

/// One rewrite of one selection: the chosen instruction and the streamed result. Drives the panel.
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
    private(set) var phase: Phase
    private(set) var lastInstruction: RewriteInstruction?
    /// Text of the "Describe a change…" field.
    var customInstruction = ""
    /// Bumped when the instruction field should take keyboard focus (the user started typing in the panel).
    private(set) var instructionFocusRequest = 0

    @ObservationIgnored private let backend: () -> CompletionBackend?
    @ObservationIgnored private var generation: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Rewrite")

    /// `phase` and `lastInstruction` let previews and tests start from any state.
    init(
        originalText: String,
        sourceAppName: String?,
        backend: @escaping () -> CompletionBackend?,
        writerName: String,
        phase: Phase = .choosing,
        lastInstruction: RewriteInstruction? = nil
    ) {
        self.originalText = originalText
        self.sourceAppName = sourceAppName
        self.writerName = writerName
        self.backend = backend
        self.phase = phase
        self.lastInstruction = lastInstruction
    }

    var activeTone: RewriteTone? { lastInstruction?.tone }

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
            system: RewritePrompts.system(for: instruction, writerName: writerName),
            user: RewritePrompts.user(text: original),
            maxTokens: RewritePrompts.maxTokens(forOriginal: original, instruction: instruction)
        )
        generation = Task { [weak self] in
            var raw = ""
            do {
                for try await piece in stream {
                    raw += piece
                    guard let self, !Task.isCancelled else { return }
                    phase = .streaming(RewriteOutputCleaner.clean(raw, original: original, isFinal: false))
                }
                guard let self, !Task.isCancelled else { return }
                let text = RewriteOutputCleaner.clean(raw, original: original, isFinal: true)
                if !text.isEmpty {
                    phase = .done(text)
                } else if RewriteOutputCleaner.isOnlyThinking(raw, original: original) {
                    phase = .failed(LocalServerError.thinkingOnly(.ollama).localizedDescription)
                } else {
                    phase = .failed("The model came back empty. Try again or pick another tone.")
                }
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError) else { return }
                logger.error("Rewrite generation failed: \(error.localizedDescription, privacy: .public)")
                phase = .failed("Couldn’t rewrite this time. \(error.localizedDescription)")
            }
        }
    }
}
