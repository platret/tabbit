import Foundation
import Observation
import os

/// Owns the active backend for the selected provider and model.
///
/// Loads it in the background, warms it up so the first real suggestion is fast, and frees it again after a
/// long idle period (it is reloaded on the next request).
@MainActor
@Observable
final class InferenceService {
    static let shared = InferenceService()

    enum Status: Equatable { case idle, loading, ready, failed(String) }

    enum LoadError: LocalizedError {
        case modelNotDownloaded(String)
        case unsupported(String)

        var errorDescription: String? {
            switch self {
            case .modelNotDownloaded(let name): return tr("Download \(name) on the Models page to get suggestions.")
            case .unsupported(let message): return message
            }
        }
    }

    /// What `reload()` needs to know to build a backend.
    struct Selection: Equatable {
        var provider: ProviderKind
        var modelID: String
        var modelName: String
        var fileURL: URL?
        /// The server address as typed, for Ollama and LM Studio ("" means the default).
        var serverAddress: String = ""
        /// How long Ollama keeps the model after a request.
        var serverKeepAlive = LocalServerAPI.keepAlive
        /// `ModelEntry.isBase`.
        var isBase = false
    }

    /// How short the whole Mac is of memory, as macOS tells it.
    enum MemoryPressure { case normal, warning, critical }

    typealias BackendFactory = @MainActor (Selection) throws -> CompletionBackend

    private(set) var status: Status = .idle
    /// For Ollama and LM Studio: whether the server answered the last time the backend was loaded.
    /// nil for the built-in providers and before the first check.
    private(set) var serverReachable: Bool?
    /// While memory is short a model nobody uses is freed sooner. It comes back with the next key, as after a long idle time.
    @ObservationIgnored var memoryPressure = MemoryPressure.normal {
        didSet { sleepIfIdle() }
    }

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let models: ModelStore
    @ObservationIgnored private let makeBackend: BackendFactory
    @ObservationIgnored private let customSelection: (@MainActor () -> Selection)?
    @ObservationIgnored private let idleUnloadInterval: Duration?
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let serverRetryDelay: Duration
    /// When a failed Ollama or LM Studio load may be tried again (the other app may simply not be up yet).
    @ObservationIgnored private var serverRetryAt: ContinuousClock.Instant?
    @ObservationIgnored private var loaded: CompletionBackend?
    @ObservationIgnored private var currentSelection: Selection?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var lastUse: ContinuousClock.Instant
    @ObservationIgnored private var unloadedWhileIdle = false
    @ObservationIgnored private var idleWatcher: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    /// - Parameters:
    ///   - preferences, models: default to the shared instances.
    ///   - idleUnloadInterval: free the model after this long without requests; nil keeps it loaded.
    ///   - serverRetryDelay: how long after a failed Ollama or LM Studio load the next request tries again while
    ///     the server is not up; other server problems wait six times as long.
    ///   - now: the clock for idle times.
    ///   - selection: which model to load; nil follows the model picked in Settings.
    ///   - makeBackend: builds the backend for a selection; the default creates the real backends.
    init(
        preferences: Preferences? = nil,
        models: ModelStore? = nil,
        idleUnloadInterval: Duration? = .seconds(30 * 60),
        serverRetryDelay: Duration = .seconds(5),
        now: @escaping () -> ContinuousClock.Instant = { .now },
        selection: (@MainActor () -> Selection)? = nil,
        makeBackend: BackendFactory? = nil
    ) {
        self.preferences = preferences ?? .shared
        self.models = models ?? .shared
        self.idleUnloadInterval = idleUnloadInterval
        self.serverRetryDelay = serverRetryDelay
        self.now = now
        lastUse = now()
        customSelection = selection
        self.makeBackend = makeBackend ?? Self.makeDefaultBackend
    }

    /// The backend to use right now, or nil when no model is ready.
    /// Asking after an idle unload starts loading again; the next request will find it ready. So does asking a
    /// while after Ollama or LM Studio could not be reached: the other app is often just not up yet (both open at
    /// login), and suggestions must come back once it is, without a visit to the Models page.
    var backend: CompletionBackend? {
        guard status == .ready, let loaded else {
            if unloadedWhileIdle {
                unloadedWhileIdle = false
                Task { await reload() }
            } else if case .failed = status, let retryAt = serverRetryAt, ContinuousClock.now >= retryAt {
                serverRetryAt = nil
                logger.info("Trying the local server again")
                Task { await reload() }
            }
            return nil
        }
        lastUse = now()
        return loaded
    }

