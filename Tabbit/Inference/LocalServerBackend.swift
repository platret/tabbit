import Foundation
import os

/// A model the user already runs in Ollama or LM Studio, reached over HTTP on this Mac only.
///
/// Completion works like `LlamaBackend`: the same `PromptBuilder` header and typed text, sent as a raw prompt (no
/// chat template), greedy, stopped at a newline, with the same token budget. The streamed text goes through the
/// same `ContinuationFilter`, so suggestions are cut exactly as the built-in model's are. Rewriting uses the
/// server's chat endpoint, which applies the model's own template.
///
/// A new request cancels the one before it (its HTTP request too, which also stops the server generating), so
/// requests never pile up. Only loopback addresses are ever contacted (`LocalServerAddress`, checked again in
/// `LocalServerTransport`). Nothing typed is logged.
///
/// `@unchecked Sendable`: mutable state is behind `state`'s lock; everything else is immutable.
final class LocalServerBackend: CompletionBackend, @unchecked Sendable {
    /// How long to wait for the next bytes of an answer.
    struct Timeouts {
        /// Listing models: the server is either there or not.
        var list: TimeInterval = 4
        /// A suggestion. Long enough for the server to load the model on the first request (the warm-up).
        var completion: TimeInterval = 30
        var rewrite: TimeInterval = 60
    }

    let kind: ProviderKind
    let address: String
    let model: String
    let promptBuilder: PromptBuilder
    let keepAlive: String

    private let transport: LocalServerTransport
    private let timeouts: Timeouts
    /// Told about every request that failed for a reason worth noting (not a cancel). Tests watch it; the app logs.
    private let onFailure: (@Sendable (Error) -> Void)?
    private let state = OSAllocatedUnfairLock(initialState: SharedState())
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    private struct SharedState {
        var baseURL: URL?
        var isPrepared = false
        var currentJob: Job?
    }

    /// The request in flight: cancelling it ends the caller's stream at once (nothing arrives late) and stops the
    /// HTTP request.
    private final class Job: @unchecked Sendable {
        let continuation: AsyncThrowingStream<String, Error>.Continuation
        private let lock = OSAllocatedUnfairLock<(task: Task<Void, Never>?, stopped: Bool)>(initialState: (nil, false))

        init(continuation: AsyncThrowingStream<String, Error>.Continuation) {
            self.continuation = continuation
        }

        /// Hands over the work. Already stopped: the work is cancelled straight away.
        func attach(_ task: Task<Void, Never>) {
            let stopped = lock.withLock { state -> Bool in
                state.task = task
                return state.stopped
            }
            if stopped { task.cancel() }
        }

        /// Cancels the work (and with it the HTTP request).
        func stopWork() {
            let task = lock.withLock { state -> Task<Void, Never>? in
                state.stopped = true
                return state.task
            }
            task?.cancel()
        }

        /// Ends the caller's stream now, so nothing arrives late, and stops the work.
        func cancel() {
            continuation.finish(throwing: CancellationError())
            stopWork()
        }
    }

    init(
        provider: ProviderKind,
        address: String,
        model: String,
        transport: LocalServerTransport = URLSessionLocalServerTransport.shared,
        promptBuilder: PromptBuilder = PromptBuilder(),
        keepAlive: String = LocalServerAPI.keepAlive,
        timeouts: Timeouts = Timeouts(),
        onFailure: (@Sendable (Error) -> Void)? = nil
    ) {
        precondition(provider.isLocalServer, "LocalServerBackend is for Ollama and LM Studio")
        kind = provider
        self.address = address
        self.model = model
        self.transport = transport
        self.promptBuilder = promptBuilder
        self.keepAlive = keepAlive
        self.timeouts = timeouts
        self.onFailure = onFailure
    }

    var isReady: Bool { state.withLock { $0.isPrepared } }

