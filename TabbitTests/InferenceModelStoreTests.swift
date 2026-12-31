import Network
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

    // MARK: Downloads and quitting

    func testPendingDownloadsSurviveARelaunch() {
        let pending = PendingDownloads(modelsFolder: folder)
        let entry = PendingDownloads.Entry(modelID: "gemma-3-1b", selectsWhenDownloaded: true, resumeData: Data([1, 2]))
        pending.save(entry)
        XCTAssertEqual(PendingDownloads(modelsFolder: folder).all(), [entry])
        pending.remove("gemma-3-1b")
        XCTAssertEqual(pending.all(), [])
    }

    func testAPendingDownloadThatIsAlreadyThereIsForgotten() throws {
        let pending = PendingDownloads(modelsFolder: folder)
        pending.save(.init(modelID: "gemma-3-1b", selectsWhenDownloaded: false, resumeData: nil))
        pending.save(.init(modelID: "no-longer-in-the-catalog", selectsWhenDownloaded: false, resumeData: nil))
        try touch("gemma-3-1b-it-Q4_K_M.gguf")
        let store = makeStore()
        store.refresh()
        store.continueInterruptedDownloads()
        XCTAssertEqual(store.state(for: "gemma-3-1b"), .installed)
        XCTAssertEqual(pending.all(), [], "nothing left to download")
    }

    func testThePendingFolderIsNotAModel() {
        PendingDownloads(modelsFolder: folder).save(.init(modelID: "gemma-3-1b", selectsWhenDownloaded: false, resumeData: nil))
        let store = makeStore()
        store.refresh()
        XCTAssertFalse(store.catalog.contains { $0.vendor == .custom })
    }

    /// The part a quit relies on: stopped in one downloader, finished by another one from what the first handed over.
    func testAStoppedDownloadGoesOnInAnotherDownloader() async throws {
        let server = try SlowFileServer(size: 6_000_000)
        defer { server.stop() }
        let request = ModelDownloader.Request(modelID: "m", source: server.url,
                                              destination: folder.appendingPathComponent("m.gguf"), expectedBytes: 6_000_000)
        let started = expectation(description: "part of it arrived")
        started.assertForOverFulfill = false
        let first = ModelDownloader { _, event in
            if case .progress(let progress) = event, progress > 0.2 { started.fulfill() }
        }
        let task = first.start(request, resumeData: nil)
        await fulfillment(of: [started], timeout: 10)
        let data = try XCTUnwrap(first.cancelAndWait(task))

        let finished = expectation(description: "finished")
        let second = ModelDownloader { _, event in if event == .finished { finished.fulfill() } }
        _ = second.start(request, resumeData: data)
        await fulfillment(of: [finished], timeout: 10)
        XCTAssertEqual(try Data(contentsOf: request.destination), server.content)
        XCTAssertTrue(server.rangeRequests.contains { $0 > 1_000_000 }, "went on, did not start over")
    }

    func testResumeDataOfAnUnknownShapeIsLeftAlone() {
        let data = Data("not URLSession's".utf8)
        XCTAssertEqual(ModelDownloader.fromPermanentAddress(data), data)
    }
}

/// Serves one file over HTTP on this Mac, a piece at a time and with ranges, as Hugging Face does: its address leads to
/// a signed one that stops working (here after one use).
private final class SlowFileServer: @unchecked Sendable {
    let content: Data
    private(set) var url: URL
    private let listener: NWListener
    private let queue = DispatchQueue(label: "SlowFileServer")
    private let ranges = OSAllocatedUnfairLock<[Int]>(initialState: [])
    /// Signed addresses handed out and not used yet. Only touched on `queue`.
    private var signed: Set<String> = []
    var rangeRequests: [Int] { ranges.withLock { $0 } }

    init(size: Int) throws {
        content = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 / 251) })
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        url = URL(fileURLWithPath: "/")
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] in self?.answer($0) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port else { throw URLError(.cannotConnectToHost) }
        url = URL(string: "http://127.0.0.1:\(port.rawValue)/m.gguf")!
    }

    func stop() { listener.cancel() }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, _ in
            let head = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            guard signed.remove(path) != nil else {
                var refusal = "HTTP/1.1 403 Forbidden\r\n"
                if path == "/m.gguf" {
                    let address = "/signed-\(UUID().uuidString)"
                    signed.insert(address)
                    refusal = "HTTP/1.1 302 Found\r\nLocation: \(address)\r\n"
                }
                connection.send(content: Data((refusal + "Content-Length: 0\r\nConnection: close\r\n\r\n").utf8),
                                isComplete: true, completion: .idempotent)
                return
            }
            let start = head.range(of: "bytes=[0-9]+", options: .regularExpression).flatMap { Int(head[$0].dropFirst(6)) }
            if let start { ranges.withLock { $0.append(start) } }
            var reply = start == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\n"
            if let start { reply += "Content-Range: bytes \(start)-\(content.count - 1)/\(content.count)\r\n" }
            reply += "Content-Length: \(content.count - (start ?? 0))\r\nAccept-Ranges: bytes\r\nETag: \"m\"\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { [self] _ in
                send(from: start ?? 0, on: connection)
            })
        }
    }

    private func send(from offset: Int, on connection: NWConnection) {
        guard offset < content.count else { return connection.send(content: nil, isComplete: true, completion: .idempotent) }
        let end = min(offset + 200_000, content.count)
        connection.send(content: content[offset..<end], completion: .contentProcessed { [self] error in
            guard error == nil else { return }
            queue.asyncAfter(deadline: .now() + 0.02) { [self] in send(from: end, on: connection) }
        })
    }
}
