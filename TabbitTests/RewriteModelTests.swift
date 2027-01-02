import XCTest
@testable import Tabbit

@MainActor
final class RewriteModelTests: XCTestCase {
    private final class FakeBackend: CompletionBackend {
        let kind: ProviderKind
        private(set) var isReady = false
        init(kind: ProviderKind) { self.kind = kind }
        func prepare() async throws { isReady = true }
        func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { $0.finish() } }
        func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { $0.finish() } }
        func cancelAll() {}
        func unload() { isReady = false }
    }

    private let baseFile = "gemma-4-E2B.i1-Q4_K_M.gguf"
    private let chatFile = "gemma-4-E2B-it-Q4_K_M.gguf"
    private var folder: URL!
    private var preferences: Preferences!
    private var models: ModelStore!
    private var main: InferenceService!
    private var loaded: [String] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RewriteModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        preferences = Preferences(defaults: UserDefaults(suiteName: "RewriteModelTests-\(UUID().uuidString)")!)
        models = ModelStore(preferences: preferences, modelsFolder: folder) {}
        loaded = []
        main = InferenceService(preferences: preferences, models: models, idleUnloadInterval: nil, makeBackend: makeBackend)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeBackend(_ selection: InferenceService.Selection) throws -> CompletionBackend {
        if selection.provider == .llama, selection.fileURL == nil {
            throw InferenceService.LoadError.modelNotDownloaded(selection.modelName)
        }
        loaded.append(selection.modelID)
        return FakeBackend(kind: selection.provider)
    }

    private func makeModel(memory: UInt64 = 16_000_000_000, apple: Bool = false) -> RewriteModel {
        RewriteModel(preferences: preferences, main: main, models: models, memory: memory, appleIsAvailable: { apple }, makeBackend: makeBackend)
    }

    private func install(_ files: String...) throws {
        for file in files { try Data([0]).write(to: folder.appendingPathComponent(file)) }
        models.refresh()
    }

    func testAChatModelDoesBoth() async throws {
        try install(chatFile)
        preferences.selectedModelID = "gemma-4-e2b"
        await main.reload()
        let model = makeModel()
        XCTAssertNil(model.problem)
        let backend = try await model.load()
        XCTAssertTrue(backend === main.backend)
        XCTAssertEqual(loaded, ["gemma-4-e2b"], "no second copy")
    }

    func testABaseModelLeavesRewritingToTheChatModel() async throws {
        try install(baseFile, chatFile)
        await main.reload()
        let model = makeModel(apple: true)
        XCTAssertNil(model.problem, "it can be loaded")
        XCTAssertNil(model.backend)
        let backend = try await model.load()
        XCTAssertEqual(loaded, ["gemma-4-e2b-base", "gemma-4-e2b"])
        XCTAssertTrue(backend === model.backend)
        XCTAssertFalse(backend === main.backend)
        XCTAssertEqual(main.status, .ready, "enough memory for both")
        model.unload()
        XCTAssertFalse(backend.isReady)
    }

    func testWithLittleMemoryTheSuggestionModelSleepsMeanwhile() async throws {
        try install(baseFile, chatFile)
        await main.reload()
        _ = try await makeModel(memory: 8_589_934_592).load()
        XCTAssertTrue(main.isAsleep)
        XCTAssertNil(main.backend, "the next request wakes it")
        for _ in 0..<50 where main.status != .ready { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(main.status, .ready)
    }

    func testWithoutAChatModelAppleIntelligenceRewrites() async throws {
        try install(baseFile)
        await main.reload()
        let backend = try await makeModel(apple: true).load()
        XCTAssertEqual(backend.kind, .apple)
    }

    func testSaysWhichModelIsMissing() async throws {
        try install(baseFile)
        await main.reload()
        let model = makeModel()
        XCTAssertEqual(model.missingModel, "Gemma 4 E2B")
        XCTAssertEqual(model.problem, "Rewrite needs a second model. Download Gemma 4 E2B in Settings › Models.")
        do {
            _ = try await model.load()
            XCTFail("nothing to load")
        } catch {}
        XCTAssertEqual(loaded, ["gemma-4-e2b-base"])
    }

    func testNamesTheProblemOfTheSuggestionModel() async {
        preferences.selectedModelID = "gemma-4-e2b"
        await main.reload()
        XCTAssertEqual(makeModel().problem, "No model loaded. Open Settings › Models.")

        preferences.provider = .ollama
        let failure = LocalServerError.notRunning(.ollama)
        let server = InferenceService(preferences: preferences, models: models, makeBackend: { _ in throw failure })
        await server.reload()
        let model = RewriteModel(preferences: preferences, main: server, models: models, appleIsAvailable: { false })
        XCTAssertEqual(model.problem, failure.localizedDescription)
    }

    // MARK: The pick in Settings

    private let bigFile = "gemma-4-E4B-it-Q4_K_M.gguf"
    private let big = ModelChoice(provider: .llama, modelID: "gemma-4-e4b")

    func testThePickedModelRewritesNextToTheSuggestionModel() async throws {
        try install(chatFile, bigFile)
        preferences.selectedModelID = "gemma-4-e2b"
        await main.reload()
        let model = makeModel()
        model.choose(big)
        XCTAssertNil(model.problem)
        let backend = try await model.load()
        XCTAssertEqual(loaded, ["gemma-4-e2b", "gemma-4-e4b"])
        XCTAssertFalse(backend === main.backend)
        XCTAssertEqual(main.status, .ready)
        XCTAssertEqual(model.current, big)
        XCTAssertEqual(preferences.suggestionModel, ModelChoice(provider: .llama, modelID: "gemma-4-e2b"))
        model.choose(nil)
        XCTAssertEqual(model.current, preferences.suggestionModel)
    }

    func testPickingTheSuggestionModelLoadsNoSecondCopy() async throws {
        try install(chatFile, bigFile)
        preferences.selectedModelID = "gemma-4-e4b"
        await main.reload()
        let model = makeModel()
        model.choose(big)
        let backend = try await model.load()
        XCTAssertTrue(backend === main.backend)
        XCTAssertEqual(loaded, ["gemma-4-e4b"])
        XCTAssertNil(model.memoryWarning)
    }

    func testPickingAnotherModelFreesTheOneBefore() async throws {
        try install(baseFile, chatFile, bigFile)
        await main.reload()
        let model = makeModel()
        let first = try await model.load()
        model.choose(big)
        XCTAssertFalse(first.isReady)
        XCTAssertNil(model.backend)
        _ = try await model.load()
        XCTAssertEqual(loaded, ["gemma-4-e2b-base", "gemma-4-e2b", "gemma-4-e4b"])
        model.choose(nil)
        _ = try await model.load()
        XCTAssertEqual(loaded.last, "gemma-4-e2b")
    }

    func testDeletingThePickedModelGoesBackToAutomatic() throws {
        try install(chatFile, bigFile)
        preferences.rewriteModel = big
        models.delete("gemma-4-e2b")
        XCTAssertEqual(preferences.rewriteModel, big, "another model")
        models.delete("gemma-4-e4b")
        XCTAssertNil(preferences.rewriteModel)
    }

    func testAFileThatDisappearedIsNamedAndNotReplaced() async throws {
        try install(baseFile, chatFile, bigFile)
        await main.reload()
        let model = makeModel()
        model.choose(big)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(bigFile))
        models.refresh()
        XCTAssertTrue(model.choiceIsMissing)
        XCTAssertEqual(model.problem, "The model picked for Rewrite is gone. Pick another in Settings › Models.")
        do {
            _ = try await model.load()
            XCTFail("must not switch to another model")
        } catch {}
        XCTAssertEqual(loaded, ["gemma-4-e2b-base"])
    }

    func testAServerModelIsFreedSoonAndFollowsItsAddress() async throws {
        try install(baseFile)
        await main.reload()
        var selections: [InferenceService.Selection] = []
        let model = RewriteModel(preferences: preferences, main: main, models: models, appleIsAvailable: { false }) {
            selections.append($0)
            return FakeBackend(kind: $0.provider)
        }
        model.choose(ModelChoice(provider: .ollama, modelID: "gemma3:12b"))
        _ = try await model.load()
        XCTAssertEqual(selections.last?.modelID, "gemma3:12b")
        XCTAssertEqual(selections.last?.serverKeepAlive, "3m")
        XCTAssertNil(model.memoryWarning)
        preferences.setServerAddress("localhost:9999", for: .ollama)
        XCTAssertNil(model.backend, "the old server")
        _ = try await model.load()
        XCTAssertEqual(selections.last?.serverAddress, "localhost:9999")
    }

    func testOffersOnlyInstalledModelsThatFollowInstructions() throws {
        try install(baseFile, bigFile, "mine.gguf")
        XCTAssertEqual(makeModel(apple: true).choices.map(\.id), ["gemma-4-e4b", "custom:mine.gguf", ModelCatalog.appleIntelligenceID])
        XCTAssertEqual(makeModel().choices.map(\.id), ["gemma-4-e4b", "custom:mine.gguf"])
    }

    func testTitles() throws {
        try install(baseFile, chatFile, "mine.gguf")
        let model = makeModel()
        XCTAssertEqual(model.automaticTitle, "Automatic (Gemma 4 E2B)")
        preferences.selectedModelID = "gemma-4-e2b"
        XCTAssertEqual(model.automaticTitle, "Same as suggestions")
        XCTAssertEqual(models.title(of: big), "Gemma 4 E4B")
        XCTAssertEqual(models.title(of: .init(provider: .llama, modelID: "custom:mine.gguf")), "mine")
        XCTAssertEqual(models.title(of: .init(provider: .ollama, modelID: "qwen3:8b")), "qwen3:8b")
    }

    func testWarnsWhenBothModelsLeaveLittleMemory() throws {
        try install("gemma-4-E4B.i1-Q4_K_M.gguf", baseFile, bigFile)
        preferences.selectedModelID = "gemma-4-e4b-base"
        preferences.rewriteModel = big
        let gb: UInt64 = 1_073_741_824
        XCTAssertEqual(makeModel(memory: 16 * gb).memoryWarning,
                       "Needs about 11.3 GB of memory together with the suggestion model. Your Mac may get slow.")
        XCTAssertNil(makeModel(memory: 24 * gb).memoryWarning)
        XCTAssertEqual(makeModel(memory: 8 * gb).memoryWarning, "Needs about 5.5 GB of memory. Your Mac may get slow.",
                       "the suggestion model sleeps meanwhile")
        preferences.selectedModelID = "gemma-4-e2b-base"
        XCTAssertNil(makeModel(memory: 16 * gb).memoryWarning)
        preferences.rewriteModel = nil
        XCTAssertNil(makeModel(memory: 8 * gb).memoryWarning)
    }

    func testThePickIsStored() {
        let defaults = UserDefaults(suiteName: "RewriteModelTests-\(UUID().uuidString)")!
        XCTAssertNil(Preferences(defaults: defaults).rewriteModel, "nothing changes for existing users")
        Preferences(defaults: defaults).rewriteModel = big
        XCTAssertEqual(Preferences(defaults: defaults).rewriteModel, big)
        Preferences(defaults: defaults).rewriteModel = nil
        XCTAssertNil(Preferences(defaults: defaults).rewriteModel)
    }
}