    /// Checks the address, that the server answers, that it still has the picked model, that the model is on this
    /// Mac (not an Ollama cloud model) and that the server can run it. The last check is a one-token request with
    /// a fixed prompt, so it loads the model in the server and surfaces load errors (too big for memory, a broken
    /// file) as a failed load instead of failing every suggestion silently.
    func prepare() async throws {
        let baseURL = try LocalServerAddress.baseURL(from: address, provider: kind)
        let models = try await Self.listModels(provider: kind, baseURL: baseURL, transport: transport, timeout: timeouts.list)
        guard !model.isEmpty else { throw LocalServerError.noModelSelected(kind) }
        guard let entry = models.first(where: { $0.name == model }) else {
            throw models.contains(where: { !$0.isRemote }) ? LocalServerError.modelMissing(kind, model) : LocalServerError.noModels(kind)
        }
        guard !entry.isRemote else { throw LocalServerError.cloudModel(kind, model) }
        try await checkModelRuns(baseURL: baseURL)
        state.withLock {
            $0.baseURL = baseURL
            $0.isPrepared = true
        }
        logger.info("\(self.kind.serverName, privacy: .public) is ready")
    }

    /// The fixed prompt of the model check: nothing typed, no name, so the server's own error text may be shown.
    static let modelCheckPrompt = "Hello"

