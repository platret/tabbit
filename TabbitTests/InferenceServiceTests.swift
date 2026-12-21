import XCTest
@testable import Tabbit

@MainActor
final class InferenceServiceTests: XCTestCase {
    /// Records what the service does with it.
    private final class FakeBackend: CompletionBackend {
        let kind: ProviderKind
        var prepareError: Error?
        private(set) var prepared = false
        private(set) var completions = 0
        private(set) var unloaded = false

        init(kind: ProviderKind) { self.kind = kind }

        var isReady: Bool { prepared && !unloaded }
        func prepare() async throws {
            if let prepareError { throw prepareError }
            prepared = true
        }
        func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
            completions += 1
            return AsyncThrowingStream { $0.yield(" ok"); $0.finish() }
        }
        func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { $0.finish() }
        }
        func cancelAll() {}
        func unload() { unloaded = true }
    }

    private struct Failure: LocalizedError {
        var errorDescription: String? { "boom" }
    }

    private var folder: URL!
    private var preferences: Preferences!
    private var models: ModelStore!
    private var created: [(InferenceService.Selection, FakeBackend)] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("InferenceServiceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        preferences = Preferences(defaults: UserDefaults(suiteName: "InferenceServiceTests-\(UUID().uuidString)")!)
        models = ModelStore(preferences: preferences, modelsFolder: folder) {}
        created = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeService(idleUnload: Duration? = nil, failing: Bool = false) -> InferenceService {
        InferenceService(preferences: preferences, models: models, idleUnloadInterval: idleUnload) { [unowned self] selection in
            if selection.provider == .llama, selection.fileURL == nil {
                throw InferenceService.LoadError.modelNotDownloaded(selection.modelName)
            }
            let backend = FakeBackend(kind: selection.provider)
            if failing { backend.prepareError = Failure() }
            created.append((selection, backend))
            return backend
        }
    }

    private func installSelectedModel() throws {
        try Data([0]).write(to: folder.appendingPathComponent("gemma-4-E2B-it-Q4_K_M.gguf"))
        models.refresh()
    }

    func testLoadsPreparesAndWarmsUpTheSelectedModel() async throws {
        try installSelectedModel()
        let service = makeService()
        XCTAssertEqual(service.status, .idle)
        XCTAssertNil(service.backend)

        await service.reload()

        XCTAssertEqual(service.status, .ready)
        let (selection, backend) = try XCTUnwrap(created.first)
        XCTAssertEqual(selection.modelID, "gemma-4-e2b")
        XCTAssertEqual(selection.fileURL?.lastPathComponent, "gemma-4-E2B-it-Q4_K_M.gguf")
        XCTAssertTrue(backend.prepared)
        XCTAssertEqual(backend.completions, 1, "Warm-up runs one completion")
        XCTAssertTrue(service.backend === backend)
    }

    func testMissingModelFileFailsWithAHelpfulMessage() async {
        let service = makeService()
        await service.reload()
        XCTAssertEqual(service.status, .failed("Download Gemma 4 E2B on the Models page to get suggestions."))
        XCTAssertNil(service.backend)
    }

    func testPrepareErrorIsReported() async throws {
        try installSelectedModel()
        let service = makeService(failing: true)
        await service.reload()
        XCTAssertEqual(service.status, .failed("boom"))
    }

    func testReloadIsANoOpForTheSameSelection() async throws {
        try installSelectedModel()
        let service = makeService()
        await service.reload()
        await service.reload()
        XCTAssertEqual(created.count, 1)
    }

    func testChangingTheSelectionUnloadsTheOldBackend() async throws {
        try installSelectedModel()
        try Data([0]).write(to: folder.appendingPathComponent("Qwen3-4B-Q4_K_M.gguf"))
        models.refresh()
        let service = makeService()
        await service.reload()
        preferences.selectedModelID = "qwen-3-4b"
        await service.reload()

        XCTAssertEqual(created.count, 2)
        XCTAssertTrue(created[0].1.unloaded)
        XCTAssertFalse(created[1].1.unloaded)
        XCTAssertTrue(service.backend === created[1].1)
    }

    func testAppleProviderIgnoresTheGGUFSelection() async throws {
        preferences.provider = .apple
        let service = makeService()
        await service.reload()
        XCTAssertEqual(created.first?.0.modelID, ModelCatalog.appleIntelligenceID)
        XCTAssertNil(created.first?.0.fileURL)
        XCTAssertEqual(created.first?.1.kind, .apple)
    }

    func testUnloadFreesTheBackend() async throws {
        try installSelectedModel()
        let service = makeService()
        await service.reload()
        service.unload()
        XCTAssertEqual(service.status, .idle)
        XCTAssertTrue(created[0].1.unloaded)
        XCTAssertNil(service.backend)
    }

    func testIdleUnloadThenReloadOnDemand() async throws {
        try installSelectedModel()
        let service = makeService(idleUnload: .milliseconds(50))
        await service.reload()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(service.status, .idle)
        XCTAssertTrue(created[0].1.unloaded)
        XCTAssertTrue(service.isAsleep)
        XCTAssertEqual(service.sleepNote, "Asleep to save memory. Wakes when you type.")

        XCTAssertNil(service.backend, "The first request after an idle unload starts loading")
        XCTAssertTrue(service.isAsleep, "still asleep until the model is back")
        for _ in 0..<50 where service.status != .ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(service.status, .ready)
        XCTAssertEqual(created.count, 2)
        XCTAssertFalse(service.isAsleep)
        XCTAssertNil(service.sleepNote)
    }

    /// Typing does not bring back a model that cannot load, so the bunny does not pretend to nap.
    func testAModelThatFailedToLoadIsNotAsleep() async throws {
        try installSelectedModel()
        let service = makeService(failing: true)
        await service.reload()
        XCTAssertFalse(service.isAsleep)
        XCTAssertNil(service.sleepNote)
    }

    func testDefaultFactoryRejectsMLX() async {
        preferences.provider = .mlx
        let service = InferenceService(preferences: preferences, models: models, idleUnloadInterval: nil)
        await service.reload()
        XCTAssertEqual(service.status, .failed("MLX models are not supported yet. Pick a GGUF model instead."))
    }
}
