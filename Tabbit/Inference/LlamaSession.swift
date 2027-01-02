import Accelerate
import Foundation
import llama
import os

enum LlamaError: LocalizedError {
    case modelLoadFailed(String)
    case contextCreationFailed
    case tokenizationFailed
    case decodeFailed(Int32)
    case chatTemplateUnavailable
    case notLoaded

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let name): return tr("Could not load the model file \(name).")
        case .contextCreationFailed: return tr("Could not set up the model on this Mac (out of memory?).")
        case .tokenizationFailed: return tr("The model could not read the text.")
        case .decodeFailed(let code): return tr("The model stopped with error \(code).")
        case .chatTemplateUnavailable: return tr("This model has no chat format, so it cannot rewrite text.")
        case .notLoaded: return tr("The model is not loaded.")
        }
    }
}

/// One loaded llama.cpp model and context, whose KV cache is reused between requests (`PromptMemory`).
///
/// Not thread-safe: `LlamaBackend` only touches it from its serial queue.
final class LlamaSession {
    static let contextSize: UInt32 = 4096
    private static let batchSize: UInt32 = 512

    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    private let batch: OpaquePointer
    private let pieces: TokenPieceTable
    let vocabularySize: Int32
    /// One float per vocabulary entry, reused for the softmax behind every `nextToken` score.
    private let probabilityScratch: UnsafeMutablePointer<Float>

    /// The prompts whose keys and values are in the cache.
    private var prompts: PromptMemory

