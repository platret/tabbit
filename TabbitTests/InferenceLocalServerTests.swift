import AppKit
import XCTest
@testable import Tabbit

/// Ollama and LM Studio as providers: addresses (loopback only), parsing their streams and lists, the backend's
/// prompt, cancelling, error messages, settings and the check-up. No network: see `InferenceLocalServerNetworkTests`.
@MainActor
final class InferenceLocalServerTests: XCTestCase {
    // MARK: - Loopback only

    func testDefaultAddressesAndAcceptedLoopbackForms() throws {
        XCTAssertEqual(LocalServerAddress.defaultAddress(for: .ollama), "http://localhost:11434")
        XCTAssertEqual(LocalServerAddress.defaultAddress(for: .lmStudio), "http://localhost:1234")
        XCTAssertEqual(try LocalServerAddress.baseURL(from: "", provider: .ollama).absoluteString, "http://localhost:11434")
        XCTAssertEqual(try LocalServerAddress.baseURL(from: "  ", provider: .lmStudio).absoluteString, "http://localhost:1234")

        let accepted: [(String, String)] = [
            ("http://localhost:11434", "http://localhost:11434"),
            ("localhost:8080", "http://localhost:8080"),
            ("http://127.0.0.1:1234/", "http://127.0.0.1:1234"),
            ("http://[::1]:11434", "http://[::1]:11434"),
            ("HTTP://LOCALHOST:11434", "http://localhost:11434"),
            ("https://127.0.0.1:8443", "https://127.0.0.1:8443"),
            ("http://localhost", "http://localhost"),
        ]
        for (typed, expected) in accepted {
            XCTAssertEqual(try LocalServerAddress.baseURL(from: typed, provider: .ollama).absoluteString, expected, typed)
        }
    }

    func testRefusesEveryHostThatIsNotThisMac() {
        let refused = [
            "http://example.com:11434",
            "http://192.168.1.20:11434",
            "http://10.0.0.1",
            "http://localhost.evil.com:11434",
            "http://127.0.0.1.nip.io:11434",
            "http://user@evil.com",
            "http://localhost:11434@evil.com",
            "http://localhost@evil.com:11434",
            "http://evil.com#@localhost",
            "http://localhost%2eevil.com",
            "http://evil.com\\@localhost:11434",
            "http://user:secret@localhost:11434",
            "http://0x7f.0.0.1",
            "http://127.0.0.2:11434",
            "http://localhost.:11434",
            "http://[::2]:11434",
            "http://[::ffff:8.8.8.8]",
        ]
        for typed in refused {
            XCTAssertThrowsError(try LocalServerAddress.baseURL(from: typed, provider: .ollama), typed) { error in
                XCTAssertTrue([LocalServerError.notLoopback, .invalidAddress(.ollama)].contains(error as? LocalServerError), typed)
            }
            if let url = URL(string: typed) { XCTAssertFalse(LocalServerAddress.isAllowed(url), typed) }
        }
        XCTAssertThrowsError(try LocalServerAddress.baseURL(from: "http://localhost.evil.com", provider: .ollama)) {
            XCTAssertEqual($0 as? LocalServerError, .notLoopback)
            XCTAssertEqual($0.localizedDescription,
                           "Tabbit only talks to servers on this Mac. Use localhost, 127.0.0.1 or [::1].")
        }
    }

    func testRefusesAddressesThatAreNotPlainServerAddresses() {
        for typed in ["ftp://localhost:21", "file:///etc/passwd", "http://localhost:99999", "http://localhost:11434/api/tags",
                      "http://localhost:11434/v2", "http://localhost:11434?x=1", "http://", "http://:11434"] {
            XCTAssertThrowsError(try LocalServerAddress.baseURL(from: typed, provider: .ollama), typed)
        }
    }

    /// People paste the OpenAI style base URL (`…/v1`) from LM Studio's docs; the bad-address hint names the
    /// selected app's own port.
    func testAcceptsTheAPIBaseURLAndHintsThePortOfTheSelectedApp() throws {
        for (typed, expected) in [("http://localhost:1234/v1", "http://localhost:1234"), ("localhost:1234/v1/", "http://localhost:1234"),
                                  ("http://127.0.0.1:11434/api", "http://127.0.0.1:11434"), ("http://[::1]:1234/V1", "http://[::1]:1234")] {
            XCTAssertEqual(try LocalServerAddress.baseURL(from: typed, provider: .lmStudio).absoluteString, expected, typed)
        }
        XCTAssertThrowsError(try LocalServerAddress.baseURL(from: "http://localhost:1234/v1/models", provider: .lmStudio)) {
            XCTAssertEqual($0.localizedDescription, "That address doesn't look right. Use something like http://localhost:1234.")
        }
        XCTAssertThrowsError(try LocalServerAddress.baseURL(from: "http://localhost:99999", provider: .ollama)) {
            XCTAssertEqual($0.localizedDescription, "That address doesn't look right. Use something like http://localhost:11434.")
        }
        XCTAssertThrowsError(try LocalServerAddress.baseURL(from: "http://localhost.evil.com/v1", provider: .lmStudio)) {
            XCTAssertEqual($0 as? LocalServerError, .notLoopback, "a path never lets another host through")
        }
    }

