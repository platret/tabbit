import Foundation
import os
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether Apple's on-device model can be used, callable on every supported macOS version.
enum AppleIntelligence {
    /// A sentence for the Models page, or nil when Apple Intelligence is ready.
    static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return nil
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return tr("This Mac does not support Apple Intelligence.")
                case .appleIntelligenceNotEnabled: return tr("Turn on Apple Intelligence in System Settings to use it here.")
                case .modelNotReady: return tr("Apple Intelligence is still getting its model ready. Try again in a while.")
                @unknown default: return tr("Apple Intelligence is not available right now.")
                }
            }
        }
        #endif
        return tr("Apple Intelligence needs macOS 26 or later.")
    }

    static var isAvailable: Bool { unavailableReason == nil }
}

enum AppleIntelligenceError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): return reason
        }
    }
}

#if canImport(FoundationModels)
/// Apple's on-device model through the FoundationModels framework.
///
/// It is a chat model, so completion is phrased as an instruction and the reply is fitted onto the typed text
/// by `ChatCompletionAdapter`. Each request uses a fresh session: suggestions are independent and a growing transcript
/// would only slow them down. A new request cancels the previous one.
///
/// `@unchecked Sendable`: the only mutable state is `currentTask`, guarded by its lock.
@available(macOS 26, *)
final class AppleIntelligenceBackend: CompletionBackend, @unchecked Sendable {
    let kind = ProviderKind.apple
    let promptBuilder: PromptBuilder

    private let currentTask = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    init(promptBuilder: PromptBuilder = PromptBuilder()) {
        self.promptBuilder = promptBuilder
    }

    var isReady: Bool { SystemLanguageModel.default.isAvailable }

    func prepare() async throws {
        if let reason = AppleIntelligence.unavailableReason {
            throw AppleIntelligenceError.unavailable(reason)
        }
        // Warms the model, not a cache: every request opens a new session with its own instructions (and the
        // writer's name), so nothing here has to match a later prompt.
        LanguageModelSession(instructions: ChatCompletionAdapter.instructions(maxWords: 6, writerName: "")).prewarm()
    }

    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
        let prompt = promptBuilder.completionPrompt(for: request)
        var processor = ChatCompletionAdapter(request: request, typedText: prompt.typedText)
        if processor.showsNothing { return AsyncThrowingStream { $0.finish() } }
        let words = processor.wordLimit
        return stream(
            instructions: ChatCompletionAdapter.instructions(maxWords: words, writerName: request.writerName),
            prompt: prompt.header + prompt.typedText,
            options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: words * 3 + 8),
            process: { processor.process(cumulative: $0) },
            finish: { processor.finish() }
        )
    }

    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        var sent = ""
        return stream(
            instructions: system,
            prompt: user,
            options: GenerationOptions(temperature: 0.3, maximumResponseTokens: maxTokens),
            process: { cumulative in
                guard cumulative.hasPrefix(sent) else { return ContinuationFilter.Output(text: "", isFinished: false) }
                let delta = String(cumulative.dropFirst(sent.count))
                sent = cumulative
                return ContinuationFilter.Output(text: delta, isFinished: false)
            },
            finish: { ContinuationFilter.Output(text: "", isFinished: true) }
        )
    }

    func cancelAll() {
        currentTask.withLock { $0?.cancel() }
    }

    func unload() {
        cancelAll()
    }

    // MARK: - Streaming

    private func stream(
        instructions: String,
        prompt: String,
        options: GenerationOptions,
        process: @escaping (String) -> ContinuationFilter.Output,
        finish: @escaping () -> ContinuationFilter.Output
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(instructions: instructions)
                    var finished = false
                    for try await snapshot in session.streamResponse(to: prompt, options: options) {
                        try Task.checkCancellation()
                        let output = process(snapshot.content)
                        if !output.text.isEmpty { continuation.yield(output.text) }
                        if output.isFinished {
                            finished = true
                            break
                        }
                    }
                    try Task.checkCancellation()
                    if !finished {
                        let rest = finish()
                        if !rest.text.isEmpty { continuation.yield(rest.text) }
                    }
                    continuation.finish()
                } catch {
                    if !(error is CancellationError) {
                        self.logger.error("Apple Intelligence failed: \(error.localizedDescription, privacy: .public)")
                    }
                    continuation.finish(throwing: error)
                }
            }
            currentTask.withLock {
                $0?.cancel()
                $0 = task
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