    /// `keepsBothPrompts` is only off in tests, which compare against a memory for one prompt.
    init(modelURL: URL, keepsBothPrompts: Bool = true) throws {
        LlamaRuntime.initializeOnce()

        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = -1
        guard let model = llama_model_load_from_file(modelURL.path, modelParams) else {
            throw LlamaError.modelLoadFailed(modelURL.lastPathComponent)
        }

        var contextParams = llama_context_default_params()
        contextParams.n_ctx = Self.contextSize
        contextParams.n_batch = Self.batchSize
        contextParams.n_ubatch = Self.batchSize
        // The two sequences share all cells (unified), or llama.cpp would split the context between them. Recurrent
        // and hybrid models keep one state per sequence that cannot be shared: one sequence for everything.
        let keepsBoth = keepsBothPrompts && !llama_model_is_recurrent(model) && !llama_model_is_hybrid(model)
        contextParams.n_seq_max = keepsBoth ? UInt32(PromptMemory.slotCount) : 1
        contextParams.kv_unified = keepsBoth
        let threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount / 2)))
        contextParams.n_threads = threads
        contextParams.n_threads_batch = threads
        // A full-size sliding-window cache lets us trim the cache at any position (prefix reuse) on SWA models like Gemma.
        contextParams.swa_full = true
        contextParams.no_perf = true

        guard let context = LlamaRuntime.makeContext(model, contextParams) else {
            llama_model_free(model)
            throw LlamaError.contextCreationFailed
        }
        guard let batch = llama_batch_ext_init(context) else {
            llama_free(context)
            llama_model_free(model)
            throw LlamaError.contextCreationFailed
        }

        self.model = model
        self.context = context
        self.batch = batch
        prompts = PromptMemory(capacity: Int(llama_n_ctx(context)), keepsBoth: keepsBoth)
        vocab = llama_model_get_vocab(model)
        vocabularySize = llama_vocab_n_tokens(vocab)
        pieces = TokenPieceTable(vocab: vocab, count: vocabularySize)
        probabilityScratch = .allocate(capacity: Int(max(vocabularySize, 1)))
    }

    deinit {
        probabilityScratch.deallocate()
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    var contextLength: Int { Int(llama_n_ctx(context)) }
    /// How long the running text is: the prompt and what was generated after it.
    var cachedTokenCount: Int { prompts.activeCount }

    // MARK: - Text ↔ tokens

    func tokenize(_ text: String, addSpecial: Bool, parseSpecial: Bool) throws -> [llama_token] {
        let utf8Count = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(utf8Count) + 8)
        var count = llama_tokenize(vocab, text, utf8Count, &tokens, Int32(tokens.count), addSpecial, parseSpecial)
        if count < 0, count != Int32.min {
            tokens = [llama_token](repeating: 0, count: Int(-count))
            count = llama_tokenize(vocab, text, utf8Count, &tokens, Int32(tokens.count), addSpecial, parseSpecial)
        }
        guard count >= 0 else { throw LlamaError.tokenizationFailed }
        return Array(tokens.prefix(Int(count)))
    }

    /// The bytes a token stands for (empty for control tokens).
    func piece(_ token: llama_token) -> UnsafeBufferPointer<UInt8> {
        pieces.bytes(of: token)
    }

    func isEndOfGeneration(_ token: llama_token) -> Bool {
        llama_vocab_is_eog(vocab, token)
    }

    var beginningOfSequenceText: String? {
        let bos = llama_vocab_bos(vocab)
        guard bos != LLAMA_TOKEN_NULL, llama_vocab_get_add_bos(vocab) else { return nil }
        var buffer = [CChar](repeating: 0, count: 64)
        let length = llama_token_to_piece(vocab, bos, &buffer, Int32(buffer.count), 0, true)
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Formats a system + user exchange with the model's own chat template, ready for the assistant's reply.
    func chatPrompt(system: String, user: String) throws -> String {
        guard let template = llama_model_chat_template(model, nil) else { throw LlamaError.chatTemplateUnavailable }
        let formatted = withChatMessages([("system", system), ("user", user)]) { messages, count -> String? in
            var buffer = [CChar](repeating: 0, count: max(1024, (system.utf8.count + user.utf8.count) * 2 + 512))
            var length = llama_chat_apply_template(template, messages, count, true, &buffer, Int32(buffer.count))
            if length > Int32(buffer.count) {
                buffer = [CChar](repeating: 0, count: Int(length) + 1)
                length = llama_chat_apply_template(template, messages, count, true, &buffer, Int32(buffer.count))
            }
            guard length > 0 else { return nil }
            return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        // llama.cpp only knows a fixed list of template families; newer ones are formatted by hand.
        guard let prompt = formatted ?? ChatFormat.format(template: String(cString: template), system: system, user: user) else {
            throw LlamaError.chatTemplateUnavailable
        }
        return prompt
    }

    private func withChatMessages<T>(
        _ messages: [(role: String, content: String)],
        _ body: (UnsafePointer<llama_chat_message>, Int) -> T
    ) -> T {
        let roles = messages.map { strdup($0.role) }
        let contents = messages.map { strdup($0.content) }
        defer { (roles + contents).forEach { free($0) } }
        let chat = zip(roles, contents).map { llama_chat_message(role: $0, content: $1) }
        return chat.withUnsafeBufferPointer { body($0.baseAddress!, $0.count) }
    }

    // MARK: - Evaluation

    /// Reads `tokens` and computes the logits of the last one. Only the part after the longest prefix that is still in
    /// the cache is decoded; returns how many tokens that saved. `reserving` is how many may be generated after them.
    @discardableResult
    func evaluate(
        _ tokens: [llama_token], for use: PromptMemory.Use, reserving: Int, isCancelled: () -> Bool
    ) throws -> Int {
        precondition(!tokens.isEmpty, "Prompt must contain at least one token")
        let plan = prompts.place(tokens, for: use, reserving: reserving)
        let reused = apply(plan)

        var start = reused
        let chunk = Int(llama_n_batch(context))
        while start < tokens.count {
            if isCancelled() { throw CancellationError() }
            let end = min(start + chunk, tokens.count)
            try decode(tokens[start..<end], firstPosition: start, wantsLogits: end == tokens.count)
            start = end
        }
        return reused
    }

    /// Makes the cache match what `PromptMemory` decided. Returns how many tokens of the prompt are in place.
    private func apply(_ plan: PromptMemory.Plan) -> Int {
        let memory = llama_get_memory(context)
        let slot = llama_seq_id(plan.slot)
        if let dropped = plan.dropped { llama_memory_seq_rm(memory, llama_seq_id(dropped), -1, -1) }
        // Not every model can forget part of a text: then the prompt is read from the start.
        var isInPlace = llama_memory_seq_rm(memory, slot, llama_pos(plan.reused), -1)
        if prompts.keepsBoth, plan.reused > 0 {
            // While a second prompt is read, a sliding-window model may lose the start of the first, which shows in
            // nothing but wrong words. Only asked here: a recurrent model, which always has one sequence, keeps its
            // newest state alone, so its first position is never 0 although it remembers everything.
            isInPlace = isInPlace && llama_memory_seq_pos_min(memory, slot) == 0
        }
        if isInPlace { return plan.reused }
        if prompts.keepsBoth {
            llama_memory_seq_rm(memory, slot, -1, -1)
        } else {
            llama_memory_clear(memory, true)
        }
        prompts.restartActive()
        return 0
    }

    /// Feeds one generated token so the next one can be sampled.
    func append(_ token: llama_token) throws {
        try decode([token][...], firstPosition: prompts.activeCount, wantsLogits: true)
    }

    private func decode(_ tokens: ArraySlice<llama_token>, firstPosition: Int, wantsLogits: Bool) throws {
        llama_batch_ext_clear(batch)
        for (offset, token) in tokens.enumerated() {
            let index = llama_batch_ext_add_token(batch, llama_seq_id(prompts.active), token)
            guard index >= 0 else { throw LlamaError.decodeFailed(index) }
            var position = llama_pos(firstPosition + offset)
            llama_batch_ext_set_pos(batch, index, &position)
            if wantsLogits, offset == tokens.count - 1 {
                llama_batch_ext_set_output_logits(batch, index, true)
            }
        }
        let status = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
        guard status == 0 else {
            // A failed decode can leave part of the batch in the cache: forget everything to stay consistent.
            llama_memory_clear(llama_get_memory(context), true)
            prompts.removeAll()
            throw LlamaError.decodeFailed(status)
        }
        prompts.append(tokens)
    }

    // MARK: - Sampling

    /// The most likely next token and how sure the model is of it. With a healing constraint, the most likely token
    /// that agrees with it, scored against the other allowed tokens only. The choice is plain argmax either way; the
    /// score only decides how much of the continuation is shown.
    func nextToken(constraint: HealingConstraint?) -> (token: llama_token, score: TokenScore)? {
        guard let logits = llama_get_logits_ith(context, -1) else { return nil }
        let all = UnsafeBufferPointer(start: logits, count: Int(vocabularySize))
        let scratch = UnsafeMutableBufferPointer(start: probabilityScratch, count: Int(vocabularySize))
        guard let constraint, !constraint.isSatisfied else {
            let top = LogitStats.top(logits: all, scratch: scratch)
            return (llama_token(top.index), TokenScore(p: top.p1, margin: top.p1 - top.p2))
        }
        guard let best = LogitStats.topAllowed(logits: all, scratch: scratch, allows: { constraint.allows(pieces.bytes(of: llama_token($0))) }) else {
            return nil
        }
        return (llama_token(best.index), TokenScore(p: best.p1, margin: best.p1 - best.p2, allowedMass: best.allowedMass))
    }

    /// The `count` most likely next tokens, likeliest first. With an unsatisfied healing constraint, only tokens that
    /// agree with it, scored against each other.
    func nextTokens(_ count: Int, constraint: HealingConstraint) -> [(token: llama_token, probability: Float)] {
        guard let logits = llama_get_logits_ith(context, -1) else { return [] }
        let all = UnsafeBufferPointer(start: logits, count: Int(vocabularySize))
        let scratch = UnsafeMutableBufferPointer(start: probabilityScratch, count: Int(vocabularySize))
        let best = LogitStats.best(count, logits: all, scratch: scratch) {
            constraint.isSatisfied || constraint.allows(pieces.bytes(of: llama_token($0)))
        }
        let total: Float = constraint.isSatisfied ? 1 : best.reduce(0) { $0 + $1.probability }
        guard total > 0 else { return [] }
        return best.map { (llama_token($0.index), $0.probability / total) }
    }

    /// The natural logarithm of how likely `token` is next.
    func logChance(of token: llama_token) -> Float {
        guard let logits = llama_get_logits_ith(context, -1) else { return -.infinity }
        let all = UnsafeBufferPointer(start: logits, count: Int(vocabularySize))
        let scratch = UnsafeMutableBufferPointer(start: probabilityScratch, count: Int(vocabularySize))
        return LogitStats.logChance(of: Int(token), logits: all, scratch: scratch)
    }

    /// Samples from the last logits with a sampler chain (used for chat-style generation).
    func sample(with sampler: UnsafeMutablePointer<llama_sampler>) -> llama_token {
        llama_sampler_sample(sampler, context, -1)
    }
}

/// Probabilities from raw logits, without a model (pure, so it can be tested).
enum LogitStats {
    /// Allowed tokens whose logit is further than this below the best logit are left out of the allowed mass
    /// (e^-15 ≈ 3e-7 of the best token each).
    static let healingWindow: Float = 15

    /// The index of the largest logit (the first one on ties), its probability and the runner-up's.
    /// `scratch` must hold as many floats as `logits`; it is overwritten.
    static func top(logits: UnsafeBufferPointer<Float>, scratch: UnsafeMutableBufferPointer<Float>) -> (index: Int, p1: Float, p2: Float) {
        let count = vDSP_Length(logits.count)
        guard let base = logits.baseAddress, let out = scratch.baseAddress, count > 0 else { return (0, 0, 0) }
        var maximum: Float = 0
        var index: vDSP_Length = 0
        vDSP_maxvi(base, 1, &maximum, &index, count)
        var shift = -maximum
        vDSP_vsadd(base, 1, &shift, out, 1, count)
        var n = Int32(count)
        vvexpf(out, out, &n)
        var sum: Float = 0
        vDSP_sve(out, 1, &sum, count)
        guard sum > 0, sum.isFinite else { return (Int(index), 0, 0) }
        let p1 = out[Int(index)] / sum
        out[Int(index)] = 0
        var second: Float = 0
        vDSP_maxv(out, 1, &second, count)
        return (Int(index), p1, second / sum)
    }

    /// The natural logarithm of the probability at `index`. `scratch` must hold as many floats as `logits`; it is overwritten.
    static func logChance(of index: Int, logits: UnsafeBufferPointer<Float>, scratch: UnsafeMutableBufferPointer<Float>) -> Float {
        let count = vDSP_Length(logits.count)
        guard logits.indices.contains(index), let base = logits.baseAddress, let out = scratch.baseAddress else { return -.infinity }
        var maximum: Float = 0
        vDSP_maxv(base, 1, &maximum, count)
        var shift = -maximum
        vDSP_vsadd(base, 1, &shift, out, 1, count)
        var n = Int32(count)
        vvexpf(out, out, &n)
        var sum: Float = 0
        vDSP_sve(out, 1, &sum, count)
        return logits[index] - maximum - log(sum)
    }

    /// The `count` likeliest indices that `allows` accepts, likeliest first, with their share of the whole distribution.
    /// `scratch` must hold as many floats as `logits`; it is overwritten.
    static func best(
        _ count: Int, logits: UnsafeBufferPointer<Float>, scratch: UnsafeMutableBufferPointer<Float>, allows: (Int) -> Bool
    ) -> [(index: Int, probability: Float)] {
        let length = vDSP_Length(logits.count)
        guard let base = logits.baseAddress, let out = scratch.baseAddress, length > 0, count > 0 else { return [] }
        var maximum: Float = 0
        vDSP_maxv(base, 1, &maximum, length)
        var shift = -maximum
        vDSP_vsadd(base, 1, &shift, out, 1, length)
        var n = Int32(length)
        vvexpf(out, out, &n)
        var sum: Float = 0
        vDSP_sve(out, 1, &sum, length)
        guard sum > 0, sum.isFinite else { return [] }

        var best: [(index: Int, probability: Float)] = []
        var floor: Float = 0
        for index in 0..<logits.count where out[index] > floor && allows(index) {
            let place = best.firstIndex { $0.probability < out[index] } ?? best.count
            best.insert((index, out[index]), at: place)
            if best.count > count { best.removeLast() }
            if best.count == count { floor = best[count - 1].probability }
        }
        return best.map { ($0.index, $0.probability / sum) }
    }

    /// The best index among those `allows` accepts (the first one on ties), with probabilities renormalised over the
    /// allowed tokens near the top, and the share of the whole distribution those allowed tokens hold. Nil when no
    /// token is allowed. Only indices that beat the current runner-up, or lie within `healingWindow` of the overall
    /// best logit, are passed to `allows`.
    static func topAllowed(
        logits: UnsafeBufferPointer<Float>, scratch: UnsafeMutableBufferPointer<Float>, allows: (Int) -> Bool
    ) -> (index: Int, p1: Float, p2: Float, allowedMass: Float)? {
        let count = vDSP_Length(logits.count)
        guard let base = logits.baseAddress, let out = scratch.baseAddress, count > 0 else { return nil }
        var maximum: Float = 0
        var maxIndex: vDSP_Length = 0
        vDSP_maxvi(base, 1, &maximum, &maxIndex, count)
        var shift = -maximum
        vDSP_vsadd(base, 1, &shift, out, 1, count)
        var n = Int32(count)
        vvexpf(out, out, &n)
        var total: Float = 0
        vDSP_sve(out, 1, &total, count)

        let cutoff = maximum - healingWindow
        var best = -Float.infinity, second = -Float.infinity
        var bestIndex: Int?
        var allowedMass: Float = 0
        for index in 0..<logits.count {
            let logit = base[index]
            guard logit > second || logit >= cutoff, allows(index) else { continue }
            if logit >= cutoff { allowedMass += out[index] }
            if logit > best {
                second = best
                best = logit
                bestIndex = index
            } else if logit > second {
                second = logit
            }
        }
        guard let bestIndex else { return nil }
        if allowedMass <= 0 {
            // Every allowed token is far below the best one: score the best two allowed against each other.
            let gap = second.isFinite ? exp(second - best) : 0
            return (bestIndex, 1 / (1 + gap), gap / (1 + gap), 0)
        }
        let p1 = out[bestIndex] / allowedMass
        let p2 = second >= cutoff ? exp(second - maximum) / allowedMass : 0
        return (bestIndex, p1, p2, total > 0 ? allowedMass / total : 0)
    }
}

/// Every token's bytes in one flat buffer, built once per model so token healing can scan the vocabulary quickly.
private final class TokenPieceTable {
    private let storage: UnsafeMutableBufferPointer<UInt8>
    private let offsets: [Int]

    init(vocab: OpaquePointer, count: Int32) {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(Int(count) * 8)
        var offsets = [Int](repeating: 0, count: Int(count) + 1)
        var buffer = [CChar](repeating: 0, count: 256)
        for token in 0..<count {
            let length = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
            if length > 0 {
                bytes.append(contentsOf: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) })
            }
            offsets[Int(token) + 1] = bytes.count
        }
        storage = .allocate(capacity: max(bytes.count, 1))
        _ = storage.initialize(from: bytes)
        self.offsets = offsets
    }

    deinit { storage.deallocate() }

    func bytes(of token: llama_token) -> UnsafeBufferPointer<UInt8> {
        let index = Int(token)
        guard index >= 0, index + 1 < offsets.count else { return UnsafeBufferPointer(start: nil, count: 0) }
        let start = offsets[index]
        return UnsafeBufferPointer(rebasing: storage[start..<offsets[index + 1]])
    }
}

