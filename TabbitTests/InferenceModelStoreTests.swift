import XCTest
@testable import Tabbit

@MainActor
final class InferenceModelStoreTests: XCTestCase {
    private var folder: URL!
    private var preferences: Preferences!
    private var selectionChanges = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("InferenceModelStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        preferences = Preferences(defaults: UserDefaults(suiteName: "InferenceModelStoreTests-\(UUID().uuidString)")!)
        selectionChanges = 0
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeStore() -> ModelStore {
        ModelStore(preferences: preferences, modelsFolder: folder) { [weak self] in self?.selectionChanges += 1 }
    }

    private func touch(_ name: String, bytes: Int = 16) throws {
        try Data(repeating: 0, count: bytes).write(to: folder.appendingPathComponent(name))
    }

    // MARK: Catalog

    func testCatalogMatchesTheModelsPage() {
        let ids = ModelCatalog.entries.map(\.id)
        XCTAssertEqual(ids, ["gemma-4-e4b-base", "gemma-4-e2b-base", "gemma-4-e4b", "gemma-4-e2b", "gemma-3-4b", "qwen-3-1.7b", "gemma-3-1b", "qwen-3-4b", "llama-3.1-8b", "apple-intelligence"])
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ModelCatalog.entries.filter(\.recommended).map(\.id), [ModelCatalog.defaultModelID])
        XCTAssertEqual(ModelCatalog.defaultModelID, Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!).selectedModelID)
    }

    func testGGUFEntriesPointAtHuggingFaceFiles() throws {
        for entry in ModelCatalog.entries where entry.provider == .llama {
            let url = try XCTUnwrap(entry.downloadURL, entry.id)
            XCTAssertEqual(url.host, "huggingface.co")
            XCTAssertTrue(url.path.hasPrefix(entry.isBase ? "/mradermacher/" : "/unsloth/"), entry.id)
            XCTAssertEqual(url.lastPathComponent, entry.fileName)
            XCTAssertNotNil(url.path.range(of: "/resolve/[0-9a-f]{40}/", options: .regularExpression), entry.id)
            XCTAssertTrue(entry.fileName.hasSuffix("Q4_K_M.gguf"))
            XCTAssertGreaterThan(entry.sizeBytes, 500_000_000)
        }
        XCTAssertEqual(ModelCatalog.entry(for: "gemma-4-e2b")?.detail, "3.1 GB · runs on this Mac with llama.cpp")
    }

    func testRewriteCanUseTheChatModelsOnly() throws {
        XCTAssertEqual(ModelCatalog.entry(for: ModelCatalog.defaultModelID)?.isBase, true)
        XCTAssertEqual(ModelCatalog.entry(for: ModelCatalog.rewriteModelID)?.isBase, false)
        let store = makeStore()
        try touch("gemma-4-E2B.i1-Q4_K_M.gguf")
        try touch("my-own.gguf")
        store.refresh()
        XCTAssertNil(store.installedChatModel, "a base model and a file of unknown kind")
        try touch("gemma-3-1b-it-Q4_K_M.gguf")
        store.refresh()
        XCTAssertEqual(store.installedChatModel?.id, "gemma-3-1b")
        try touch("gemma-4-E2B-it-Q4_K_M.gguf")
        store.refresh()
        XCTAssertEqual(store.installedChatModel?.id, ModelCatalog.rewriteModelID)
    }

    func testWhoeverSetTabbitUpBeforeKeepsTheirModel() {
        for key in ["hasCompletedOnboarding", "onboardingVersion"] {
            let defaults = UserDefaults(suiteName: UUID().uuidString)!
            defaults.set(1, forKey: key)
            XCTAssertEqual(Preferences(defaults: defaults).selectedModelID, "gemma-4-e2b", key)
        }
        let fresh = UserDefaults(suiteName: UUID().uuidString)!
        let preferences = Preferences(defaults: fresh)
        XCTAssertEqual(preferences.selectedModelID, ModelCatalog.defaultModelID)
        preferences.hasCompletedOnboarding = true
        XCTAssertEqual(Preferences(defaults: fresh).selectedModelID, ModelCatalog.defaultModelID, "stays after the tour")
    }

    func testAppleIntelligenceEntry() throws {
        let apple = try XCTUnwrap(ModelCatalog.entry(for: ModelCatalog.appleIntelligenceID))
        XCTAssertEqual(apple.provider, .apple)
        XCTAssertNil(apple.downloadURL)
    }

    // MARK: Folder scanning

    func testRefreshFindsCatalogAndCustomFiles() throws {
        try touch("gemma-3-1b-it-Q4_K_M.gguf")
        try touch("my-finetune.Q5_K_M.gguf", bytes: 2048)
        try touch("notes.txt")
        let store = makeStore()
        store.refresh()

        XCTAssertEqual(store.state(for: "gemma-3-1b"), .installed)
        XCTAssertEqual(store.state(for: "gemma-4-e2b"), .notInstalled)
        let custom = try XCTUnwrap(store.catalog.first { $0.vendor == .custom })
        XCTAssertEqual(custom.id, "custom:my-finetune.Q5_K_M.gguf")
        XCTAssertEqual(custom.name, "my-finetune.Q5_K_M")
        XCTAssertEqual(custom.provider, .llama)
        XCTAssertEqual(custom.sizeBytes, 2048)
        XCTAssertEqual(store.state(for: custom.id), .installed)
        XCTAssertEqual(store.fileURL(for: custom.id)?.lastPathComponent, "my-finetune.Q5_K_M.gguf")
        XCTAssertEqual(store.catalog.last?.id, ModelCatalog.appleIntelligenceID)
    }

    func testRefreshRecognisesRepoPrefixedFileNames() throws {
        try touch("unsloth_gemma-4-E2B-it-GGUF__gemma-4-E2B-it-Q4_K_M.gguf")
        let store = makeStore()
        store.refresh()
        XCTAssertEqual(store.state(for: "gemma-4-e2b"), .installed)
        XCTAssertFalse(store.catalog.contains { $0.vendor == .custom })
        XCTAssertEqual(store.fileURL(for: "gemma-4-e2b")?.lastPathComponent, "unsloth_gemma-4-E2B-it-GGUF__gemma-4-E2B-it-Q4_K_M.gguf")
    }

    func testRefreshDropsCustomEntriesWhoseFileIsGone() throws {
        try touch("other.gguf")
        let store = makeStore()
        store.refresh()
        XCTAssertNotNil(store.entry(for: "custom:other.gguf"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("other.gguf"))
        store.refresh()
        XCTAssertNil(store.entry(for: "custom:other.gguf"))
    }

    func testFileURLIsNilWhenNotDownloaded() {
        let store = makeStore()
        XCTAssertNil(store.fileURL(for: "gemma-4-e2b"))
        XCTAssertNil(store.fileURL(for: ModelCatalog.appleIntelligenceID))
        XCTAssertNil(store.fileURL(for: "no-such-model"))
    }

    // MARK: Selection and deletion

    func testSelectUpdatesPreferencesAndNotifies() {
        let store = makeStore()
        store.select(ModelCatalog.appleIntelligenceID)
        XCTAssertEqual(preferences.selectedModelID, ModelCatalog.appleIntelligenceID)
        XCTAssertEqual(preferences.provider, .apple)
        XCTAssertEqual(selectionChanges, 1)

        store.select("qwen-3-4b")
        XCTAssertEqual(store.selectedID, "qwen-3-4b")
        XCTAssertEqual(preferences.provider, .llama)
        XCTAssertEqual(selectionChanges, 2)

        store.select("unknown")
        XCTAssertEqual(store.selectedID, "qwen-3-4b")
        XCTAssertEqual(selectionChanges, 2)
    }

    func testSelectProviderPicksAnInstalledModel() throws {
        try touch("Qwen3-1.7B-Q4_K_M.gguf")
        let store = makeStore()
        store.refresh()
        store.selectProvider(.apple)
        XCTAssertEqual(preferences.provider, .apple)
        store.selectProvider(.llama)
        XCTAssertEqual(preferences.provider, .llama)
        XCTAssertEqual(store.selectedID, "qwen-3-1.7b")
    }

    func testDeleteRemovesTheFile() throws {
        try touch("gemma-3-4b-it-Q4_K_M.gguf")
        try touch("mine.gguf")
        let store = makeStore()
        store.refresh()

        store.delete("gemma-3-4b")
        XCTAssertEqual(store.state(for: "gemma-3-4b"), .notInstalled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("gemma-3-4b-it-Q4_K_M.gguf").path))

        store.delete("custom:mine.gguf")
        XCTAssertNil(store.entry(for: "custom:mine.gguf"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("mine.gguf").path))
    }

    func testDeletingTheSelectedModelReloads() throws {
        try touch("gemma-4-E2B.i1-Q4_K_M.gguf")
        let store = makeStore()
        store.refresh()
        store.delete(ModelCatalog.defaultModelID)
        XCTAssertEqual(selectionChanges, 1)
    }

    // MARK: Downloads

    func testFinishedDownloadIsMovedIntoPlace() throws {
        let downloaded = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 1, count: 32).write(to: downloaded)
        let destination = folder.appendingPathComponent("sub/model.gguf")
        let request = ModelDownloader.Request(modelID: "x", source: URL(string: "https://example.com/m.gguf")!, destination: destination, expectedBytes: 32)
        let response = HTTPURLResponse(url: request.source, statusCode: 200, httpVersion: nil, headerFields: nil)

        XCTAssertNil(ModelDownloader.validateAndMove(downloaded, response: response, to: request))
        XCTAssertEqual(try Data(contentsOf: destination).count, 32)
        XCTAssertFalse(FileManager.default.fileExists(atPath: downloaded.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        XCTAssertEqual(leftovers, ["model.gguf"])
    }

    func testDownloadWithWrongSizeOrStatusIsRejected() throws {
        let downloaded = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 1, count: 10).write(to: downloaded)
        defer { try? FileManager.default.removeItem(at: downloaded) }
        let destination = folder.appendingPathComponent("model.gguf")
        let request = ModelDownloader.Request(modelID: "x", source: URL(string: "https://example.com/m.gguf")!, destination: destination, expectedBytes: 32)

        XCTAssertNotNil(ModelDownloader.validateAndMove(downloaded, response: nil, to: request))
        let notFound = HTTPURLResponse(url: request.source, statusCode: 404, httpVersion: nil, headerFields: nil)
        XCTAssertEqual(ModelDownloader.validateAndMove(downloaded, response: notFound, to: request), "The download failed (HTTP 404).")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testDiskSpaceCheckKeepsAMargin() {
        XCTAssertTrue(ModelStore.hasRoom(forDownloadOf: 1_000_000_000, available: 3_000_000_000))
        XCTAssertFalse(ModelStore.hasRoom(forDownloadOf: 1_000_000_000, available: 1_500_000_000))
        XCTAssertTrue(ModelStore.hasRoom(forDownloadOf: 1_000_000_000, available: nil), "Unknown free space must not block")
    }

    func testDownloaderDeliversProgressAndMovesTheFile() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gguf")
        try Data(repeating: 7, count: 256 * 1024).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let destination = folder.appendingPathComponent("downloaded.gguf")

        let finished = expectation(description: "finished")
        var events: [ModelDownloader.Event] = []
        let downloader = ModelDownloader { _, event in
            events.append(event)
            if event == .finished { finished.fulfill() }
        }
        _ = downloader.start(
            ModelDownloader.Request(modelID: "local", source: source, destination: destination, expectedBytes: 256 * 1024),
            resumeData: nil
        )
        await fulfillment(of: [finished], timeout: 10)

        XCTAssertEqual(events.last, .finished)
        XCTAssertTrue(events.dropLast().allSatisfy { if case .progress = $0 { return true } else { return false } })
        XCTAssertEqual(try Data(contentsOf: destination).count, 256 * 1024)
    }
}
