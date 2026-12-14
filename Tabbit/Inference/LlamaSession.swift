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
        case .modelLoadFailed(let name): return "Could not load the model file \(name)."
        case .contextCreationFailed: return "Could not set up the model on this Mac (out of memory?)."
        case .tokenizationFailed: return "The model could not read the text."
        case .decodeFailed(let code): return "The model stopped with error \(code)."
        case .chatTemplateUnavailable: return "This model has no chat format, so it cannot rewrite text."
        case .notLoaded: return "The model is not loaded."
        }
    }
}

/// One loaded llama.cpp model and context, with a single sequence whose KV cache is reused between requests.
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

    /// Tokens whose keys and values are in the cache, in position order.
    private var cachedTokens: [llama_token] = []

    init(modelURL: URL) throws {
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
        contextParams.n_seq_max = 1
        let threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount / 2)))
        contextParams.n_threads = threads
        contextParams.n_threads_batch = threads
        // A full-size sliding-window cache lets us trim the cache at any position (prefix reuse) on SWA models like Gemma.
        contextParams.swa_full = true
        contextParams.no_perf = true

        guard let context = llama_init_from_model(model, contextParams) else {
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
        vocab = llama_model_get_vocab(model)
        vocabularySize = llama_vocab_n_tokens(vocab)
        pieces = TokenPieceTable(vocab: vocab, count: vocabularySize)
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    var contextLength: Int { Int(llama_n_ctx(context)) }
    var cachedTokenCount: Int { cachedTokens.count }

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

    /// Makes `tokens` the content of the cache and computes the logits of the last one.
    /// Only the part after the longest prefix shared with the previous call is decoded.
    func evaluate(_ tokens: [llama_token], isCancelled: () -> Bool) throws {
        precondition(!tokens.isEmpty, "Prompt must contain at least one token")
        var reused = TokenWindow.reusableCount(cached: cachedTokens, new: tokens)
        if reused < cachedTokens.count {
            let memory = llama_get_memory(context)
            if !llama_memory_seq_rm(memory, 0, llama_pos(reused), -1) {
                llama_memory_clear(memory, true)
                reused = 0
            }
            cachedTokens.removeSubrange(reused...)
        }

        var start = reused
        let chunk = Int(llama_n_batch(context))
        while start < tokens.count {
            if isCancelled() { throw CancellationError() }
            let end = min(start + chunk, tokens.count)
            try decode(tokens[start..<end], firstPosition: start, wantsLogits: end == tokens.count)
            start = end
        }
    }

    /// Feeds one generated token so the next one can be sampled.
    func append(_ token: llama_token) throws {
        try decode([token][...], firstPosition: cachedTokens.count, wantsLogits: true)
    }

    private func decode(_ tokens: ArraySlice<llama_token>, firstPosition: Int, wantsLogits: Bool) throws {
        llama_batch_ext_clear(batch)
        for (offset, token) in tokens.enumerated() {
            let index = llama_batch_ext_add_token(batch, 0, token)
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
            cachedTokens.removeAll()
            throw LlamaError.decodeFailed(status)
        }
        cachedTokens.append(contentsOf: tokens)
    }

    // MARK: - Sampling

    /// The most likely next token. With a healing constraint, the most likely token that agrees with it.
    func greedyToken(constraint: HealingConstraint?) -> llama_token? {
        guard let logits = llama_get_logits_ith(context, -1) else { return nil }
        let count = Int(vocabularySize)
        guard let constraint, !constraint.isSatisfied else {
            var best: Float = 0
            var bestIndex: vDSP_Length = 0
            vDSP_maxvi(logits, 1, &best, &bestIndex, vDSP_Length(count))
            return llama_token(bestIndex)
        }
        var best = -Float.infinity
        var bestToken: llama_token?
        for index in 0..<count where logits[index] > best {
            let token = llama_token(index)
            if constraint.allows(pieces.bytes(of: token)) {
                best = logits[index]
                bestToken = token
            }
        }
        return bestToken
    }

    /// Samples from the last logits with a sampler chain (used for chat-style generation).
    func sample(with sampler: UnsafeMutablePointer<llama_sampler>) -> llama_token {
        llama_sampler_sample(sampler, context, -1)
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
}