/// Process-wide llama.cpp setup.
enum LlamaRuntime {
    private static let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    private static let initialization: Void = {
        // Only errors: llama.cpp's info and warning output is load-time noise.
        llama_log_set({ level, text, _ in
            guard level == GGML_LOG_LEVEL_ERROR, let text else { return }
            LlamaRuntime.logger.notice("llama.cpp: \(String(cString: text), privacy: .public)")
        }, nil)
        llama_backend_init()
    }()

    static func initializeOnce() {
        _ = initialization
    }

    /// With a unified cache llama.cpp hands the attention a list of the cells a prompt uses, instead of masking the
    /// others. That rounds differently than with one sequence: in 450 test suggestions no word changed but 115 had other
    /// scores, which decide how much is shown, and each took about 1 ms longer. Only an environment variable turns it
    /// off, which llama.cpp reads while it makes a context. It is gone again afterwards: some models with one sequence
    /// are built around such lists.
    static func makeContext(_ model: OpaquePointer, _ params: llama_context_params) -> OpaquePointer? {
        contextLock.withLock {
            if params.kv_unified { setenv(noCellLists, "1", 1) }
            defer { if params.kv_unified { unsetenv(noCellLists) } }
            return llama_init_from_model(model, params)
        }
    }

    private static let noCellLists = "LLAMA_KV_ROWS_DISABLE"
    private static let contextLock = NSLock()
}
