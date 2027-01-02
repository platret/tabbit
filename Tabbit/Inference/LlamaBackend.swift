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

    /// How sure the model has to be before a suggestion is shown. Set it before requesting: `InferenceService` does for
    /// base models, tests and the evaluation too.
    var thresholds: SuggestionPolicy.Thresholds = .default
    /// How likely a number may be before no words are listed; tests measure other limits.
    var maxNumberChance = WordChoiceSearch.numberChance
    /// How well a synonym has to fit its sentence to be listed; nil lists them all. Set it before requesting, as for `thresholds`.
    var synonymFit: Float?
    /// Test-only: receives every finished completion's tokens and scores. Nil in the app, and never logged.
    var traceSink: ((CompletionTrace) -> Void)?
    /// The text under the caret's line goes into the prompt. Set it like `thresholds`.
    var readsTextBelowCaret = false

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

    func wordChoices(_ request: CompletionRequest, minChance: Float) -> AsyncThrowingStream<String, Error> {
        run { [self] job, yield in
            try runWordChoices(request, minChance: minChance, job: job, yield: yield)
        }
    }

    func synonyms(_ request: SynonymRequest) -> AsyncThrowingStream<String, Error> {
        run { [self] job, yield in
            try runSynonyms(request, job: job, yield: yield)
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
        let reused = try session.evaluate(tokens, for: .suggestion, reserving: maxTokens, isCancelled: { job.isCancelled })

        var healing = HealingConstraint(prompt.healing)
        var healingScalarsToDrop = prompt.healing.unicodeScalars.count
        var decoder = UTF8StreamDecoder()
        var generated = 0
        var endOfText = false
        let sink = traceSink
        var trace = sink.map { _ in
            CompletionTrace(prefix: request.prefix, healing: prompt.healing, promptTokens: tokens.count, reusedTokens: reused)
        }

        // Checked as a whole at the end, so nothing is shown before.
        let checksFit = thresholds.midLineFit != nil && CaretPosition.classify(prefix: request.prefix, suffix: request.suffix).midLine
        for _ in 0..<maxTokens {
            if job.isCancelled { throw CancellationError() }
            guard let (token, score) = session.nextToken(constraint: healing.isSatisfied ? nil : healing) else { break }
            if trace != nil, trace?.firstTokenMs == nil {
                trace?.firstTokenMs = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
            }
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
            if !checksFit, !output.text.isEmpty { yield(output.text) }
            if output.isFinished { break }
            if session.cachedTokenCount >= session.contextLength { break }
            try session.append(token)
        }
        if !filter.isFinished {
            let rest = filter.finish(endOfText: endOfText)
            if !checksFit, !rest.text.isEmpty { yield(rest.text) }
        }
        if checksFit, let needed = thresholds.midLineFit, !filter.emittedText.isEmpty,
           !MidLineFit.endsSentenceTooEarly(filter.emittedText, before: request.suffix) {
            let fit = try midLineFit(of: filter.emittedText, prompt: prompt.text + prompt.healing, suffix: request.suffix,
                                     session: session, job: job)
            trace?.fit = fit
            if fit >= needed { yield(filter.emittedText) }
        }
        if var trace, let sink {
            trace.endOfText = endOfText
            trace.shown = filter.emittedText
            trace.stopReason = filter.stopReason?.rawValue
            sink(trace)
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        logger.debug("Completion: \(tokens.count) prompt tokens (\(reused) reused), \(generated) generated, \(elapsed, format: .fixed(precision: 0)) ms")
    }

    /// How much likelier (average log chance per token) the text after the caret is with `inserted` in front of it.
    private func midLineFit(of inserted: String, prompt: String, suffix: String, session: LlamaSession, job: Job) throws -> Float {
        func chance(_ inserted: String) throws -> Float {
            let (head, tail) = MidLineFit.texts(before: prompt, inserted: inserted, after: suffix)
            let next = try session.tokenize(tail, addSpecial: false, parseSpecial: false).prefix(MidLineFit.tokens)
            guard !next.isEmpty else { return 0 }
            let tokens = TokenWindow.fit(try session.tokenize(head, addSpecial: true, parseSpecial: false),
                                         limit: session.contextLength - MidLineFit.tokens - 1, keepingFirst: 1)
            try session.evaluate(tokens, for: .suggestion, reserving: MidLineFit.tokens, isCancelled: { job.isCancelled })
            var sum: Float = 0
            for (index, token) in next.enumerated() {
                sum += session.logChance(of: token)
                if index < next.count - 1 { try session.append(token) }
            }
            return sum / Float(next.count)
        }
        return try chance(inserted) - chance("")
    }

    // MARK: - Word choices

    /// The prompt is the one the suggestion came from, so it is still cached and each step only reads the few tokens
    /// of the word being tried.
    private func runWordChoices(_ request: CompletionRequest, minChance: Float, job: Job, yield: (String) -> Void) throws {
        guard let session else { throw LlamaError.notLoaded }
        let started = DispatchTime.now()
        let prompt = promptBuilder.completionPrompt(for: request)
        let search = WordChoiceSearch(minChance: minChance, maxNumberChance: maxNumberChance)
        let tokens = TokenWindow.fit(
            try session.tokenize(prompt.text, addSpecial: true, parseSpecial: false),
            limit: session.contextLength - search.maxSteps - 1, keepingFirst: 1
        )
        let words = try search.words(healing: prompt.healing) { path, constraint in
            try session.evaluate(tokens + path, for: .suggestion, reserving: 0, isCancelled: { job.isCancelled })
            return session.nextTokens(WordChoiceSearch.breadth, constraint: constraint).map {
                WordChoiceSearch.Next(token: $0.token, bytes: Array(session.piece($0.token)), probability: $0.probability,
                                      endsText: session.isEndOfGeneration($0.token))
            }
        }
        words.forEach(yield)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        logger.debug("Word choices: \(words.count) in \(elapsed, format: .fixed(precision: 0)) ms")
    }

    // MARK: - Synonyms

    /// Examples and a continuation, not a chat turn: base models know no other way, and chat models manage it too.
    private func runSynonyms(_ request: SynonymRequest, job: Job, yield: (String) -> Void) throws {
        guard let session else { throw LlamaError.notLoaded }
        let tokens = TokenWindow.fit(
            try session.tokenize(Synonyms.prompt(request), addSpecial: true, parseSpecial: false),
            limit: session.contextLength - Synonyms.maxTokens - 1, keepingFirst: 1
        )
        try session.evaluate(tokens, for: .rewrite, reserving: Synonyms.maxTokens, isCancelled: { job.isCancelled })
        let language = LanguageDetection.bestGuess(request.sentence) ?? .english
        let limit = SynonymFit.languages.contains(language) ? synonymFit : nil
        var decoder = UTF8StreamDecoder()
        var answer = ""
        /// The log chance of each word of the answer, in order.
        var chances: [Float] = [0]
        for _ in 0..<Synonyms.maxTokens {
            if job.isCancelled { throw CancellationError() }
            guard let (token, score) = session.nextToken(constraint: nil), !session.isEndOfGeneration(token) else { break }
            let text = decoder.decode(session.piece(token))
            if limit == nil, !text.isEmpty { yield(text) }
            if text.contains(where: \.isNewline) { break }
            answer += text
            if text.contains(where: Synonyms.isSeparator) {
                chances += Array(repeating: 0, count: text.filter(Synonyms.isSeparator).count)
            } else {
                chances[chances.count - 1] += log(max(score.p, 1e-6))
            }
            try session.append(token)
        }
        guard let limit else { return }
        let words = try fittingSynonyms(answer, chances: chances, limit: limit, request: request, session: session, job: job)
        yield(words.joined(separator: ", "))
    }

    /// The words of the answer that read well in the sentence, German adjectives with the ending that reads best.
    private func fittingSynonyms(
        _ answer: String, chances: [Float], limit: Float, request: SynonymRequest, session: LlamaSession, job: Job
    ) throws -> [String] {
        // The start is the prompt's, so the examples are still cached.
        let head = String(Synonyms.prompt(request).dropLast(Synonyms.question(request).count)) + "Sentence:"
            + (request.before.isEmpty ? "" : " " + request.before)
        let start = try session.tokenize(head, addSpecial: true, parseSpecial: false)
        let after = try session.tokenize(request.after, addSpecial: false, parseSpecial: false).prefix(SynonymFit.tokens)
        /// Nil as soon as `isWorthIt` says no: chances only fall, so a form that is behind never catches up.
        func measure(_ word: String, while isWorthIt: (SynonymFit.Chances) -> Bool = { _ in true }) throws -> SynonymFit.Chances? {
            let own = try session.tokenize(" " + word, addSpecial: false, parseSpecial: false)
            try session.evaluate(start, for: .rewrite, reserving: own.count + after.count, isCancelled: { job.isCancelled })
            var result = SynonymFit.Chances(word: 0, after: 0)
            for token in own {
                result.word += session.logChance(of: token)
                guard isWorthIt(result) else { return nil }
                try session.append(token)
            }
            for (index, token) in after.enumerated() {
                result.after += session.logChance(of: token)
                guard isWorthIt(result) else { return nil }
                if index < after.count - 1 { try session.append(token) }
            }
            return result
        }
        guard start.count + Synonyms.maxTokens + after.count < session.contextLength else { return [] }
        guard let own = try measure(request.word) else { return [] }
        var seen: Set<String> = []
        var words: [String] = []
        for (part, listed) in zip(answer.split(omittingEmptySubsequences: false, whereSeparator: Synonyms.isSeparator), chances) {
            guard let word = Synonyms.parse(String(part), for: request, swissSpelling: false).first, seen.insert(word.lowercased()).inserted
            else { continue }
            func score(_ chances: SynonymFit.Chances) -> Float { SynonymFit.score(chances, own: own, listed: listed) }
            var best: String?
            var bestScore = limit
            // The word as listed comes last: where there are other forms, it has the wrong ending and is ruled out soonest.
            for form in SynonymFit.otherForms(of: word, for: request) + [word] {
                guard let chances = try measure(form, while: { score($0) > bestScore }) else { continue }
                best = form
                bestScore = score(chances)
            }
            guard let best, best == word || Synonyms.canReplace(best, in: request) && seen.insert(best.lowercased()).inserted
            else { continue }
            words.append(best)
            if words.count == Synonyms.maxListed { break }
        }
        return words
    }

    // MARK: - Chat

    private func runChat(system: String, user: String, maxTokens: Int, job: Job, yield: (String) -> Void) throws {
        guard let session else { throw LlamaError.notLoaded }
        let prompt = try session.chatPrompt(system: system, user: user)
        // Templates that already write the BOS marker must not get a second one from the tokenizer.
        let addBOS = !(session.beginningOfSequenceText.map(prompt.hasPrefix) ?? false)
        let tokens = try session.tokenize(prompt, addSpecial: addBOS, parseSpecial: true)
        let maxTokens = try TokenWindow.replyRoom(prompt: tokens.count, wanted: maxTokens, context: session.contextLength)
        try session.evaluate(tokens, for: .rewrite, reserving: maxTokens, isCancelled: { job.isCancelled })

        let sampler = Self.makeChatSampler(vocabularySize: session.vocabularySize)
        defer { llama_sampler_free(sampler) }
        var decoder = UTF8StreamDecoder()
        for _ in 0..<maxTokens {
            if job.isCancelled { throw CancellationError() }
            let token = session.sample(with: sampler)
            if session.isEndOfGeneration(token) { return }
            let text = decoder.decode(session.piece(token))
            if !text.isEmpty { yield(text) }
            if session.cachedTokenCount >= session.contextLength { break }
            try session.append(token)
        }
        throw RewriteLimitError.cutOff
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
    /// The prompt's length, and how much of it was still in the cache. nil in traces recorded before these were kept.
    var promptTokens: Int?
    var reusedTokens: Int?
    /// From the start of the work to the first token, the prompt read included.
    var firstTokenMs: Double?
    var steps: [Step] = []
    /// The model ended on its own rather than running out of tokens or being cut.
    var endOfText = false
    var shown = ""
    var stopReason: String?
    /// Mid-line only: `MidLineFit` of what was shown.
    var fit: Float?
}