    private func checkModelRuns(baseURL: URL) async throws {
        let request = LocalServerAPI.completionRequest(provider: kind, baseURL: baseURL, model: model,
                                                       prompt: Self.modelCheckPrompt, maxTokens: 1, keepAlive: keepAlive)
        var lines = LineSplitter()
        do {
            reading: for try await chunk in transport.stream(request, timeout: timeouts.completion) {
                for line in lines.feed(chunk) {
                    for event in LocalServerAPI.parseStreamLine(line, provider: kind, chat: false) ?? [] {
                        switch event {
                        case .text, .thinking, .done, .cutOff:
                            break reading
                        case .error(let message):
                            throw LocalServerAPI.streamError(message, provider: kind, model: model, keepServerText: true)
                        }
                    }
                }
            }
        } catch {
            let mapped = Self.mapError(error, provider: kind, model: model, keepServerText: true)
            switch mapped as? LocalServerError {
            case .timedOut?:
                // A big model can take longer than this to load. The server keeps loading; real requests will tell.
                logger.notice("\(self.kind.serverName, privacy: .public) is still loading the model")
            case .server(_, _, let message)?:
                throw LocalServerError.modelFailed(kind, model, message: message)
            default:
                throw mapped
            }
        }
    }

    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
        let prompt = promptBuilder.completionPrompt(for: request)
        var adapter = RawContinuationAdapter(prompt: prompt, request: request)
        if adapter.showsNothing {
            // Nothing could be shown here (a sentence start, without scores): the server is not asked, and a request
            // still running for older text stops, as it would for a new one.
            cancelAll()
            return AsyncThrowingStream { $0.finish() }
        }
        let maxTokens = adapter.wordLimit * 3 + 4 + prompt.healing.utf8.count
        let (provider, model, text, keepAlive) = (kind, self.model, adapter.promptText, self.keepAlive)
        return run(chat: false, timeout: timeouts.completion, makeRequest: { baseURL in
            LocalServerAPI.completionRequest(provider: provider, baseURL: baseURL, model: model, prompt: text, maxTokens: maxTokens,
                                             keepAlive: keepAlive)
        }, process: { adapter.feed($0) }, finish: { adapter.finish() })
    }

    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        let (provider, model, keepAlive) = (kind, self.model, self.keepAlive)
        return run(chat: true, timeout: timeouts.rewrite, makeRequest: { baseURL in
            LocalServerAPI.chatRequest(provider: provider, baseURL: baseURL, model: model, system: system, user: user, maxTokens: maxTokens,
                                       keepAlive: keepAlive)
        }, process: { ContinuationFilter.Output(text: $0, isFinished: false) },
           finish: { ContinuationFilter.Output(text: "", isFinished: true) })
    }

    func cancelAll() {
        let job = state.withLock { state -> Job? in
            defer { state.currentJob = nil }
            return state.currentJob
        }
        job?.cancel()
    }

    /// Stops what is running. The model stays loaded in the server: it belongs to the other app.
    func unload() {
        cancelAll()
        state.withLock { $0.isPrepared = false }
    }

    // MARK: - Listing

    /// The models the server offers, for the Models page and `prepare()`.
    static func listModels(
        provider: ProviderKind, address: String,
        transport: LocalServerTransport = URLSessionLocalServerTransport.shared, timeout: TimeInterval = 4
    ) async throws -> [LocalServerModel] {
        let baseURL = try LocalServerAddress.baseURL(from: address, provider: provider)
        return try await listModels(provider: provider, baseURL: baseURL, transport: transport, timeout: timeout)
    }

    private static func listModels(
        provider: ProviderKind, baseURL: URL, transport: LocalServerTransport, timeout: TimeInterval
    ) async throws -> [LocalServerModel] {
        var body = Data()
        do {
            for try await chunk in transport.stream(LocalServerAPI.listRequest(provider: provider, baseURL: baseURL), timeout: timeout) {
                body.append(chunk)
                if body.count > 8 << 20 { throw LocalServerError.badResponse(provider) }
            }
        } catch {
            throw mapError(error, provider: provider, model: nil, keepServerText: true)
        }
        return try LocalServerAPI.parseModels(body, provider: provider)
    }

    // MARK: - Streaming

    private func run(
        chat: Bool,
        timeout: TimeInterval,
        makeRequest: @escaping @Sendable (URL) -> URLRequest,
        process: @escaping (String) -> ContinuationFilter.Output,
        finish: @escaping () -> ContinuationFilter.Output
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let job = Job(continuation: continuation)
            let previous = state.withLock { state -> Job? in
                defer { state.currentJob = job }
                return state.currentJob
            }
            previous?.cancel()

            continuation.onTermination = { [weak self] _ in
                job.stopWork()
                self?.state.withLock { if $0.currentJob === job { $0.currentJob = nil } }
            }

            let (provider, model, transport, address, logger, onFailure) = (kind, self.model, self.transport, self.address, self.logger, self.onFailure)
            let storedBaseURL = state.withLock { $0.baseURL }
            let task = Task {
                do {
                    let baseURL = try storedBaseURL ?? LocalServerAddress.baseURL(from: address, provider: provider)
                    var lines = LineSplitter()
                    var finished = false
                    var sawText = false
                    var sawThinking = false
                    var isCutOff = false
                    let bytes = transport.stream(makeRequest(baseURL), timeout: timeout)
                    func handle(_ line: String) throws -> Bool {
                        guard let events = LocalServerAPI.parseStreamLine(line, provider: provider, chat: chat) else { return false }
                        for event in events {
                            switch event {
                            case .text(let text):
                                sawText = true
                                let output = process(text)
                                if !output.text.isEmpty, !Task.isCancelled { continuation.yield(output.text) }
                                if output.isFinished {
                                    finished = true
                                    return true
                                }
                            case .thinking:
                                sawThinking = true
                            case .done:
                                return true
                            case .cutOff:
                                isCutOff = true
                                return true
                            case .error(let message):
                                throw LocalServerAPI.streamError(message, provider: provider, model: model)
                            }
                        }
                        return false
                    }
                    var ended = false
                    reading: for try await chunk in bytes {
                        try Task.checkCancellation()
                        for line in lines.feed(chunk) {
                            if try handle(line) {
                                ended = true
                                break reading
                            }
                        }
                    }
                    // Cancelled: the read loop just stops. A half line left in the buffer is not a bad answer.
                    try Task.checkCancellation()
                    if !ended {
                        for line in lines.finish() {
                            if try handle(line) { break }
                        }
                    }
                    try Task.checkCancellation()
                    if chat, !sawText, sawThinking { throw LocalServerError.thinkingOnly(provider) }
                    if isCutOff { throw RewriteLimitError.cutOff }
                    if !finished {
                        let rest = finish()
                        if !rest.text.isEmpty { continuation.yield(rest.text) }
                    }
                    continuation.finish()
                } catch {
                    let mapped = Task.isCancelled
                        ? CancellationError()
                        : Self.mapError(error, provider: provider, model: model, keepServerText: false)
                    // The server is fine when an answer was only too long.
                    if !(mapped is CancellationError), !(mapped is RewriteLimitError) { onFailure?(mapped) }
                    if (mapped as? LocalServerError)?.isUnreachable == true {
                        // Expected while the other app is closed; every keystroke would say it again.
                        logger.debug("\(provider.serverName, privacy: .public) request failed: \(Self.logLabel(mapped), privacy: .public)")
                    } else if !(mapped is CancellationError) {
                        // The kind of failure only: never the prompt, the answer or the server's text.
                        logger.error("\(provider.serverName, privacy: .public) request failed: \(Self.logLabel(mapped), privacy: .public)")
                    }
                    continuation.finish(throwing: mapped)
                }
            }
            job.attach(task)
        }
    }

    // MARK: - Errors

    static func mapError(_ error: Error, provider: ProviderKind, model: String?, keepServerText: Bool) -> Error {
        switch error {
        case is CancellationError, is LocalServerError, is RewriteLimitError:
            return error
        case let status as LocalServerHTTPStatus:
            return LocalServerAPI.error(status: status.status, body: status.body, provider: provider, model: model,
                                        keepServerText: keepServerText)
        case let urlError as URLError:
            switch urlError.code {
            case .cancelled: return CancellationError()
            case .timedOut: return LocalServerError.timedOut(provider)
            default: return LocalServerError.notRunning(provider)
            }
        default:
            return LocalServerError.notRunning(provider)
        }
    }

    private static func logLabel(_ error: Error) -> String {
        if error is RewriteLimitError { return "answer cut off" }
        guard let error = error as? LocalServerError else { return "unknown" }
        switch error {
        case .invalidAddress: return "invalid address"
        case .notLoopback: return "refused host"
        case .notRunning: return "not running"
        case .notInstalled: return "not installed"
        case .modelNotLoaded: return "model not loaded"
        case .cloudModel: return "cloud model refused"
        case .modelFailed: return "model failed to run"
        case .thinkingOnly: return "only thinking"
        case .timedOut: return "timed out"
        case .redirectRefused: return "redirect refused"
        case .noModels: return "no models"
        case .noModelSelected: return "no model selected"
        case .modelMissing: return "model missing"
        case .server(_, let status, _): return "server error \(status)"
        case .badResponse: return "bad response"
        }
    }
}

