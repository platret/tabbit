import Foundation

/// The model that rewrites and translates.
///
/// That is the suggestion model whenever it follows instructions. A base model (`ModelEntry.isBase`) only continues
/// text, so Rewrite then uses a second one: a downloaded chat model, else Apple Intelligence. It loads when the panel
/// opens (or a Shortcuts rewrite starts) and is freed again soon after the last rewrite.
@MainActor
final class RewriteModel {
    static let shared = RewriteModel()

    private let main: InferenceService
    private let second: InferenceService
    /// Too little memory for both models at once: the suggestion model sleeps meanwhile and wakes on the next key.
    private let sharesMemory: Bool

    /// - Parameters:
    ///   - main: the suggestion model's service.
    ///   - appleIsAvailable: whether Apple Intelligence can be used.
    ///   - makeBackend: builds the second backend; nil creates the real ones.
    init(
        main: InferenceService? = nil,
        models: ModelStore? = nil,
        memory: UInt64 = ProcessInfo.processInfo.physicalMemory,
        appleIsAvailable: @escaping @MainActor () -> Bool = { AppleIntelligence.unavailableReason == nil },
        makeBackend: InferenceService.BackendFactory? = nil
    ) {
        let models = models ?? .shared
        self.main = main ?? .shared
        sharesMemory = memory < 12_000_000_000
        second = InferenceService(
            models: models,
            idleUnloadInterval: .seconds(sharesMemory ? 60 : 180),
            selection: { Self.selection(in: models, appleIsAvailable: appleIsAvailable()) },
            makeBackend: makeBackend
        )
    }

    private var usesSecond: Bool { main.selection.isBase }
    private var service: InferenceService { usesSecond ? second : main }

    /// The model to use right now, or nil while none is ready.
    var backend: CompletionBackend? { service.backend }

    /// Why nothing can be rewritten, in plain words; nil when a model is ready or can be loaded.
    var problem: String? {
        if backend?.isReady == true { return nil }
        if let missing = missingModel {
            return "Rewrite needs a second model. Download \(missing) in Settings › Models."
        }
        guard !usesSecond, case .failed = main.status else { return nil }
        return main.serverProblem ?? "No model loaded. Open Settings › Models."
    }

    /// The model to download before anything can be rewritten: the suggestion model is a base model and there is no
    /// chat model yet. nil when Rewrite has a model.
    var missingModel: String? {
        guard usesSecond else { return nil }
        let selection = second.selection
        return selection.provider == .llama && selection.fileURL == nil ? selection.modelName : nil
    }

    /// Loads the model if needed and waits until it is ready.
    func load() async throws -> CompletionBackend {
        if usesSecond {
            if missingModel != nil { throw TabbitIntentError.noModel(problem) }
            if sharesMemory, second.selection.provider == .llama { main.sleep() }
            await second.reload()
        }
        return try await IntentBackendWaiter.waitForBackend(probe: IntentBackendWaiter.liveProbe(service))
    }

    func unload() { second.unload() }

    var memoryPressure: InferenceService.MemoryPressure {
        get { second.memoryPressure }
        set { second.memoryPressure = newValue }
    }

    private static func selection(in models: ModelStore, appleIsAvailable: Bool) -> InferenceService.Selection {
        if let chat = models.installedChatModel {
            return .init(provider: .llama, modelID: chat.id, modelName: chat.name, fileURL: models.fileURL(for: chat.id))
        }
        if appleIsAvailable {
            return .init(provider: .apple, modelID: ModelCatalog.appleIntelligenceID, modelName: "Apple Intelligence")
        }
        let id = ModelCatalog.rewriteModelID
        return .init(provider: .llama, modelID: id, modelName: models.entry(for: id)?.name ?? id)
    }
}
