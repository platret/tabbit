import os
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

    private func makeStore(configuration: URLSessionConfiguration = .default) -> ModelStore {
        ModelStore(preferences: preferences, modelsFolder: folder, downloadConfiguration: configuration) { [weak self] in self?.selectionChanges += 1 }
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

    func testDiskSpaceCheckKeepsAMargin() {
        XCTAssertTrue(ModelStore.hasRoom(forDownloadOf: 1_000_000_000, available: 3_000_000_000))
        XCTAssertFalse(ModelStore.hasRoom(forDownloadOf: 1_000_000_000, available: 1_500_000_000))
        XCTAssertTrue(ModelStore.hasRoom(forDownloadOf: 1_000_000_000, available: nil), "Unknown free space must not block")
    }

    private let model = Data((0..<256 * 1024).map { UInt8(truncatingIfNeeded: $0 / 7) })

    private func request(_ source: URL = URL(string: "https://models.test/v1/m.gguf")!) -> ModelDownloader.Request {
        .init(modelID: "x", source: source, destination: folder.appendingPathComponent("m.gguf"), expectedBytes: Int64(model.count))
    }

    /// Runs one download to its end against `ModelServer`.
    private func run(_ request: ModelDownloader.Request) async -> [ModelDownloader.Event] {
        let ended = expectation(description: "ended")
        var events: [ModelDownloader.Event] = []
        let downloader = ModelDownloader(configuration: ModelServer.configuration) { _, event in
            events.append(event)
            if case .progress = event { return }
            ended.fulfill()
        }
        _ = downloader.start(request)
        await fulfillment(of: [ended], timeout: 10)
        return events
    }

    private var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    func testADownloadReportsProgressAndEndsUpInPlace() async throws {
        ModelServer.start(with: model)
        try touch("m.gguf")
        let events = await run(request())
        XCTAssertEqual(events.last, .finished)
        XCTAssertTrue(events.dropLast().allSatisfy { if case .progress = $0 { return true } else { return false } })
        XCTAssertEqual(try Data(contentsOf: request().destination), model)
        XCTAssertEqual(files, ["m.gguf"])
        XCTAssertEqual(ModelServer.ranges, [nil])
    }

    func testAFileOnDiskDownloadsToo() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gguf")
        try model.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let events = await run(request(source))
        XCTAssertEqual(events.last, .finished)
        XCTAssertEqual(try Data(contentsOf: request().destination), model)
    }

    func testALostConnectionGoesOnWhereItStopped() async throws {
        ModelServer.start(with: model, stopsAfter: 100_000)
        let first = await run(request())
        guard case .failed = first.last else { return XCTFail("\(first)") }
        XCTAssertEqual(request().partialBytes, 100_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: request().destination.path))

        // A new downloader, as after a restart.
        ModelServer.start(with: model)
        let second = await run(request())
        XCTAssertEqual(second.last, .finished)
        XCTAssertEqual(ModelServer.ranges, ["bytes=100000-"])
        XCTAssertEqual(try Data(contentsOf: request().destination), model)
        XCTAssertEqual(files, ["m.gguf"])
        if case .progress(let progress) = second[0] { XCTAssertGreaterThan(progress, 0.38) }
    }

    func testAServerThatStartsOverIsFollowed() async throws {
        try model.prefix(5000).write(to: request().partialFile)
        ModelServer.start(with: model, ignoresRanges: true)
        let events = await run(request())
        XCTAssertEqual(events.last, .finished)
        XCTAssertEqual(try Data(contentsOf: request().destination), model)
    }

    func testAPartOfAnotherVersionIsNotUsed() async throws {
        let other = request(URL(string: "https://models.test/v0/m.gguf")!)
        XCTAssertNotEqual(other.partialFile, request().partialFile)
        try model.prefix(5000).write(to: other.partialFile)
        ModelServer.start(with: model)
        _ = await run(request())
        XCTAssertEqual(ModelServer.ranges, [nil])
        XCTAssertEqual(files, ["m.gguf"])
    }

    func testACompletePartNeedsNoDownload() async throws {
        ModelServer.start(with: model)
        try model.write(to: request().partialFile)
        let events = await run(request())
        XCTAssertEqual(events, [.finished])
        XCTAssertEqual(ModelServer.ranges, [])
    }

    func testWrongAnswersAreRejected() async throws {
        ModelServer.start(with: model, status: 404)
        let notFound = await run(request())
        XCTAssertEqual(notFound.last, .failed("The download failed (HTTP 404)."))
        ModelServer.start(with: model.prefix(1000))
        let tooShort = await run(request())
        XCTAssertEqual(tooShort.last, .failed(ModelDownloader.incompleteMessage))
        ModelServer.start(with: model + model)
        let tooLong = await run(request())
        XCTAssertEqual(tooLong.last, .failed(ModelDownloader.incompleteMessage))
        XCTAssertEqual(files, [])
    }

    func testDownloadsGoOnAfterARestart() async throws {
        let id = ModelCatalog.defaultModelID
        ModelServer.start(with: model, hangs: true)
        let store = makeStore(configuration: ModelServer.configuration)
        store.upgrade(to: id)
        XCTAssertEqual(preferences.runningModelDownloads, [id])

        let restarted = makeStore(configuration: ModelServer.configuration)
        restarted.refresh()
        restarted.continueDownloads()
        XCTAssertEqual(restarted.state(for: id), .downloading(progress: 0))
        XCTAssertEqual(restarted.selectsWhenDownloaded, id)

        restarted.cancelDownload(id)
        XCTAssertEqual(preferences.runningModelDownloads, [])
        XCTAssertNil(preferences.modelSelectedWhenDownloaded)
        let again = makeStore(configuration: ModelServer.configuration)
        again.continueDownloads()
        XCTAssertEqual(again.state(for: id), .notInstalled, "the user stopped it")
        store.cancelDownload(id)
    }

    func testAPickInTheTourKeepsTheWorkingModelUntilItsDownloadIsDone() throws {
        let working = try XCTUnwrap(ModelCatalog.entry(for: "gemma-3-1b"))
        try touch(working.fileName)
        ModelServer.start(with: model, hangs: true)
        let store = makeStore(configuration: ModelServer.configuration)
        store.refresh()
        store.select(working.id)

        store.downloadPick("gemma-4-e4b", keepingCurrent: true)
        XCTAssertEqual(store.selectedID, working.id)
        XCTAssertEqual(store.selectsWhenDownloaded, "gemma-4-e4b")
        store.cancelDownload("gemma-4-e4b")
        XCTAssertEqual(store.selectedID, working.id, "still the one that works")
        XCTAssertNil(store.selectsWhenDownloaded)
    }

    func testAPickInTheTourIsSelectedAtOnceWhenNothingWorksYet() {
        ModelServer.start(with: model, hangs: true)
        let store = makeStore(configuration: ModelServer.configuration)
        store.downloadPick("gemma-4-e4b", keepingCurrent: false)
        XCTAssertEqual(store.selectedID, "gemma-4-e4b")
        store.cancelDownload("gemma-4-e4b")
    }
}

