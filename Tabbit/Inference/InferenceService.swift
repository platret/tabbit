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
            case .modelNotDownloaded(let name): return "Download \(name) on the Models page to get suggestions."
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
    }

    typealias BackendFactory = @MainActor (Selection) throws -> CompletionBackend

    private(set) var status: Status = .idle

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let models: ModelStore
    @ObservationIgnored private let makeBackend: BackendFactory
    @ObservationIgnored private let idleUnloadInterval: Duration?
    @ObservationIgnored private var loaded: CompletionBackend?
    @ObservationIgnored private var currentSelection: Selection?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var lastUse = ContinuousClock.now
    @ObservationIgnored private var unloadedWhileIdle = false
    @ObservationIgnored private var idleWatcher: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    /// - Parameters:
    ///   - preferences, models: default to the shared instances.
    ///   - idleUnloadInterval: free the model after this long without requests; nil keeps it loaded.
    ///   - makeBackend: builds the backend for a selection; the default creates the real backends.
    init(
        preferences: Preferences? = nil,
        models: ModelStore? = nil,
        idleUnloadInterval: Duration? = .seconds(30 * 60),
        makeBackend: BackendFactory? = nil
    ) {
        self.preferences = preferences ?? .shared
        self.models = models ?? .shared
        self.idleUnloadInterval = idleUnloadInterval
        self.makeBackend = makeBackend ?? Self.makeDefaultBackend
    }

    /// The backend to use right now, or nil when no model is ready.
    /// Asking after an idle unload starts loading again; the next request will find it ready.
    var backend: CompletionBackend? {
        guard status == .ready, let loaded else {
            if unloadedWhileIdle {
                unloadedWhileIdle = false
                Task { await reload() }
            }
            return nil
        }
        lastUse = .now
        return loaded
    }

    /// (Re)load the backend for `Preferences.provider` and `Preferences.selectedModelID`.
    /// Does nothing when that exact model is already loaded or loading.
    func reload() async {
        let selection = currentPreferenceSelection()
        if selection == currentSelection, status == .ready || status == .loading { return }

        loadGeneration += 1
        let generation = loadGeneration
        unloadBackend()
        currentSelection = selection
        status = .loading

        do {
            let backend = try makeBackend(selection)
            try await backend.prepare()
            guard generation == loadGeneration else { return backend.unload() }
            await warmUp(backend)
            guard generation == loadGeneration else { return backend.unload() }
            loaded = backend
            lastUse = .now
            status = .ready
            startIdleWatcher()
            logger.info("Model ready: \(selection.modelID, privacy: .public)")
        } catch {
            guard generation == loadGeneration else { return }
            status = .failed(error.localizedDescription)
            logger.error("Model unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Frees the model. Call before the app quits so GPU resources are released cleanly.
    func unload() {
        loadGeneration += 1
        unloadBackend()
        currentSelection = nil
        status = .idle
    }

    // MARK: - Loading

    private func currentPreferenceSelection() -> Selection {
        let id = preferences.provider == .apple ? ModelCatalog.appleIntelligenceID : preferences.selectedModelID
        let entry = models.entry(for: id) ?? ModelCatalog.entry(for: id)
        return Selection(
            provider: preferences.provider,
            modelID: id,
            modelName: entry?.name ?? id,
            fileURL: preferences.provider == .llama ? models.fileURL(for: id) : nil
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
            prefix: "Thanks for the update, I", suffix: "", context: nil, vocabulary: [], maxWords: 2, appName: "",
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
            return LlamaBackend(modelURL: url)
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26, *) { return AppleIntelligenceBackend() }
            #endif
            throw LoadError.unsupported(AppleIntelligence.unavailableReason ?? "Apple Intelligence is not available.")
        case .mlx:
            throw LoadError.unsupported("MLX models are not supported yet. Pick a GGUF model instead.")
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
                if self.status == .ready, ContinuousClock.now - self.lastUse >= interval {
                    self.logger.info("Unloading the model after being idle")
                    self.unload()
                    self.unloadedWhileIdle = true
                    return
                }
            }
        }
    }
}
