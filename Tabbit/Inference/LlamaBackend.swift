import Foundation
import llama
import os

/// A GGUF model run by llama.cpp on the GPU.
///
/// Completion is plain-text continuation of a `PromptBuilder` prompt, not a chat turn. Both were measured on
/// Gemma 4 E2B (`InferenceBenchmarkTests`): equally fast once warm (50–70 ms for six words), but chat replies
/// cannot finish a half-typed word ("next wee" → "See you soon") and drift from the writer's phrasing, while
/// continuation with token healing completes it ("k."). Continuation also keeps the typed text at the very end
/// of the prompt, so the KV cache is reused on every keystroke.
///
/// All llama.cpp calls run on one serial queue; a new request cancels the previous one, which stops within
/// one token.
///
/// `@unchecked Sendable`: `session` is confined to `queue`, everything else is immutable or behind `state`.
final class LlamaBackend: CompletionBackend, @unchecked Sendable {
    let kind = ProviderKind.llama
    let modelURL: URL
    let promptBuilder: PromptBuilder

    private let queue = DispatchQueue(label: "app.tabbit.Tabbit.llama", qos: .userInitiated)
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")
    private let state = OSAllocatedUnfairLock(initialState: SharedState())
    /// Only touched on `queue`.
    private var session: LlamaSession?

    /// How sure the model has to be before a suggestion is shown. Tests and the evaluation set it before requesting;
    /// the app keeps the default.
    var thresholds: SuggestionPolicy.Thresholds = .default
    /// Test-only: receives every finished completion's tokens and scores. Nil in the app, and never logged.
    var traceSink: ((CompletionTrace) -> Void)?

    private struct SharedState {
        var isLoaded = false
        var currentJob: Job?
    }

    init(modelURL: URL, promptBuilder: PromptBuilder = PromptBuilder()) {
        self.modelURL = modelURL
        self.promptBuilder = promptBuilder
    }

    var isReady: Bool { state.withLock { $0.isLoaded } }