    /// (Re)load the backend for `Preferences.provider` and `Preferences.selectedModelID`.
    /// Does nothing when that exact model is already loaded or loading.
    func reload() async {
        let selection = self.selection
        if selection == currentSelection, status == .ready || status == .loading { return }

        loadGeneration += 1
        let generation = loadGeneration
        unloadBackend()
        currentSelection = selection
        status = .loading
        serverReachable = nil
        serverRetryAt = nil

        do {
            let backend = try makeBackend(selection)
            try await backend.prepare()
            guard generation == loadGeneration else { return backend.unload() }
            await warmUp(backend)
            guard generation == loadGeneration else { return backend.unload() }
            loaded = backend
            lastUse = now()
            status = .ready
            if selection.provider.isLocalServer { serverReachable = true }
            startIdleWatcher()
            logger.info("Model ready: \(selection.modelID, privacy: .public)")
        } catch {
            guard generation == loadGeneration else { return }
            if selection.provider.isLocalServer, let serverError = error as? LocalServerError {
                serverReachable = serverError.serverAnswered
                switch serverError.retryDelay {
                case .soon?: serverRetryAt = .now + serverRetryDelay
                case .later?: serverRetryAt = .now + serverRetryDelay * 6
                case nil: break
                }
            } else if selection.provider.isLocalServer {
                serverReachable = false
                serverRetryAt = .now + serverRetryDelay
            }
            status = .failed(error.localizedDescription)
            logger.error("Model unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// For Ollama and LM Studio: why suggestions are off right now, in plain words (e.g. "Ollama isn't running.
    /// Open Ollama and try again."). nil while it works, and always for the built-in providers.
    var serverProblem: String? {
        guard currentSelection?.provider.isLocalServer == true, case .failed(let message) = status else { return nil }
        return message
    }

    /// The loaded (or loading) model is still the one `selection` asks for.
    var holdsSelection: Bool { currentSelection == selection }

    /// True while no model is in memory but typing brings it back: freed after a long idle time, or loading.
    var isAsleep: Bool { status == .idle || status == .loading }

    /// One line for the menu bar menu while the bunny sleeps for the model's sake; nil while it is awake.
    var sleepNote: String? {
        switch status {
        case .idle: return tr("Asleep to save memory. Wakes when you type.")
        case .loading: return tr("Waking up…")
        case .ready, .failed: return nil
        }
    }

    /// Frees the model until the next request, which loads it again.
    func sleep() {
        guard status == .ready else { return }
        unload()
        unloadedWhileIdle = true
    }

    /// Frees the model. Call before the app quits so GPU resources are released cleanly.
    func unload() {
        loadGeneration += 1
        serverRetryAt = nil
        unloadBackend()
        currentSelection = nil
        status = .idle
    }

    // MARK: - Loading

    /// The model `reload()` would load now.
    var selection: Selection {
        if let customSelection { return customSelection() }
        let provider = preferences.provider
        if provider.isLocalServer {
            let model = preferences.serverModel(for: provider)
            return Selection(provider: provider, modelID: model, modelName: model,
                             serverAddress: preferences.serverAddress(for: provider))
        }
        let id = provider == .apple ? ModelCatalog.appleIntelligenceID : preferences.selectedModelID
        let entry = models.entry(for: id) ?? ModelCatalog.entry(for: id)
        return Selection(
            provider: preferences.provider,
            modelID: id,
            modelName: entry?.name ?? id,
            fileURL: preferences.provider == .llama ? models.fileURL(for: id) : nil,
            isBase: entry?.isBase ?? false
        )
    }

    private func unloadBackend() {
        idleWatcher?.cancel()
        idleWatcher = nil
        unloadedWhileIdle = false
        loaded?.cancelAll()
        loaded?.unload()
        loaded = nil
    }

    /// One tiny completion compiles the GPU kernels and fills the cache with the start of the prompt header
    /// (with the user's name, as real requests have it).
    private func warmUp(_ backend: CompletionBackend) async {
        let request = CompletionRequest(
            prefix: tr("Thanks for the update, I"), suffix: "", context: nil, vocabulary: [], maxWords: 2, appName: "",
            writerName: preferences.userName
        )
        do {
            for try await _ in backend.complete(request) {}
        } catch {
            logger.notice("Warm-up failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func makeDefaultBackend(_ selection: Selection) throws -> CompletionBackend {
        switch selection.provider {
        case .llama:
            guard let url = selection.fileURL else { throw LoadError.modelNotDownloaded(selection.modelName) }
            let backend = LlamaBackend(modelURL: url, promptBuilder: .forDownloadedModel(id: selection.modelID))
            if selection.isBase { backend.thresholds = .base }
            backend.readsTextBelowCaret = ModelCatalog.modelsReadingBelowCaret.contains(selection.modelID)
            if SynonymFit.modelIDs.contains(selection.modelID) { backend.synonymFit = SynonymFit.limit }
            return backend
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26, *) { return AppleIntelligenceBackend() }
            #endif
            throw LoadError.unsupported(AppleIntelligence.unavailableReason ?? tr("Apple Intelligence is not available."))
        case .ollama, .lmStudio:
            return LocalServerBackend(provider: selection.provider, address: selection.serverAddress, model: selection.modelID,
                                      keepAlive: selection.serverKeepAlive)
        }
    }

    // MARK: - Idle unload

    private func startIdleWatcher() {
        guard let interval = idleUnloadInterval else { return }
        idleWatcher?.cancel()
        idleWatcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: min(interval, .seconds(60)))
                guard let self, !Task.isCancelled else { return }
                self.sleepIfIdle()
            }
        }
    }

    /// Unloading cancels the watcher; the next load starts a new one.
    private func sleepIfIdle() {
        guard status == .ready, let limit = idleLimit, now() - lastUse >= limit else { return }
        logger.info("Unloading the model after being idle, memory pressure \(String(describing: self.memoryPressure), privacy: .public)")
        sleep()
    }

    private var idleLimit: Duration? {
        // Apple Intelligence, Ollama and LM Studio keep their model in a process of their own.
        guard let interval = idleUnloadInterval, currentSelection?.provider == .llama else { return idleUnloadInterval }
        switch memoryPressure {
        case .normal: return interval
        case .warning: return min(interval, .seconds(5 * 60))
        case .critical: return min(interval, .seconds(60))
        }
    }
}
