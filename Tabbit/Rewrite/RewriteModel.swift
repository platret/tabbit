import Foundation

/// The model that rewrites and translates.
///
/// That is the model picked for it (`Preferences.rewriteModel`). Without a pick it is the suggestion model whenever that
/// follows instructions. A base model (`ModelEntry.isBase`) only continues text, so Rewrite then uses a downloaded chat
/// model, else Apple Intelligence. A model that is not the suggestion model loads next to it when the panel opens (or a
/// Shortcuts rewrite starts) and is freed again soon after the last rewrite.
@MainActor
final class RewriteModel {
    static let shared = RewriteModel()

    private let preferences: Preferences
    private let models: ModelStore
    private let memory: UInt64
    private let appleIsAvailable: @MainActor () -> Bool
    private let main: InferenceService
    private let second: InferenceService
    /// Too little memory for both models at once: the suggestion model sleeps meanwhile and wakes on the next key.
    private let sharesMemory: Bool

    /// - Parameters:
    ///   - preferences, models: default to the shared instances.
    ///   - main: the suggestion model's service.
    ///   - appleIsAvailable: whether Apple Intelligence can be used.
    ///   - makeBackend: builds the second backend; nil creates the real ones.
    init(
        preferences: Preferences? = nil,
        main: InferenceService? = nil,
        models: ModelStore? = nil,
        memory: UInt64 = ProcessInfo.processInfo.physicalMemory,
        appleIsAvailable: @escaping @MainActor () -> Bool = { AppleIntelligence.unavailableReason == nil },
        makeBackend: InferenceService.BackendFactory? = nil
    ) {
        let models = models ?? .shared
        let preferences = preferences ?? .shared
        self.preferences = preferences
        self.models = models
        self.memory = memory
        self.appleIsAvailable = appleIsAvailable
        self.main = main ?? .shared
        sharesMemory = memory < 12_000_000_000
        second = InferenceService(
            preferences: preferences,
            models: models,
            idleUnloadInterval: .seconds(sharesMemory ? 60 : 180),
            selection: {
                preferences.rewriteModel.map { Self.selection(for: $0, preferences: preferences, models: models) }
                    ?? Self.automaticSelection(in: models, appleIsAvailable: appleIsAvailable())
            },
            makeBackend: makeBackend
        )
    }

    private var usesSecond: Bool {
        let suggestions = main.selection
        guard let choice else { return suggestions.isBase }
        return choice != ModelChoice(provider: suggestions.provider, modelID: suggestions.modelID)
    }
    private var service: InferenceService { usesSecond ? second : main }

    /// The model to use right now, or nil while none is ready.
    var backend: CompletionBackend? {
        // Another model was picked meanwhile, or its server moved.
        if usesSecond, second.status == .ready, !second.holdsSelection { second.unload() }
        return service.backend
    }

    /// Why nothing can be rewritten, in plain words; nil when a model is ready or can be loaded.
    var problem: String? {
        if backend?.isReady == true { return nil }
        if choiceIsMissing { return tr("The model picked for Rewrite is gone. Pick another in Settings › Models.") }
        if let missing = missingModel {
            return tr("Rewrite needs a second model. Download \(missing) in Settings › Models.")
        }
        guard !usesSecond, case .failed = main.status else { return nil }
        return main.serverProblem ?? tr("No model loaded. Open Settings › Models.")
    }

    /// The model to download before anything can be rewritten: the suggestion model is a base model and there is no
    /// chat model yet. nil when Rewrite has a model.
    var missingModel: String? {
        guard choice == nil, usesSecond else { return nil }
        let selection = second.selection
        return selection.provider == .llama && selection.fileURL == nil ? selection.modelName : nil
    }

    /// Loads the model if needed and waits until it is ready.
    func load() async throws -> CompletionBackend {
        if usesSecond {
            if missingModel != nil || choiceIsMissing { throw TabbitIntentError.noModel(problem) }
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

    // MARK: - The pick in Settings

    /// The user's pick; nil means automatic.
    var choice: ModelChoice? { preferences.rewriteModel }

    /// The model rewrites use now, picked or not.
    var current: ModelChoice {
        let selection = service.selection
        return ModelChoice(provider: selection.provider, modelID: selection.modelID)
    }

    /// Frees the model picked before.
    func choose(_ choice: ModelChoice?) {
        guard choice != self.choice else { return }
        preferences.rewriteModel = choice
        second.unload()
    }

    /// The picked file is no longer in the models folder. (A server says itself when it lost a model.)
    var choiceIsMissing: Bool {
        guard let choice, choice.provider == .llama else { return false }
        return models.fileURL(for: choice.modelID) == nil
    }

    /// What can be picked besides server models: chat models and own files on this Mac, and Apple Intelligence.
    var choices: [ModelEntry] {
        models.catalog.filter { entry in
            switch entry.provider {
            case .llama: return !entry.isBase && models.state(for: entry.id) == .installed
            case .apple: return appleIsAvailable()
            case .ollama, .lmStudio: return false
            }
        }
    }

    /// What nil stands for right now.
    var automaticTitle: String {
        guard main.selection.isBase else { return tr("Same as suggestions") }
        return tr("Automatic (\(Self.automaticSelection(in: models, appleIsAvailable: appleIsAvailable()).modelName))")
    }

    /// Set when the picked model leaves this Mac little memory for other apps. Only for models Tabbit loads itself.
    var memoryWarning: String? {
        guard let choice, choice.provider == .llama, usesSecond, !choiceIsMissing else { return nil }
        let suggestions = main.selection
        var bytes = models.entry(for: choice.modelID)?.sizeBytes ?? 0
        // With little memory the suggestion model sleeps meanwhile.
        let both = suggestions.provider == .llama && suggestions.fileURL != nil && !sharesMemory
        if both { bytes += models.entry(for: suggestions.modelID)?.sizeBytes ?? 0 }
        // Loaded, a model takes about a tenth more than its file (measured with Gemma 4 E2B and E4B).
        let needed = Double(bytes) * 1.1
        guard needed > Double(memory) * 0.6 else { return nil }
        let size = ModelCatalog.formattedSize(Int64(needed))
        return both ? tr("Needs about \(size) of memory together with the suggestion model. Your Mac may get slow.")
            : tr("Needs about \(size) of memory. Your Mac may get slow.")
    }

    private static func selection(for choice: ModelChoice, preferences: Preferences,
                                  models: ModelStore) -> InferenceService.Selection {
        guard !choice.provider.isLocalServer else {
            return .init(provider: choice.provider, modelID: choice.modelID, modelName: choice.modelID,
                         serverAddress: preferences.serverAddress(for: choice.provider),
                         serverKeepAlive: LocalServerAPI.rewriteKeepAlive)
        }
        let entry = models.entry(for: choice.modelID) ?? ModelCatalog.entry(for: choice.modelID)
        return .init(provider: choice.provider, modelID: choice.modelID, modelName: entry?.name ?? choice.modelID,
                     fileURL: choice.provider == .llama ? models.fileURL(for: choice.modelID) : nil)
    }

    private static func automaticSelection(in models: ModelStore, appleIsAvailable: Bool) -> InferenceService.Selection {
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
