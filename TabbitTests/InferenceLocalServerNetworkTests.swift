import XCTest
@testable import Tabbit

/// The real transport against a real HTTP server on 127.0.0.1 (`LoopbackTestServer`). Proves that plain-http
/// requests to this Mac work from the app's own process (App Transport Security does not block them), that
/// redirects are refused, that cancelling closes the connection and that a dead server fails fast.
@MainActor
final class InferenceLocalServerNetworkTests: XCTestCase {
    private var server: LoopbackTestServer!

    override func tearDown() async throws {
        server?.stop()
        server = nil
    }

    private func startServer(_ respond: @escaping @Sendable (LoopbackTestServer.Request) -> LoopbackTestServer.Response) async throws {
        server = try LoopbackTestServer(respond: respond)
        try await server.start()
        XCTAssertNotEqual(server.port, 0)
    }

    func testPlainHTTPToThisMacWorksFromTheApp() async throws {
        try await startServer { request in
            switch request.path {
            case "/api/tags": return .json(#"{"models":[{"name":"llama3.2:3b","size":2019393189,"details":{"parameter_size":"3.2B"}}]}"#)
            case "/v1/models": return .json(#"{"data":[{"id":"qwen2.5-7b-instruct"}]}"#)
            default: return .json(#"{"error":"Unexpected endpoint"}"#, status: 404)
            }
        }
        let transport = URLSessionLocalServerTransport()
        let byIP = try await LocalServerBackend.listModels(provider: .ollama, address: server.baseAddress, transport: transport)
        XCTAssertEqual(byIP, [LocalServerModel(name: "llama3.2:3b", detail: "3.2B · 2.0 GB")])
        let byName = try await LocalServerBackend.listModels(provider: .lmStudio, address: "localhost:\(server.port)", transport: transport)
        XCTAssertEqual(byName.map(\.name), ["qwen2.5-7b-instruct"])
        XCTAssertEqual(server.requests.map(\.path), ["/api/tags", "/v1/models"])
        XCTAssertEqual(server.requests.first?.method, "GET")
        XCTAssertNil(server.requests.first?.headers["cookie"])
    }

    func testCompletionStreamsOverTheWireInPieces() async throws {
        let lines = [#"{"response":"k, th","done":false}"#, #"{"response":"en sh","done":false}"#,
                     #"{"response":"ip. Mehr","done":false}"#, #"{"response":"","done":true,"done_reason":"stop"}"#]
        let body = Array((lines.joined(separator: "\n") + "\n").utf8)
        // Cut every 7 bytes: lines arrive in several pieces, and so do multi-byte characters when there are any.
        let chunks = stride(from: 0, to: body.count, by: 7).map { Data(body[$0..<min($0 + 7, body.count)]) }
        try await startServer { request in
            request.path == "/api/tags"
                ? .json(#"{"models":[{"name":"m"}]}"#)
                : LoopbackTestServer.Response(headers: ["Content-Type": "application/x-ndjson"], chunks: chunks, chunkDelay: 0.005)
        }
        let backend = LocalServerBackend(provider: .ollama, address: server.baseAddress, model: "m",
                                         transport: URLSessionLocalServerTransport())
        try await backend.prepare()
        var text = ""
        for try await piece in backend.complete(InferenceLocalServerTests.request("See you next wee")) { text += piece }
        XCTAssertEqual(text, "k, then ship.")
        let sent = try XCTUnwrap(server.requests.last)
        XCTAssertEqual(sent.path, "/api/generate")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        XCTAssertEqual(json["raw"] as? Bool, true)
        XCTAssertTrue((json["prompt"] as? String)?.hasSuffix("Text:\nSee you next wee") ?? false)
    }

    func testRedirectsAreRefusedAndNeverFollowed() async throws {
        let target = LockedBox("")
        try await startServer { request in
            LoopbackTestServer.Response(status: 302, headers: ["Location": target.value], chunks: [Data("moved".utf8)])
        }
        target.value = "http://127.0.0.1:\(server.port)/elsewhere"
        let transport = URLSessionLocalServerTransport()
        do {
            _ = try await LocalServerBackend.listModels(provider: .ollama, address: server.baseAddress, transport: transport)
            XCTFail("followed a redirect")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .redirectRefused)
        }
        XCTAssertEqual(server.requests.map(\.path), ["/api/tags"], "the redirect target was never asked")

        target.value = "http://example.com/api/tags"
        do {
            _ = try await LocalServerBackend.listModels(provider: .ollama, address: server.baseAddress, transport: transport)
            XCTFail("followed a redirect to another host")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .redirectRefused)
        }
    }

    func testCancellingClosesTheConnection() async throws {
        try await startServer { request in
            request.path == "/api/tags"
                ? .json(#"{"models":[{"name":"m"}]}"#)
                : LoopbackTestServer.Response(headers: ["Content-Type": "application/x-ndjson"],
                                              chunks: [Data((#"{"response":" hello there","done":false}"# + "\n").utf8)], holdOpen: true)
        }
        let backend = LocalServerBackend(provider: .ollama, address: server.baseAddress, model: "m",
                                         transport: URLSessionLocalServerTransport())
        try await backend.prepare()
        // The model check in `prepare()` stops reading after its first token and closes its connection too.
        var deadline = Date().addingTimeInterval(3)
        while server.clientDisconnects == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(server.clientDisconnects, 1, "the model check does not keep the server generating")
        var received: [String] = []
        let consumer = Task {
            do { for try await piece in backend.complete(InferenceLocalServerTests.request("Say it")) { received.append(piece) } } catch {}
        }
        deadline = Date().addingTimeInterval(3)
        while received.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(received, [" hello"], "a word is shown once the next one starts")
        backend.cancelAll()
        await consumer.value
        deadline = Date().addingTimeInterval(3)
        while server.clientDisconnects < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(server.clientDisconnects, 2, "the server sees the request go away and can stop generating")
    }

    func testLMStudioEventsArriveBeforeTheAnswerEnds() async throws {
        try await startServer { request in
            request.path == "/v1/models"
                ? .json(#"{"data":[{"id":"qwen"}]}"#)
                : LoopbackTestServer.Response(headers: ["Content-Type": "text/event-stream"],
                                              chunks: [Data(("data: " + #"{"choices":[{"text":" there all","finish_reason":null}]}"# + "\n\n").utf8)],
                                              holdOpen: true)
        }
        let backend = LocalServerBackend(provider: .lmStudio, address: server.baseAddress, model: "qwen",
                                         transport: URLSessionLocalServerTransport())
        try await backend.prepare()
        var received: [String] = []
        let consumer = Task {
            do { for try await piece in backend.complete(InferenceLocalServerTests.request("Hi you")) { received.append(piece) } } catch {}
        }
        let deadline = Date().addingTimeInterval(3)
        while received.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(received, [" there"], "streamed while the server is still sending")
        consumer.cancel()
        await consumer.value
    }

    func testADeadServerFailsFastWithAPlainMessage() async throws {
        try await startServer { _ in .json("{}") }
        let port = server.port
        server.stop()
        server = nil
        try await Task.sleep(for: .milliseconds(50))

        let started = Date()
        do {
            _ = try await LocalServerBackend.listModels(provider: .ollama, address: "http://127.0.0.1:\(port)",
                                                        transport: URLSessionLocalServerTransport())
            XCTFail("listed models of a dead server")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Ollama isn't running. Open Ollama and try again.")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)

        let backend = LocalServerBackend(provider: .lmStudio, address: "127.0.0.1:\(port)", model: "m",
                                         transport: URLSessionLocalServerTransport())
        do {
            for try await _ in backend.complete(InferenceLocalServerTests.request("Hi")) {}
            XCTFail("completed against a dead server")
        } catch {
            XCTAssertEqual(error.localizedDescription, "LM Studio's server is off. Turn it on in LM Studio's Developer tab.")
        }
    }

    func testAServerThatNeverAnswersTimesOut() async throws {
        try await startServer { _ in LoopbackTestServer.Response(chunks: [], holdOpen: true) }
        let started = Date()
        do {
            _ = try await LocalServerBackend.listModels(provider: .ollama, address: server.baseAddress,
                                                        transport: URLSessionLocalServerTransport(), timeout: 0.5)
            XCTFail("a silent server answered")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .timedOut(.ollama))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }
}

/// A value shared with the server's responder.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