/// Stands in for Hugging Face.
private final class ModelServer: URLProtocol, @unchecked Sendable {
    private struct Script {
        var file = Data()
        var stopsAfter: Int?
        var ignoresRanges = false
        var status: Int?
        var hangs = false
        var ranges: [String?] = []
    }
    private static let script = OSAllocatedUnfairLock(initialState: Script())

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelServer.self]
        return configuration
    }

    static func start(with file: Data, stopsAfter: Int? = nil, ignoresRanges: Bool = false, status: Int? = nil, hangs: Bool = false) {
        script.withLock { $0 = Script(file: Data(file), stopsAfter: stopsAfter, ignoresRanges: ignoresRanges, status: status, hangs: hangs) }
    }

    /// The `Range` header of every request since `start`.
    static var ranges: [String?] { script.withLock { $0.ranges } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme == "https" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range")
        let script = Self.script.withLock { script in
            script.ranges.append(range)
            return script
        }
        guard !script.hangs, let url = request.url else { return }
        var offset = 0
        if !script.ignoresRanges, let range { offset = Int(range.dropFirst("bytes=".count).dropLast()) ?? 0 }
        let headers = offset > 0 ? ["Content-Range": "bytes \(offset)-\(script.file.count - 1)/\(script.file.count)"] : [:]
        let response = HTTPURLResponse(
            url: url, statusCode: script.status ?? (offset > 0 ? 206 : 200), httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: script.file[offset..<min(script.file.count, script.stopsAfter ?? .max)])
        if script.stopsAfter == nil {
            client?.urlProtocolDidFinishLoading(self)
        } else {
            // Not at once: URLSession throws away data it has not handed over yet when the error is there already.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [self] in
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            }
        }
    }
}