    func testTheTransportRefusesOtherHostsBeforeSendingAnything() async {
        let transport = URLSessionLocalServerTransport()
        for address in ["http://example.com/api/tags", "http://localhost.evil.com/api/tags", "http://user@localhost.evil.com/",
                        "http://evil.com\\@localhost/api/tags"] {
            guard let url = URL(string: address) else { continue }
            do {
                for try await _ in transport.stream(URLRequest(url: url), timeout: 1) {}
                XCTFail("sent a request to \(address)")
            } catch {
                XCTAssertEqual(error as? LocalServerError, .notLoopback, address)
            }
        }
    }

    func testABackendForAnotherHostNeverReachesTheTransport() async {
        let transport = StubLocalServerTransport()
        let backend = LocalServerBackend(provider: .ollama, address: "http://ollama.example.com:11434", model: "llama3.2",
                                         transport: transport)
        do {
            try await backend.prepare()
            XCTFail("prepared against another host")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .notLoopback)
        }
        do {
            for try await _ in backend.complete(Self.request("Hello")) {}
            XCTFail("completed against another host")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .notLoopback)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Model lists

    func testParsesOllamaModelList() throws {
        let json = """
        {"models":[
          {"name":"llama3.2:3b","model":"llama3.2:3b","size":2019393189,
           "details":{"family":"llama","parameter_size":"3.2B","quantization_level":"Q4_K_M"}},
          {"name":"gemma3:1b","model":"gemma3:1b","size":815319791,"details":{}},
          {"model":"qwen3:4b"}
        ]}
        """
        let models = try LocalServerAPI.parseModels(Data(json.utf8), provider: .ollama)
        XCTAssertEqual(models, [
            LocalServerModel(name: "llama3.2:3b", detail: "3.2B · Q4_K_M · 2.0 GB"),
            LocalServerModel(name: "gemma3:1b", detail: "0.8 GB"),
            LocalServerModel(name: "qwen3:4b", detail: ""),
        ])
        XCTAssertEqual(try LocalServerAPI.parseModels(Data(#"{"models":[]}"#.utf8), provider: .ollama), [])
        XCTAssertThrowsError(try LocalServerAPI.parseModels(Data("<html>".utf8), provider: .ollama)) {
            XCTAssertEqual($0 as? LocalServerError, .badResponse(.ollama))
        }
    }

    func testParsesLMStudioModelListWithoutEmbeddingModels() throws {
        let json = """
        {"object":"list","data":[
          {"id":"qwen2.5-7b-instruct","object":"model","owned_by":"organization_owner"},
          {"id":"text-embedding-nomic-embed-text-v1.5","object":"model"},
          {"id":"google/gemma-3-4b","object":"model"}
        ]}
        """
        let models = try LocalServerAPI.parseModels(Data(json.utf8), provider: .lmStudio)
        XCTAssertEqual(models.map(\.name), ["qwen2.5-7b-instruct", "google/gemma-3-4b"])
        XCTAssertThrowsError(try LocalServerAPI.parseModels(Data(#"{"models":[]}"#.utf8), provider: .lmStudio))
    }

    // MARK: - Streams

    func testLineSplitterKeepsLinesAndCharactersWholeAcrossChunks() {
        let text = "{\"response\":\"Grüße 👋🏽 \"}\n{\"response\":\"日本\"}\r\n{\"done\":true}"
        let bytes = Array(text.utf8)
        for size in [1, 2, 3, 5, 7, bytes.count] {
            var splitter = LineSplitter()
            var lines: [String] = []
            for start in stride(from: 0, to: bytes.count, by: size) {
                lines += splitter.feed(Data(bytes[start..<min(start + size, bytes.count)]))
            }
            lines += splitter.finish()
            XCTAssertEqual(lines, ["{\"response\":\"Grüße 👋🏽 \"}", "{\"response\":\"日本\"}", "{\"done\":true}"], "chunk \(size)")
        }
    }

    func testParsesOllamaNDJSONLines() {
        func parse(_ line: String, chat: Bool = false) -> [LocalServerEvent]? {
            LocalServerAPI.parseStreamLine(line, provider: .ollama, chat: chat)
        }
        XCTAssertEqual(parse(#"{"model":"m","response":" the","done":false}"#), [.text(" the")])
        XCTAssertEqual(parse(#"{"model":"m","response":"!","done":true,"done_reason":"stop"}"#), [.text("!"), .done])
        XCTAssertEqual(parse(#"{"response":"","done":true}"#), [.done])
        XCTAssertEqual(parse(#"{"error":"model 'x' not found"}"#), [.error("model 'x' not found")])
        XCTAssertEqual(parse(#"{"message":{"role":"assistant","content":"Hi"},"done":false}"#, chat: true), [.text("Hi")])
        XCTAssertEqual(parse(#"{"message":{"role":"assistant","content":""},"done":true}"#, chat: true), [.done])
        XCTAssertNil(parse(""))
        XCTAssertEqual(parse("not json"), [.error("")])
    }

    func testParsesLMStudioServerSentEvents() {
        func parse(_ line: String, chat: Bool = false) -> [LocalServerEvent]? {
            LocalServerAPI.parseStreamLine(line, provider: .lmStudio, chat: chat)
        }
        XCTAssertEqual(parse(#"data: {"choices":[{"index":0,"text":" next","finish_reason":null}]}"#), [.text(" next")])
        XCTAssertEqual(parse(#"data:{"choices":[{"index":0,"text":".","finish_reason":"stop"}]}"#), [.text("."), .done])
        XCTAssertEqual(parse("data: [DONE]"), [.done])
        XCTAssertEqual(parse(#"data: {"choices":[{"delta":{"content":"Hey"},"finish_reason":null}]}"#, chat: true), [.text("Hey")])
        XCTAssertEqual(parse(#"data: {"choices":[{"delta":{"role":"assistant"},"finish_reason":null}]}"#, chat: true), [])
        XCTAssertEqual(parse(#"data: {"error":{"message":"No models loaded","type":"invalid_request"}}"#), [.error("No models loaded")])
        XCTAssertEqual(parse(#"{"error":"Unexpected endpoint"}"#), [.error("Unexpected endpoint")])
        XCTAssertNil(parse(": keep-alive"))
        XCTAssertNil(parse("event: message"))
        XCTAssertNil(parse(""))
    }

    // MARK: - Errors in plain words

    func testErrorMessagesArePlain() {
        XCTAssertEqual(LocalServerError.notRunning(.ollama).localizedDescription, "Ollama isn't running. Open Ollama and try again.")
        XCTAssertEqual(LocalServerError.notRunning(.lmStudio).localizedDescription,
                       "LM Studio's server is off. Turn it on in LM Studio's Developer tab.")
        XCTAssertEqual(LocalServerError.noModels(.ollama).localizedDescription, "No models yet. Download one in Ollama first.")
        XCTAssertEqual(LocalServerError.noModels(.lmStudio).localizedDescription,
                       "No models loaded. Load or download one in LM Studio first.")
        XCTAssertEqual(LocalServerError.noModelSelected(.ollama).localizedDescription, "Choose your Ollama model on the Models page.")
        XCTAssertEqual(LocalServerError.modelNotLoaded(.lmStudio).localizedDescription, "Load a model in LM Studio and try again.")
        XCTAssertEqual(LocalServerError.modelMissing(.lmStudio, "qwen").localizedDescription,
                       "LM Studio doesn't offer \u{201C}qwen\u{201D} right now. Load it in LM Studio or pick another model.")
        XCTAssertEqual(LocalServerError.cloudModel(.ollama, "gpt-oss:120b-cloud").localizedDescription,
                       "This is a cloud model. Tabbit only uses models on this Mac. Pick another one.")
        XCTAssertEqual(LocalServerError.notInstalled(.ollama).localizedDescription,
                       "Ollama isn't on this Mac yet. Get it, add a model, then check again.")
        for error in [LocalServerError.invalidAddress(.lmStudio), .notLoopback, .notInstalled(.lmStudio), .modelNotLoaded(.lmStudio),
                      .cloudModel(.ollama, "x"), .modelFailed(.ollama, "x", message: nil), .thinkingOnly(.ollama), .notRunning(.ollama), .timedOut(.lmStudio), .redirectRefused,
                      .noModels(.ollama), .noModelSelected(.lmStudio), .modelMissing(.ollama, "x"), .server(.ollama, status: 500, message: nil),
                      .badResponse(.lmStudio)] {
            XCTAssertFalse(error.localizedDescription.contains("—"), "no em dashes in UI copy")
        }
    }

    func testMapsHTTPAndConnectionErrors() {
        let refused = LocalServerBackend.mapError(URLError(.cannotConnectToHost), provider: .ollama, model: "m", keepServerText: false)
        XCTAssertEqual(refused as? LocalServerError, .notRunning(.ollama))
        let lost = LocalServerBackend.mapError(URLError(.networkConnectionLost), provider: .lmStudio, model: "m", keepServerText: false)
        XCTAssertEqual(lost.localizedDescription, "LM Studio's server is off. Turn it on in LM Studio's Developer tab.")
        XCTAssertEqual(LocalServerBackend.mapError(URLError(.timedOut), provider: .ollama, model: nil, keepServerText: true) as? LocalServerError,
                       .timedOut(.ollama))
        XCTAssertTrue(LocalServerBackend.mapError(URLError(.cancelled), provider: .ollama, model: nil, keepServerText: true) is CancellationError)

        let missing = LocalServerHTTPStatus(status: 404, body: Data(#"{"error":"model \"llama9\" not found, try pulling it first"}"#.utf8))
        XCTAssertEqual(LocalServerBackend.mapError(missing, provider: .ollama, model: "llama9", keepServerText: false) as? LocalServerError,
                       .modelMissing(.ollama, "llama9"))

        // A server error after a prompt was sent: its text could repeat the prompt, so it is left out.
        let echo = LocalServerHTTPStatus(status: 500, body: Data(#"{"error":"failed on: my secret draft"}"#.utf8))
        let mapped = LocalServerBackend.mapError(echo, provider: .ollama, model: "m", keepServerText: false)
        XCTAssertEqual(mapped as? LocalServerError, .server(.ollama, status: 500, message: nil))
        XCTAssertFalse(mapped.localizedDescription.contains("secret"))
        // Listing models sends nothing typed, so the server's own words may be shown.
        let listed = LocalServerBackend.mapError(LocalServerHTTPStatus(status: 500, body: Data(#"{"error":{"message":"disk full"}}"#.utf8)),
                                                 provider: .lmStudio, model: nil, keepServerText: true)
        XCTAssertEqual(listed.localizedDescription, "LM Studio said: disk full")
    }

    func testPrepareExplainsAnEmptyOrChangedServer() async throws {
        let empty = StubLocalServerTransport(fallback: .init(chunks: [Data(#"{"models":[]}"#.utf8)]))
        do {
            try await LocalServerBackend(provider: .ollama, address: "", model: "llama3.2", transport: empty).prepare()
            XCTFail("prepared without models")
        } catch {
            XCTAssertEqual(error.localizedDescription, "No models yet. Download one in Ollama first.")
        }

        let other = StubLocalServerTransport(fallback: .init(chunks: [Data(#"{"data":[{"id":"qwen"}]}"#.utf8)]))
        do {
            try await LocalServerBackend(provider: .lmStudio, address: "", model: "gone", transport: other).prepare()
            XCTFail("prepared with a missing model")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .modelMissing(.lmStudio, "gone"))
        }

        let listed = StubLocalServerTransport(fallback: .init(chunks: [Data(#"{"models":[{"name":"llama3.2:3b"}]}"#.utf8)]))
        do {
            try await LocalServerBackend(provider: .ollama, address: "", model: "", transport: listed).prepare()
            XCTFail("prepared without a model")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .noModelSelected(.ollama))
        }

        let down = StubLocalServerTransport(fallback: .init(error: URLError(.cannotConnectToHost)))
        do {
            try await LocalServerBackend(provider: .ollama, address: "", model: "m", transport: down).prepare()
            XCTFail("prepared against a dead server")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Ollama isn't running. Open Ollama and try again.")
        }

        let ok = StubLocalServerTransport(fallback: .init(chunks: [Data(#"{"models":[{"name":"llama3.2:3b"}]}"#.utf8)]))
        let backend = LocalServerBackend(provider: .ollama, address: "127.0.0.1:11500", model: "llama3.2:3b", transport: ok)
        XCTAssertFalse(backend.isReady)
        try await backend.prepare()
        XCTAssertTrue(backend.isReady)
        XCTAssertEqual(ok.requests.first?.url?.absoluteString, "http://127.0.0.1:11500/api/tags")
        XCTAssertEqual(ok.requests.first?.httpMethod, "GET")
        // Then a one-token run with a fixed prompt: loads the model in the server and shows whether it can run.
        XCTAssertEqual(ok.requests.count, 2)
        XCTAssertEqual(ok.requests[1].url?.absoluteString, "http://127.0.0.1:11500/api/generate")
        XCTAssertEqual(ok.requestBody(1)["prompt"] as? String, LocalServerBackend.modelCheckPrompt)
        XCTAssertEqual((ok.requestBody(1)["options"] as? [String: Any])?["num_predict"] as? Int, 1)
        backend.unload()
        XCTAssertFalse(backend.isReady)
    }

    // MARK: - Completion through the shared pipeline

    func testOllamaCompletionUsesTheRawPromptAndTheContinuationFilter() async throws {
        let ndjson = #"{"response":"k","done":false}"# + "\n" + #"{"response":", then","done":false}"# + "\n"
            + #"{"response":" ship. And","done":false}"# + "\n" + #"{"response":" more","done":true}"# + "\n"
        let transport = StubLocalServerTransport(fallback: .split(ndjson, every: 3))
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "llama3.2:3b", transport: transport)

        let request = Self.request("See you next wee", maxWords: 6)
        let output = try await Self.collect(backend.complete(request))
        XCTAssertEqual(output, "k, then ship.", "cut after the sentence, exactly like the built-in model")

        let sent = transport.requests[0]
        XCTAssertEqual(sent.url?.absoluteString, "http://localhost:11434/api/generate")
        XCTAssertEqual(sent.httpMethod, "POST")
        let body = transport.requestBody(0)
        let prompt = PromptBuilder().completionPrompt(for: request)
        XCTAssertEqual(body["prompt"] as? String, prompt.header + prompt.typedText, "the partial word stays for the model to finish")
        XCTAssertEqual(body["raw"] as? Bool, true)
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["model"] as? String, "llama3.2:3b")
        XCTAssertEqual(body["keep_alive"] as? String, "30m")
        let options = try XCTUnwrap(body["options"] as? [String: Any])
        // Without token scores a suggestion has at most three words, and the budget follows.
        XCTAssertEqual(options["num_predict"] as? Int, 3 * 3 + 4 + prompt.healing.utf8.count, "the llama backend's budget")
        XCTAssertEqual(options["stop"] as? [String], ["\n"])
        XCTAssertEqual(options["temperature"] as? Int, 0)
    }

    func testLMStudioCompletionUsesLegacyCompletionsAndSSE() async throws {
        let sse = "data: " + #"{"choices":[{"text":" the","finish_reason":null}]}"# + "\n\n"
            + ": ping\n\n"
            + "data: " + #"{"choices":[{"text":" café","finish_reason":null}]}"# + "\r\n\r\n"
            + "data: " + #"{"choices":[{"text":"","finish_reason":"length"}]}"# + "\n\n"
            + "data: [DONE]\n\n"
        let transport = StubLocalServerTransport(fallback: .split(sse, every: 5))
        let backend = LocalServerBackend(provider: .lmStudio, address: "http://[::1]:1234", model: "qwen", transport: transport)
        let output = try await Self.collect(backend.complete(Self.request("Meet me at", maxWords: 4)))
        XCTAssertEqual(output, " the café")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "http://[::1]:1234/v1/completions")
        let body = transport.requestBody(0)
        XCTAssertEqual(body["max_tokens"] as? Int, 3 * 3 + 4 + " at".utf8.count, "the llama budget (three words without scores), healing included")
        XCTAssertEqual(body["stop"] as? [String], ["\n"])
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertNil(body["messages"], "plain completion: no chat template")
    }

    func testATrailingSpaceIsLeftOutOfThePromptAndNotDoubled() async throws {
        let transport = StubLocalServerTransport(scripts: [.ollama([" ", " be", " there"]), .ollama([",", " ok"])])
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "m", transport: transport)
        let request = Self.request("I will ", maxWords: 3)
        let output = try await Self.collect(backend.complete(request))
        XCTAssertEqual(output, "be there")
        let prompt = try XCTUnwrap(transport.requestBody(0)["prompt"] as? String)
        XCTAssertTrue(prompt.hasSuffix("Text:\nI will"), "no lone space at the end of the prompt")

        let glued = try await Self.collect(backend.complete(request))
        XCTAssertEqual(glued, "", "an answer that glues onto the last word gives no suggestion")
    }

    func testASentenceStartIsNotSentToTheServer() async throws {
        let transport = StubLocalServerTransport(fallback: .ollama([" We", " made", " it"]))
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "m", transport: transport)
        let output = try await Self.collect(backend.complete(Self.request("The meeting went well. ")))
        XCTAssertEqual(output, "", "without token scores a new sentence is a guess")
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testStreamErrorsAndNewlinesEndTheSuggestion() async throws {
        let transport = StubLocalServerTransport(scripts: [
            .init(chunks: [Data((#"{"response":" fine so"}"# + "\n" + #"{"error":"model 'm' not found"}"# + "\n").utf8)]),
            .ollama([" one\nTwo"]),
        ])
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "m", transport: transport)
        var received = ""
        do {
            for try await piece in backend.complete(Self.request("It all")) { received += piece }
            XCTFail("the error was swallowed")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .modelMissing(.ollama, "m"))
        }
        XCTAssertEqual(received, " fine")
        let output = try await Self.collect(backend.complete(Self.request("It all")))
        XCTAssertEqual(output, " one")
    }

    // MARK: - Rewrite

    func testRewriteUsesTheChatEndpointsOfBothServers() async throws {
        let ollama = StubLocalServerTransport(fallback: .ollama(["Hello ", "there, ", "Sam."], chat: true))
        let ollamaBackend = LocalServerBackend(provider: .ollama, address: "", model: "llama3.2", transport: ollama)
        let ollamaText = try await Self.collect(ollamaBackend.generate(system: "Be kind.", user: "hi sam", maxTokens: 64))
        XCTAssertEqual(ollamaText, "Hello there, Sam.")
        XCTAssertEqual(ollama.requests[0].url?.path, "/api/chat")
        let ollamaBody = ollama.requestBody(0)
        let messages = try XCTUnwrap(ollamaBody["messages"] as? [[String: String]])
        XCTAssertEqual(messages, [["role": "system", "content": "Be kind."], ["role": "user", "content": "hi sam"]])
        XCTAssertEqual((ollamaBody["options"] as? [String: Any])?["num_predict"] as? Int, 64)
        XCTAssertEqual(ollamaBody["think"] as? Bool, false, "thinking models answer straight away")

        let lmStudio = StubLocalServerTransport(fallback: .lmStudio(["Hi", " Sam", "\nThanks"], chat: true))
        let lmBackend = LocalServerBackend(provider: .lmStudio, address: "", model: "qwen", transport: lmStudio)
        let lmText = try await Self.collect(lmBackend.generate(system: "s", user: "u", maxTokens: 32))
        XCTAssertEqual(lmText, "Hi Sam\nThanks", "rewrites keep their line breaks")
        XCTAssertEqual(lmStudio.requests[0].url?.path, "/v1/chat/completions")
        XCTAssertEqual(lmStudio.requestBody(0)["max_tokens"] as? Int, 32)
    }

    func testRewriteSessionWorksThroughAServerBackend() async throws {
        let transport = StubLocalServerTransport(scripts: [
            .init(chunks: [Data(#"{"models":[{"name":"llama3.2"}]}"#.utf8)]),
            .ollama(["Hi"]),
            .ollama(["Could you send ", "the file today?"], chat: true),
        ])
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "llama3.2", transport: transport)
        try await backend.prepare()
        let session = RewriteSession(originalText: "send the file today", sourceAppName: "Mail", backend: { backend }, writerName: "")
        session.choose(.tone(.professional))
        let deadline = Date().addingTimeInterval(2)
        while session.result == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(session.result, "Could you send the file today?")
    }

    // MARK: - Cancelling

    func testCancelStopsTheStreamAndNothingArrivesLate() async throws {
        // Words are shown once the next one starts, so " three" stays held back.
        let lines = [#"{"response":" one","done":false}"#, #"{"response":" two","done":false}"#, #"{"response":" three","done":false}"#]
        let first = Data(lines.map { $0 + "\n" }.joined().utf8)
        let late = Data((#"{"response":" LATE","done":false}"# + "\n").utf8)
        let transport = StubLocalServerTransport(fallback: .init(chunks: [first], hang: true, lateChunks: [late]))
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "m", transport: transport)

        var received: [String] = []
        var ended: Error?
        let consumer = Task {
            do {
                for try await piece in backend.complete(Self.request("Count to", maxWords: 6)) { received.append(piece) }
            } catch {
                ended = error
            }
        }
        let deadline = Date().addingTimeInterval(2)
        while received.count < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertEqual(received, [" one", " two"])

        backend.cancelAll()
        await consumer.value
        XCTAssertTrue(ended is CancellationError)
        XCTAssertEqual(transport.terminations, 1, "the request itself was cancelled")

        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(transport.lateYields, 1, "the stub did try to send more")
        XCTAssertEqual(received, [" one", " two"], "nothing arrives after the cancel")
    }

    func testANewRequestSupersedesTheOneInFlight() async throws {
        let transport = StubLocalServerTransport(scripts: [
            .init(chunks: [], hang: true),
            .ollama([" second"]),
        ])
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "m", transport: transport)
        let firstStream = backend.complete(Self.request("a"))
        let first = Task { () -> Error? in
            do {
                for try await _ in firstStream {}
                return nil
            } catch {
                return error
            }
        }
        while transport.requests.count < 1 { try await Task.sleep(for: .milliseconds(2)) }

        let second = try await Self.collect(backend.complete(Self.request("and b")))
        XCTAssertEqual(second, " second")
        let firstError = await first.value
        XCTAssertTrue(firstError is CancellationError, "the older request ends when a newer one starts")
        let deadline = Date().addingTimeInterval(1)
        while transport.terminations < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertEqual(transport.terminations, 2, "both HTTP requests are over: nothing piles up")
    }

    func testCancellingTheCallersTaskCancelsTheRequest() async throws {
        let transport = StubLocalServerTransport(fallback: .init(chunks: [], hang: true))
        let backend = LocalServerBackend(provider: .lmStudio, address: "", model: "m", transport: transport)
        let consumer = Task {
            for try await _ in backend.complete(Self.request("x")) {}
        }
        while transport.requests.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        consumer.cancel()
        _ = await consumer.result
        let deadline = Date().addingTimeInterval(1)
        while transport.terminations == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertEqual(transport.terminations, 1)
    }

    // MARK: - Engine

    /// An engine with Ollama behind it, whose server answers every completion with `reply`.
    @MainActor
    private struct ServerEngine {
        let engine: CompletionEngine
        let monitor: FakeKeyMonitor
        let focus: FakeFocus
        let presenter: FakePresenter
        let transport: StubLocalServerTransport

        init(reply: [String]) async throws {
            let transport = StubLocalServerTransport(
                scripts: [.init(chunks: [Data(#"{"models":[{"name":"llama3.2:3b"}]}"#.utf8)])], fallback: .ollama(reply))
            let monitor = FakeKeyMonitor()
            let focus = FakeFocus()
            let presenter = FakePresenter()
            let backend = LocalServerBackend(provider: .ollama, address: "", model: "llama3.2:3b", transport: transport)
            try await backend.prepare()
            let preferences = Preferences(defaults: UserDefaults(suiteName: "LocalServerEngine-\(UUID().uuidString)")!)
            let spellChecker = FakeSpellChecker(known: ["my", "name", "is", "alex"])
            var timing = CompletionEngine.Timing()
            timing.settle = .zero
            timing.resync = .milliseconds(5)
            timing.resyncAttempts = 5
            let engine = CompletionEngine(
                preferences: preferences, keyMonitor: monitor, focus: focus, inserter: FakeInserter(focus: focus),
                presenter: presenter, backend: { backend }, context: nil, stats: FakeStats(),
                vocabulary: VocabularyStore(preferences: preferences, spellChecker: spellChecker),
                phrases: PhraseStore(preferences: preferences), typoDetector: TypoDetector(spellChecker: spellChecker), timing: timing
            )
            engine.start()
            self.engine = engine
            self.transport = transport
            self.monitor = monitor
            self.focus = focus
            self.presenter = presenter
        }

        func type(_ text: String) {
            for character in text {
                _ = monitor.onKey?(KeyStroke(keyCode: 0, characters: String(character), modifiers: [], isRepeat: false))
                focus.before += String(character)
            }
        }

        /// Waits until the ghost shows `text`, or a few seconds have passed.
        func waitUntilShowing(_ text: String) async throws {
            let deadline = Date().addingTimeInterval(3)
            while !(presenter.events.last == .show(text) || presenter.events.last == .update(text)), Date() < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        var lastPrompt: String? { transport.requestBody(transport.requests.count - 1)["prompt"] as? String }
    }

    func testASuggestionArrivesThroughTheServerBackend() async throws {
        let server = try await ServerEngine(reply: ["ame", " is", " Alex."])
        defer { server.engine.stop() }
        server.type("My n")
        try await server.waitUntilShowing("ame is Alex.")
        XCTAssertEqual(server.presenter.events, [.show("ame"), .update("ame is Alex.")], "shown at once, then word by word")
        let lastPrompt = try XCTUnwrap(server.lastPrompt)
        XCTAssertTrue(lastPrompt.hasSuffix("Text:\nMy n"), "the typed text ends the raw prompt")
        XCTAssertTrue(lastPrompt.hasPrefix("A person is writing the text below in TextEdit."), "the same header as the built-in model")
    }

    func testAShortEndingThroughTheServerShowsWithTheNextWord() async throws {
        // The server's stream holds " is" back until " Alex." is in, so "me" alone is all there is until then.
        let server = try await ServerEngine(reply: ["me", " is", " Alex."])
        defer { server.engine.stop() }
        server.type("My na")
        try await server.waitUntilShowing("me is Alex.")
        XCTAssertEqual(server.presenter.events, [.show("me is Alex.")], "\"me\" alone never flashes first")

        let alone = try await ServerEngine(reply: ["me"])
        defer { alone.engine.stop() }
        let asked = alone.transport.requests.count
        alone.type("My na")
        let deadline = Date().addingTimeInterval(3)
        while alone.transport.requests.count == asked || alone.transport.terminations < alone.transport.requests.count,
              Date() < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(alone.transport.requests.count, asked + 1, "asked once")
        XCTAssertEqual(alone.transport.terminations, alone.transport.requests.count, "and answered")
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(alone.presenter.events.isEmpty, "\"me\" alone only finishes the typed word, by too little")
    }

    // MARK: - Settings

    func testProviderAndServerSettingsRoundTrip() {
        let suite = "LocalServerPrefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.ollamaAddress, "")
        XCTAssertEqual(preferences.lmStudioModel, "")
        preferences.provider = .ollama
        preferences.setServerAddress("  http://127.0.0.1:11500 ", for: .ollama)
        preferences.setServerModel("llama3.2:3b", for: .ollama)
        preferences.setServerAddress("localhost:4321", for: .lmStudio)
        preferences.setServerModel("qwen", for: .lmStudio)
        preferences.setServerModel("ignored", for: .llama)

        let reloaded = Preferences(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(reloaded.provider, .ollama)
        XCTAssertEqual(reloaded.serverAddress(for: .ollama), "http://127.0.0.1:11500")
        XCTAssertEqual(reloaded.serverModel(for: .ollama), "llama3.2:3b")
        XCTAssertEqual(reloaded.activeModelID, "llama3.2:3b")
        XCTAssertEqual(reloaded.serverAddress(for: .lmStudio), "localhost:4321")
        XCTAssertEqual(reloaded.serverModel(for: .lmStudio), "qwen")
        XCTAssertEqual(reloaded.serverModel(for: .llama), "")
        reloaded.provider = .lmStudio
        XCTAssertEqual(Preferences(defaults: UserDefaults(suiteName: suite)!).provider, .lmStudio)
    }

    func testOldAndUnknownSavedProvidersStillLoad() throws {
        for (stored, expected) in [("llama", ProviderKind.llama), ("apple", .apple), ("mlx", .llama), ("ollama", .ollama),
                                   ("lmStudio", .lmStudio), ("cloud-v9", .llama), ("", .llama)] {
            let defaults = UserDefaults(suiteName: "LocalServerOldPrefs-\(UUID().uuidString)")!
            defaults.set(stored, forKey: "provider")
            defaults.set("gemma-3-1b", forKey: "selectedModelID")
            let preferences = Preferences(defaults: defaults)
            XCTAssertEqual(preferences.provider, expected, stored)
            XCTAssertEqual(preferences.selectedModelID, "gemma-3-1b")
            XCTAssertEqual(preferences.ollamaAddress, "", "settings saved before servers existed have none")
        }
        let decoded = try JSONDecoder().decode([ProviderKind].self, from: Data(#"["ollama","lmStudio","future"]"#.utf8))
        XCTAssertEqual(decoded, [.ollama, .lmStudio, .llama])
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(ProviderKind.lmStudio), as: UTF8.self), #""lmStudio""#)
    }

    func testPickingAServerProviderKeepsTheBuiltInModelChoice() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LocalServerStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferences = Preferences(defaults: UserDefaults(suiteName: "LocalServerStore-\(UUID().uuidString)")!)
        var changes = 0
        let store = ModelStore(preferences: preferences, modelsFolder: folder) { changes += 1 }
        preferences.selectedModelID = "gemma-3-1b"
        store.selectProvider(.ollama)
        XCTAssertEqual(preferences.provider, .ollama)
        XCTAssertEqual(preferences.selectedModelID, "gemma-3-1b")
        XCTAssertEqual(changes, 1)
        store.selectProvider(.ollama)
        XCTAssertEqual(changes, 1, "choosing the same provider again changes nothing")
        store.selectProvider(.lmStudio)
        XCTAssertEqual(preferences.provider, .lmStudio)
        XCTAssertEqual(changes, 2)
        XCTAssertTrue(ProviderKind.allCases.contains(.ollama))
        XCTAssertEqual(ProviderKind.ollama.title, "Ollama")
        XCTAssertEqual(ProviderKind.lmStudio.title, "LM Studio")
    }

    func testServiceLoadsTheServerSelectionAndRecordsReachability() async throws {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "LocalServerService-\(UUID().uuidString)")!)
        let models = ModelStore(preferences: preferences, modelsFolder: FileManager.default.temporaryDirectory) {}
        preferences.provider = .ollama
        preferences.setServerModel("llama3.2:3b", for: .ollama)
        preferences.setServerAddress("http://127.0.0.1:11500", for: .ollama)
        var selections: [InferenceService.Selection] = []
        var transport = StubLocalServerTransport(fallback: .init(error: URLError(.cannotConnectToHost)))
        let service = InferenceService(preferences: preferences, models: models, idleUnloadInterval: nil) { selection in
            selections.append(selection)
            return LocalServerBackend(provider: selection.provider, address: selection.serverAddress, model: selection.modelID,
                                      transport: transport)
        }
        await service.reload()
        XCTAssertEqual(selections.first?.modelID, "llama3.2:3b")
        XCTAssertEqual(selections.first?.serverAddress, "http://127.0.0.1:11500")
        XCTAssertNil(selections.first?.fileURL)
        XCTAssertEqual(service.status, .failed("Ollama isn't running. Open Ollama and try again."))
        XCTAssertEqual(service.serverReachable, false)

        transport = StubLocalServerTransport(
            scripts: [.init(chunks: [Data(#"{"models":[{"name":"llama3.2:3b"}]}"#.utf8)])], fallback: .ollama([" ok"]))
        await service.reload()
        XCTAssertEqual(service.status, .ready)
        XCTAssertEqual(service.serverReachable, true)
        XCTAssertTrue(service.backend is LocalServerBackend)
        XCTAssertEqual(transport.requests.count, 3, "the list, the model check, then the warm-up completion")
    }

    // MARK: - Check-up

    func testCheckupShowsTheServerProviderButNoAddressOrText() {
        var snapshot = DiagnosticSnapshot(
            tabbitVersion: "0.3.0", tabbitBuild: "4", macOSVersion: "Version 26.1", macModel: "Mac14,2",
            architecture: "arm64", appName: "Mail", bundleID: "com.apple.mail", appVersion: "16.0", family: .native,
            probe: FocusProbe(), appBlocked: false, suggestionsOn: true, provider: .ollama, modelID: "llama3.2:3b",
            modelState: "ready", serverReachable: true, accessibilityGranted: true, inputMonitoringGranted: true)
        var text = DiagnosticReport.text(for: snapshot)
        XCTAssertTrue(text.contains("Provider: ollama"))
        XCTAssertTrue(text.contains("Model: picked (name not included)"))
        XCTAssertFalse(text.contains("llama3.2"), "the model's name is the user's own")
        XCTAssertTrue(text.contains("Server: reachable on this Mac"))
        XCTAssertFalse(text.contains("11434"))
        XCTAssertFalse(text.contains("localhost"))

        snapshot.provider = .lmStudio
        snapshot.serverReachable = false
        snapshot.modelState = "failed"
        text = DiagnosticReport.text(for: snapshot)
        XCTAssertTrue(text.contains("Provider: lmStudio"))
        XCTAssertTrue(text.contains("Server: not reachable"))
        snapshot.serverReachable = nil
        XCTAssertTrue(DiagnosticReport.text(for: snapshot).contains("Server: not checked"))
        snapshot.provider = .llama
        XCTAssertTrue(DiagnosticReport.text(for: snapshot).contains("Server: not used"))
        XCTAssertEqual(DiagnosticReport.text(for: snapshot).components(separatedBy: "\n").count, DiagnosticReport.keys.count)
    }

    // MARK: - Models page model

    func testConnectionListsModelsAndPicksOneWhenNoneIsPicked() async {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "LocalServerConnection-\(UUID().uuidString)")!)
        preferences.provider = .ollama
        var reloads = 0
        let found = [LocalServerModel(name: "llama3.2:3b", detail: "3.2B"), LocalServerModel(name: "gemma3:1b", detail: "")]
        let connection = LocalServerConnection(provider: .ollama, preferences: preferences,
                                               listModels: { _, _ in found }, onSelectionChange: { reloads += 1 })
        connection.check()
        XCTAssertEqual(connection.state, .checking)
        await connection.waitForCheck()
        XCTAssertEqual(connection.state, .connected(found))
        XCTAssertEqual(preferences.ollamaModel, "llama3.2:3b")
        XCTAssertEqual(reloads, 1)
        connection.select("gemma3:1b")
        XCTAssertEqual(preferences.ollamaModel, "gemma3:1b")
        XCTAssertEqual(reloads, 2)

        connection.setAddress("http://localhost:11434")
        XCTAssertEqual(preferences.ollamaAddress, "", "the default is stored as empty")
        connection.setAddress("127.0.0.1:11500")
        XCTAssertEqual(preferences.ollamaAddress, "127.0.0.1:11500")
        await connection.waitForCheck()
    }

    func testConnectionExplainsProblemsPlainly() async {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "LocalServerConnection-\(UUID().uuidString)")!)
        let empty = LocalServerConnection(provider: .ollama, preferences: preferences, listModels: { _, _ in [] }, onSelectionChange: {})
        empty.check()
        await empty.waitForCheck()
        XCTAssertEqual(empty.state, .noModels, "the server is there but has nothing to offer")

        let off = LocalServerConnection(provider: .lmStudio, preferences: preferences,
                                        listModels: { _, _ in throw LocalServerError.notRunning(.lmStudio) }, onSelectionChange: {},
                                        locate: { _ in .app(URL(fileURLWithPath: "/Applications/LM Studio.app")) })
        off.check()
        await off.waitForCheck()
        XCTAssertEqual(off.state, .failed("LM Studio's server is off. Turn it on in LM Studio's Developer tab."))

        let real = LocalServerConnection(provider: .ollama, preferences: preferences, onSelectionChange: {})
        preferences.setServerAddress("http://localhost.evil.com:11434", for: .ollama)
        real.check()
        await real.waitForCheck()
        XCTAssertEqual(real.state, .failed(LocalServerError.notLoopback.localizedDescription))
    }

    func testSettingsSearchFindsTheServerControls() {
        XCTAssertEqual(SettingsSearchIndex.search("ollama").first?.title, "Ollama")
        XCTAssertEqual(SettingsSearchIndex.search("lm studio").first?.title, "LM Studio")
        XCTAssertTrue(SettingsSearchIndex.search("server address").contains { $0.title == "Server address" && $0.page == .models })
        XCTAssertTrue(SettingsSearchIndex.search("check connection").contains { $0.title == "Check connection" })
        XCTAssertTrue(SettingsSearchIndex.search("localhost").contains { $0.page == .models })
    }

    // MARK: - Helpers

    static func request(_ prefix: String, maxWords: Int = 6) -> CompletionRequest {
        CompletionRequest(prefix: prefix, suffix: "", context: nil, vocabulary: [], maxWords: maxWords, appName: "Notes",
                          writerName: "")
    }

    static func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> String {
        var text = ""
        for try await piece in stream { text += piece }
        return text
    }
}
