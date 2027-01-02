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
        try Data([0]).write(to: folder.appendingPathComponent("gemma-4-E2B.i1-Q4_K_M.gguf"))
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
        XCTAssertEqual(selection.modelID, "gemma-4-e2b-base")
        XCTAssertTrue(selection.isBase)
        XCTAssertEqual(selection.fileURL?.lastPathComponent, "gemma-4-E2B.i1-Q4_K_M.gguf")
        XCTAssertTrue(backend.prepared)
        XCTAssertEqual(backend.completions, 1, "Warm-up runs one completion")
        XCTAssertTrue(service.backend === backend)
    }

    func testMissingModelFileFailsWithAHelpfulMessage() async {
        let service = makeService()
        await service.reload()
        XCTAssertEqual(service.status, .failed("Download Gemma 4 E2B Base on the Models page to get suggestions."))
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

    // MARK: Low memory

    private func makeService(now: @escaping () -> ContinuousClock.Instant) -> InferenceService {
        InferenceService(preferences: preferences, models: models, now: now) { [unowned self] selection in
            let backend = FakeBackend(kind: selection.provider)
            created.append((selection, backend))
            return backend
        }
    }

    func testTheModelIsFreedSoonerWhenTheMacRunsLowOnMemory() async throws {
        try installSelectedModel()
        var time = ContinuousClock.now
        let service = makeService(now: { time })
        await service.reload()

        time += .seconds(4 * 60)
        service.memoryPressure = .warning
        XCTAssertEqual(service.status, .ready, "used a moment ago")
        service.memoryPressure = .critical
        XCTAssertEqual(service.status, .idle)
        XCTAssertTrue(created[0].1.unloaded)
        XCTAssertNotNil(service.sleepNote)

        XCTAssertNil(service.backend, "typing loads it again")
        await waitUntil { service.status == .ready }
        XCTAssertEqual(service.status, .ready)

        time += .seconds(30)
        service.memoryPressure = .warning
        service.memoryPressure = .critical
        XCTAssertEqual(service.status, .ready, "the user is typing")
        time += .seconds(6 * 60)
        service.memoryPressure = .normal
        XCTAssertEqual(service.status, .ready, "enough memory again")
        service.memoryPressure = .warning
        XCTAssertEqual(service.status, .idle)
    }

    /// Those models live in another process, so letting go of them frees nothing.
    func testLowMemoryLeavesModelsOfOtherProcessesAlone() async {
        preferences.provider = .apple
        var time = ContinuousClock.now
        let service = makeService(now: { time })
        await service.reload()
        time += .seconds(10 * 60)
        service.memoryPressure = .critical
        XCTAssertEqual(service.status, .ready)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