/// Fits a server's raw continuation onto the typed text, the way token healing does inside `LlamaBackend`.
///
/// A server cannot be told to start with given characters, so:
/// - a trailing partial word stays in the prompt and the model finishes it (`"next wee"` → `"k"`);
/// - trailing spaces are left out of the prompt (a prompt ending in a lone space reads badly to a model), and the
///   answer must then start with a space, which is dropped because the writer already typed it. An answer that
///   would glue onto the last word instead (`"I will "` → `","`) gives no suggestion.
/// The rest goes through the same `ContinuationFilter` as the built-in model, without the confidence rules.
struct RawContinuationAdapter {
    private enum Phase {
        /// The prompt left out the writer's trailing space: the answer has to start with one.
        case needSpace
        /// Spaces seen; drop any more until the first word.
        case droppingSpaces
        case passing
        /// The answer did not fit (it glued onto the last word): nothing more is shown.
        case refused
    }

    /// What the server continues.
    let promptText: String
    private var phase: Phase
    private var filter: ContinuationFilter

    init(prompt: PromptBuilder.CompletionPrompt, request: CompletionRequest) {
        let spaceOnly = !prompt.healing.isEmpty && prompt.healing.allSatisfy(Self.isSpace)
        promptText = spaceOnly ? prompt.header + prompt.body : prompt.header + prompt.typedText
        phase = spaceOnly ? .needSpace : .passing
        // The server gives no token scores: only the structural and content rules apply.
        filter = ContinuationFilter(request: request)
        if filter.isFinished { phase = .refused }
    }

    /// The most words the suggestion can have (for sizing the token budget).
    var wordLimit: Int { filter.wordLimit }
    /// The filter rules out any suggestion before the server says a word.
    var showsNothing: Bool { filter.stopReason == .notShown }

    mutating func feed(_ text: String) -> ContinuationFilter.Output {
        var text = Substring(text)
        switch phase {
        case .refused:
            return ContinuationFilter.Output(text: "", isFinished: true)
        case .needSpace, .droppingSpaces:
            let rest = text.drop(while: Self.isSpace)
            if rest.startIndex != text.startIndex { phase = .droppingSpaces }
            guard let first = rest.first else { return ContinuationFilter.Output(text: "", isFinished: false) }
            if phase == .needSpace, !first.isWhitespace {
                phase = .refused
                return ContinuationFilter.Output(text: "", isFinished: true)
            }
            phase = .passing
            text = rest
        case .passing:
            break
        }
        return filter.feed(String(text))
    }

    mutating func finish() -> ContinuationFilter.Output {
        guard phase == .passing else { return ContinuationFilter.Output(text: "", isFinished: true) }
        return filter.finish()
    }

    private static func isSpace(_ character: Character) -> Bool { character == " " || character == "\t" }
}