    func prepare() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    if session == nil {
                        let start = Date()
                        session = try LlamaSession(modelURL: modelURL)
                        state.withLock { $0.isLoaded = true }
                        logger.info("Loaded \(self.modelURL.lastPathComponent, privacy: .public) in \(Date().timeIntervalSince(start), format: .fixed(precision: 2)) s")
                    }
                    continuation.resume()
                } catch {
                    logger.error("Model load failed: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
        run { [self] job, yield in
            try runCompletion(request, job: job, yield: yield)
        }
    }

    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        run { [self] job, yield in
            try runChat(system: system, user: user, maxTokens: maxTokens, job: job, yield: yield)
        }
    }

    func cancelAll() {
        state.withLock { $0.currentJob?.cancel() }
    }

    /// Frees the model and its GPU memory. Blocks until a running generation has stopped (at most one token).
    func unload() {
        state.withLock {
            $0.currentJob?.cancel()
            $0.isLoaded = false
        }
        queue.sync { session = nil }
    }

    // MARK: - Jobs

    /// Cancellation flag shared between the caller's stream and the work on the queue.
    private final class Job: @unchecked Sendable {
        private let flag = OSAllocatedUnfairLock(initialState: false)
        var isCancelled: Bool { flag.withLock { $0 } }
        func cancel() { flag.withLock { $0 = true } }
    }

    private func run(
        _ work: @escaping (Job, (String) -> Void) throws -> Void
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let job = Job()
            state.withLock {
                $0.currentJob?.cancel()
                $0.currentJob = job
            }
            continuation.onTermination = { _ in job.cancel() }
            queue.async {
                do {
                    guard !job.isCancelled else { throw CancellationError() }
                    try work(job) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    // MARK: - Completion

    private func runCompletion(_ request: CompletionRequest, job: Job, yield: (String) -> Void) throws {
        guard let session else { throw LlamaError.notLoaded }
        let started = DispatchTime.now()
        let prompt = promptBuilder.completionPrompt(for: request)
        var filter = ContinuationFilter(request: request, healing: prompt.healing, thresholds: thresholds, scored: true)
        if filter.isFinished { return }
        let maxTokens = filter.wordLimit * 3 + 4 + prompt.healing.utf8.count
        let budget = session.contextLength - maxTokens - 1
        let tokens = TokenWindow.fit(
            try session.tokenize(prompt.text, addSpecial: true, parseSpecial: false),
            limit: budget, keepingFirst: 1
        )
        try session.evaluate(tokens, isCancelled: { job.isCancelled })

        var healing = HealingConstraint(prompt.healing)
        var healingScalarsToDrop = prompt.healing.unicodeScalars.count
        var decoder = UTF8StreamDecoder()
        var generated = 0
        var endOfText = false
        let sink = traceSink
        var trace = sink.map { _ in CompletionTrace(prefix: request.prefix, healing: prompt.healing) }

        for _ in 0..<maxTokens {
            if job.isCancelled { throw CancellationError() }
            guard let (token, score) = session.nextToken(constraint: healing.isSatisfied ? nil : healing) else { break }
            if session.isEndOfGeneration(token) {
                endOfText = true
                break
            }
            let bytes = session.piece(token)
            healing.consume(bytes)
            generated += 1

            var text = decoder.decode(bytes)
            if healingScalarsToDrop > 0 {
                let dropped = min(healingScalarsToDrop, text.unicodeScalars.count)
                text = String(text.unicodeScalars.dropFirst(dropped))
                healingScalarsToDrop -= dropped
            }
            // Healing-only pieces are fed as "" with their score: the forced part counts towards the first word.
            trace?.steps.append(CompletionTrace.Step(text: text, score: score))
            let output = filter.feed(text, score: score)
            if !output.text.isEmpty { yield(output.text) }
            if output.isFinished { break }
            if session.cachedTokenCount >= session.contextLength { break }
            try session.append(token)
        }
        if !filter.isFinished {
            let rest = filter.finish(endOfText: endOfText)
            if !rest.text.isEmpty { yield(rest.text) }
        }
        if var trace, let sink {
            trace.endOfText = endOfText
            trace.shown = filter.emittedText
            trace.stopReason = filter.stopReason?.rawValue
            sink(trace)
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        logger.debug("Completion: \(tokens.count) prompt tokens, \(generated) generated, \(elapsed, format: .fixed(precision: 0)) ms")
    }

    // MARK: - Chat

    private func runChat(system: String, user: String, maxTokens: Int, job: Job, yield: (String) -> Void) throws {
        guard let session else { throw LlamaError.notLoaded }
        let maxTokens = min(maxTokens, session.contextLength / 2)
        let prompt = try session.chatPrompt(system: system, user: user)
        // Templates that already write the BOS marker must not get a second one from the tokenizer.
        let addBOS = !(session.beginningOfSequenceText.map(prompt.hasPrefix) ?? false)
        let budget = session.contextLength - maxTokens - 1
        let tokens = TokenWindow.fit(
            try session.tokenize(prompt, addSpecial: addBOS, parseSpecial: true),
            limit: budget, keepingFirst: 1
        )
        try session.evaluate(tokens, isCancelled: { job.isCancelled })

        let sampler = Self.makeChatSampler(vocabularySize: session.vocabularySize)
        defer { llama_sampler_free(sampler) }
        var decoder = UTF8StreamDecoder()
        for _ in 0..<maxTokens {
            if job.isCancelled { throw CancellationError() }
            let token = session.sample(with: sampler)
            if session.isEndOfGeneration(token) { break }
            let text = decoder.decode(session.piece(token))
            if !text.isEmpty { yield(text) }
            if session.cachedTokenCount >= session.contextLength { break }
            try session.append(token)
        }
    }

    /// Low temperature keeps rewrites faithful; the mild repetition penalty prevents loops.
    private static func makeChatSampler(vocabularySize: Int32) -> UnsafeMutablePointer<llama_sampler> {
        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())!
        llama_sampler_chain_add(chain, llama_sampler_init_penalties(vocabularySize, 64, 1.1, 0, 0))
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.9, 1))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.3))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32(LLAMA_DEFAULT_SEED)))
        return chain
    }
}

/// What one completion generated, token by token, for offline tuning of `SuggestionPolicy` (tests only).
struct CompletionTrace: Codable {
    struct Step: Codable {
        /// The token's text as fed to `ContinuationFilter` (healing text removed).
        var text: String
        var score: TokenScore
    }

    var prefix: String
    var healing: String
    var steps: [Step] = []
    /// The model ended on its own rather than running out of tokens or being cut.
    var endOfText = false
    var shown = ""
    var stopReason: String?
}
