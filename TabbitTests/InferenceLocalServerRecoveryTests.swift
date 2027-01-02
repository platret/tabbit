import XCTest
@testable import Tabbit

/// Ollama and LM Studio after things go wrong: a server that comes up late, a model the server cannot run,
/// thinking models, cloud models, a cancelled stream, going back to the built-in model, and what the Models page,
/// the check-up, the rewrite HUD and search say about it. No network: `StubLocalServerTransport` answers.
@MainActor
final class InferenceLocalServerRecoveryTests: XCTestCase {
    private static let tags = Data(#"{"models":[{"name":"llama3.2:3b"}]}"#.utf8)
    private static let lmStudioList = StubLocalServerTransport.Script(chunks: [Data(#"{"data":[{"id":"qwen3"}]}"#.utf8)])

    private func makePreferences(_ provider: ProviderKind = .ollama, model: String = "llama3.2:3b") -> Preferences {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "LocalServerRecovery-\(UUID().uuidString)")!)
        preferences.provider = provider
        preferences.setServerModel(model, for: provider)
        return preferences
    }

    private func makeService(_ preferences: Preferences, retry: Duration = .milliseconds(40),
                             transport: @escaping @MainActor () -> StubLocalServerTransport) -> InferenceService {
        let models = ModelStore(preferences: preferences, modelsFolder: FileManager.default.temporaryDirectory) {}
        return InferenceService(preferences: preferences, models: models, idleUnloadInterval: nil, serverRetryDelay: retry) { selection in
            LocalServerBackend(provider: selection.provider, address: selection.serverAddress, model: selection.modelID,
                               transport: transport())
        }
    }

    private func waitFor(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 2) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: - A server that comes up after Tabbit

    /// Tabbit opens at login before Ollama does. Once Ollama is up, the next keystroke's `backend` access loads
    /// it again and the suggestion after that arrives, with no visit to the Models page.
    func testAServerThatComesUpLaterIsPickedUpWithoutOpeningSettings() async throws {
        let preferences = makePreferences()
        var transport = StubLocalServerTransport(fallback: .init(error: URLError(.cannotConnectToHost)))
        var loads = 0
        let service = makeService(preferences, retry: .milliseconds(250)) {
            loads += 1
            return transport
        }
        await service.reload()
        XCTAssertEqual(service.status, .failed("Ollama isn't running. Open Ollama and try again."))
        XCTAssertEqual(service.serverProblem, "Ollama isn't running. Open Ollama and try again.")
        XCTAssertNil(service.backend, "right away: no retry storm on every keystroke")
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(loads, 1)

        // Ollama is up now.
        transport = StubLocalServerTransport(scripts: [.init(chunks: [Self.tags])], fallback: .ollama([" there"]))
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertNil(service.backend, "this keystroke starts the reload")
        try await waitFor { service.status == .ready }
        XCTAssertEqual(loads, 2)
        XCTAssertEqual(service.serverReachable, true)
        XCTAssertNil(service.serverProblem)
        let backend = try XCTUnwrap(service.backend)
        let text = try await InferenceLocalServerTests.collect(backend.complete(InferenceLocalServerTests.request("Hi you")))
        XCTAssertEqual(text, " there")
    }

    func testOnlySettingsProblemsWaitForTheUser() async throws {
        // A refused address cannot fix itself: no retries, and the server was never asked.
        let preferences = makePreferences()
        preferences.setServerAddress("http://localhost.evil.com:11434", for: .ollama)
        var loads = 0
        let service = makeService(preferences, retry: .zero) {
            loads += 1
            return StubLocalServerTransport()
        }
        await service.reload()
        XCTAssertEqual(service.status, .failed(LocalServerError.notLoopback.localizedDescription))
        XCTAssertNil(service.serverReachable, "never contacted, so the check-up must not say it answered")
        _ = service.backend
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(loads, 1)
    }

    // MARK: - Check-up reachability

    /// No model picked and Ollama closed: the server was asked first, so the check-up says "not reachable"
    /// rather than claiming an answer.
    func testReachabilityIsOnlyClaimedWhenTheServerAnswered() async throws {
        let closed = makeService(makePreferences(model: "")) {
            StubLocalServerTransport(fallback: .init(error: URLError(.cannotConnectToHost)))
        }
        await closed.reload()
        XCTAssertEqual(closed.status, .failed("Ollama isn't running. Open Ollama and try again."))
        XCTAssertEqual(closed.serverReachable, false)

        let open = makeService(makePreferences(model: "")) { StubLocalServerTransport(fallback: .init(chunks: [Self.tags])) }
        await open.reload()
        XCTAssertEqual(open.status, .failed("Choose your Ollama model on the Models page."))
        XCTAssertNil(open.serverReachable)
        XCTAssertEqual(LocalServerError.noModelSelected(.ollama).serverAnswered, nil)
        XCTAssertEqual(LocalServerError.invalidAddress(.ollama).serverAnswered, nil)
        XCTAssertEqual(LocalServerError.timedOut(.ollama).serverAnswered, false)
        XCTAssertEqual(LocalServerError.modelFailed(.ollama, "m", message: nil).serverAnswered, true)
    }

    // MARK: - A model the server cannot run

    func testAModelTheServerCannotRunFailsTheLoadWithTheServersReason() async throws {
        let preferences = makePreferences(model: "big:30b")
        let oom = LocalServerHTTPStatus(
            status: 500, body: Data(#"{"error":"model requires more system memory (19.1 GiB) than is available (12.3 GiB)"}"#.utf8))
        let transport = StubLocalServerTransport(scripts: [.init(chunks: [Data(#"{"models":[{"name":"big:30b"}]}"#.utf8)]),
                                                           .init(error: oom)])
        let service = makeService(preferences) { transport }
        await service.reload()
        XCTAssertEqual(service.status, .failed(
            "Ollama couldn't run \u{201C}big:30b\u{201D}. It said: model requires more system memory (19.1 GiB) than is available (12.3 GiB)"))
        XCTAssertEqual(service.serverReachable, true, "the server is there; the model is the problem")
        XCTAssertNil(service.backend)
        XCTAssertEqual(transport.requestBody(1)["prompt"] as? String, "Hello", "the server's words are shown only for this fixed prompt")

        // The same, reported inside a 200 stream.
        let streamed = StubLocalServerTransport(scripts: [
            .init(chunks: [Data(#"{"models":[{"name":"big:30b"}]}"#.utf8)]),
            .init(chunks: [Data((#"{"error":"llama runner process has terminated"}"# + "\n").utf8)]),
        ])
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "big:30b", transport: streamed)
        do {
            try await backend.prepare()
            XCTFail("prepared a model that cannot run")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .modelFailed(.ollama, "big:30b", message: "llama runner process has terminated"))
        }
        XCTAssertFalse(backend.isReady)
    }

    func testAModelStillLoadingIsNotAFailure() async throws {
        let transport = StubLocalServerTransport(scripts: [.init(chunks: [Self.tags]), .init(error: URLError(.timedOut))])
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "llama3.2:3b", transport: transport)
        try await backend.prepare()
        XCTAssertTrue(backend.isReady, "a big model can take longer than the wait; the server keeps loading it")
    }

    func testLMStudioWithNothingLoadedSaysToLoadAModel() async throws {
        let notLoaded = LocalServerHTTPStatus(
            status: 400, body: Data(#"{"error":{"message":"No models loaded. Please load a model in the developer page.","type":"invalid_request_error"}}"#.utf8))
        XCTAssertEqual(LocalServerBackend.mapError(notLoaded, provider: .lmStudio, model: "qwen", keepServerText: false) as? LocalServerError,
                       .modelNotLoaded(.lmStudio))
        XCTAssertEqual(LocalServerAPI.streamError("No models loaded", provider: .lmStudio, model: "qwen"), .modelNotLoaded(.lmStudio))

        let empty = StubLocalServerTransport(fallback: .init(chunks: [Data(#"{"data":[]}"#.utf8)]))
        do {
            try await LocalServerBackend(provider: .lmStudio, address: "", model: "qwen", transport: empty).prepare()
            XCTFail("prepared with nothing loaded")
        } catch {
            XCTAssertEqual(error.localizedDescription, "No models loaded. Load or download one in LM Studio first.")
        }
    }

    // MARK: - Thinking models in rewrite

    func testThinkingIsParsedButNeverShown() {
        XCTAssertEqual(LocalServerAPI.parseStreamLine(#"{"message":{"role":"assistant","content":"","thinking":"Okay, the user"},"done":false}"#,
                                                      provider: .ollama, chat: true), [.thinking])
        XCTAssertEqual(LocalServerAPI.parseStreamLine(#"data: {"choices":[{"delta":{"reasoning_content":"Hmm"},"finish_reason":null}]}"#,
                                                      provider: .lmStudio, chat: true), [.thinking])
        XCTAssertEqual(LocalServerAPI.parseStreamLine(#"data: {"choices":[{"delta":{"content":"Hi","reasoning":""},"finish_reason":null}]}"#,
                                                      provider: .lmStudio, chat: true), [.text("Hi")])
    }

    /// Replace would swap the whole selection for a text without its end.
    func testARewriteTheServerCutOffFails() async throws {
        let ollama = #"{"message":{"role":"assistant","content":"Dear team, we"},"done":false}"# + "\n"
            + #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"length"}"# + "\n"
        let lmStudio = "data: " + #"{"choices":[{"delta":{"content":"Dear team, we"},"finish_reason":null}]}"# + "\n\n"
            + "data: " + #"{"choices":[{"delta":{},"finish_reason":"length"}]}"# + "\n\n" + "data: [DONE]\n\n"
        for (provider, answer) in [(ProviderKind.ollama, ollama), (.lmStudio, lmStudio)] {
            let backend = LocalServerBackend(provider: provider, address: "", model: "m",
                                             transport: StubLocalServerTransport(fallback: .split(answer, every: 9)))
            do {
                _ = try await InferenceLocalServerTests.collect(backend.generate(system: "s", user: "u", maxTokens: 96))
                XCTFail("a cut answer passed as whole")
            } catch {
                XCTAssertEqual(error as? RewriteLimitError, .cutOff)
            }
        }
        XCTAssertEqual(LocalServerAPI.parseStreamLine(#"{"response":"","done":true,"done_reason":"length"}"#, provider: .ollama, chat: false),
                       [.done], "a suggestion ends at its limit all the time")
    }

    func testARewriteThatOnlyThoughtSaysSoPlainly() async throws {
        let thinking = #"{"message":{"role":"assistant","content":"","thinking":"The user wants"},"done":false}"# + "\n"
            + #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"length"}"# + "\n"
        let ollama = LocalServerBackend(provider: .ollama, address: "", model: "qwen3:4b",
                                        transport: StubLocalServerTransport(fallback: .split(thinking, every: 9)))
        do {
            _ = try await InferenceLocalServerTests.collect(ollama.generate(system: "s", user: "u", maxTokens: 96))
            XCTFail("an answer of only thinking passed as empty")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .thinkingOnly(.ollama))
        }

        let reasoning = "data: " + #"{"choices":[{"delta":{"reasoning_content":"Let me"},"finish_reason":null}]}"# + "\n\n"
            + "data: " + #"{"choices":[{"delta":{},"finish_reason":"length"}]}"# + "\n\n" + "data: [DONE]\n\n"
        let lmStudio = LocalServerBackend(provider: .lmStudio, address: "", model: "qwen3",
                                          transport: StubLocalServerTransport(fallback: .split(reasoning, every: 11)))
        do {
            _ = try await InferenceLocalServerTests.collect(lmStudio.generate(system: "s", user: "u", maxTokens: 96))
            XCTFail("an answer of only reasoning passed as empty")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .thinkingOnly(.lmStudio))
        }
    }

    /// LM Studio without reasoning separation puts `<think>…</think>` into the answer itself.
    func testThinkBlocksNeverReachTheRewrite() async throws {
        let transport = StubLocalServerTransport(scripts: [Self.lmStudioList, .lmStudio(["Hi"])],
                                                 fallback: .lmStudio(["<thi", "nk>Okay, the user wants it fri", "endly.</th", "ink>\n\n",
                                                                      "Could you send ", "the file today?"], chat: true))
        let backend = LocalServerBackend(provider: .lmStudio, address: "", model: "qwen3", transport: transport)
        try await backend.prepare()
        let session = RewriteSession(originalText: "send the file today", sourceAppName: "Mail", backend: { backend }, writerName: "")
        var shown: [String] = []
        session.choose(.tone(.professional))
        try await waitFor {
            if case .streaming(let text) = session.phase { shown.append(text) }
            return session.result != nil
        }
        XCTAssertEqual(session.result, "Could you send the file today?")
        XCTAssertFalse(shown.contains { $0.contains("think") || $0.contains("Okay") }, "\(shown)")

        XCTAssertEqual(RewriteOutputCleaner.clean("<think>still going", original: "hi", isFinal: false), "")
        XCTAssertEqual(RewriteOutputCleaner.clean("<thi", original: "hi", isFinal: false), "")
        XCTAssertEqual(RewriteOutputCleaner.clean("reasoning here</think>\nHello there.", original: "hi", isFinal: true), "Hello there.")
        XCTAssertEqual(RewriteOutputCleaner.clean("Use <think> tags", original: "use <think> tags", isFinal: true), "Use <think> tags",
                       "text that is about think tags stays")
        XCTAssertTrue(RewriteOutputCleaner.isOnlyThinking("<think>Okay so", original: "hi"))
        XCTAssertFalse(RewriteOutputCleaner.isOnlyThinking("", original: "hi"))

        let onlyThinking = LocalServerBackend(
            provider: .lmStudio, address: "", model: "qwen3",
            transport: StubLocalServerTransport(scripts: [Self.lmStudioList, .lmStudio(["Hi"])],
                                                fallback: .lmStudio(["<think>Okay, the user"], chat: true)))
        try await onlyThinking.prepare()
        let second = RewriteSession(originalText: "hi", sourceAppName: "Mail", backend: { onlyThinking }, writerName: "")
        second.choose(.tone(.professional))
        try await waitFor { if case .failed = second.phase { return true } else { return false } }
        XCTAssertEqual(second.phase, .failed(LocalServerError.thinkingOnly(.lmStudio).localizedDescription))
    }

    // MARK: - Cloud models

    func testCloudModelsAreNeverOfferedPickedOrUsed() async throws {
        let tags = """
        {"models":[
          {"name":"gpt-oss:120b-cloud","model":"gpt-oss:120b-cloud","remote_model":"gpt-oss:120b","remote_host":"https://ollama.com:443","size":384},
          {"name":"my-helper:latest","model":"my-helper:latest","remote_host":"https://ollama.com:443","remote_model":"gemma4"},
          {"name":"gemma4:cloud","model":"gemma4:cloud","size":0},
          {"name":"llama3.2:3b","model":"llama3.2:3b","size":2019393189,"details":{"parameter_size":"3.2B"}}
        ]}
        """
        let parsed = try LocalServerAPI.parseModels(Data(tags.utf8), provider: .ollama)
        XCTAssertEqual(parsed.map(\.isRemote), [true, true, true, false], "remote_host, an `ollama create` stub, and a :cloud name")
        XCTAssertFalse(LocalServerAPI.isCloudModel(name: "cloudy:7b", entry: [:]))
        XCTAssertFalse(LocalServerAPI.isCloudModel(name: "llama3.2:3b", entry: ["remote_host": ""]))

        // The Models page hides them and never picks one, even when it is listed first.
        let preferences = makePreferences(model: "")
        let connection = LocalServerConnection(provider: .ollama, preferences: preferences, listModels: { _, _ in parsed },
                                               onSelectionChange: {})
        connection.check()
        await connection.waitForCheck()
        XCTAssertEqual(connection.models.map(\.name), ["llama3.2:3b"])
        XCTAssertEqual(connection.hiddenCloudModels, 3)
        XCTAssertEqual(preferences.ollamaModel, "llama3.2:3b")

        let onlyCloud = LocalServerConnection(provider: .ollama, preferences: makePreferences(model: ""),
                                              listModels: { _, _ in Array(parsed.prefix(3)) }, onSelectionChange: {})
        onlyCloud.check()
        await onlyCloud.waitForCheck()
        XCTAssertEqual(onlyCloud.state, .noModels)

        // A cloud model saved earlier is refused before any text is sent.
        let transport = StubLocalServerTransport(fallback: .init(chunks: [Data(tags.utf8)]))
        let backend = LocalServerBackend(provider: .ollama, address: "", model: "my-helper:latest", transport: transport)
        do {
            try await backend.prepare()
            XCTFail("prepared a cloud model")
        } catch {
            XCTAssertEqual(error as? LocalServerError, .cloudModel(.ollama, "my-helper:latest"))
        }
        XCTAssertEqual(transport.requests.map { $0.url?.path }, ["/api/tags"], "nothing but the list was asked")
    }

    func testAPickThatWentMissingIsKeptAndShown() async {
        let preferences = makePreferences(model: "mistral:7b")
        var reloads = 0
        let connection = LocalServerConnection(provider: .ollama, preferences: preferences,
                                               listModels: { _, _ in [LocalServerModel(name: "llama3.2:3b", detail: "")] },
                                               onSelectionChange: { reloads += 1 })
        connection.check()
        await connection.waitForCheck()
        XCTAssertEqual(preferences.ollamaModel, "mistral:7b", "only the user changes their pick")
        XCTAssertTrue(connection.selectedModelIsMissing)
        XCTAssertEqual(reloads, 1)
    }

    // MARK: - Not installed

    /// Issue 111: the Models page stays open while Ollama starts.
    func testTheModelsPageNoticesAServerThatStartsWhileItIsOpen() async throws {
        let preferences = makePreferences()
        let asked = LockedBox<[String]>([])
        let up = LockedBox<[String]>([])
        var reloads = 0
        let connection = LocalServerConnection(provider: .ollama, preferences: preferences, listModels: { provider, address in
            asked.withValue { $0.append(address) }
            guard !up.value.isEmpty else { throw LocalServerError.notRunning(provider) }
            return [LocalServerModel(name: "llama3.2:3b", detail: "")]
        }, onSelectionChange: { reloads += 1 }, locate: { _ in .commandLine })

        await connection.tryAgain()
        XCTAssertEqual(asked.value.count, 0, "nothing failed yet")
        connection.check()
        await connection.waitForCheck()
        let failed = connection.state
        guard case .failed = failed else { return XCTFail("\(failed)") }

        let page = Task { await connection.keepTrying(every: .milliseconds(10)) }
        try await waitFor { asked.value.count >= 3 }
        XCTAssertEqual(connection.state, failed, "still down: the message stays as it is")
        XCTAssertEqual(reloads, 0)

        up.withValue { $0.append("up") }
        try await waitFor { connection.models.map(\.name) == ["llama3.2:3b"] }
        XCTAssertNil(connection.action)
        XCTAssertEqual(reloads, 1)

        let count = asked.value.count
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(asked.value.count, count, "a server that answers is left alone")
        page.cancel()
        await page.value
    }

    func testAnAnswerFromTheOldAddressIsDropped() async {
        let preferences = makePreferences()
        let connection = LocalServerConnection(provider: .ollama, preferences: preferences, state: .failed("down"),
                                               listModels: { _, _ in
            await MainActor.run { preferences.setServerAddress("http://127.0.0.1:9", for: .ollama) }
            return [LocalServerModel(name: "old", detail: "")]
        }, onSelectionChange: {}, locate: { _ in .commandLine })
        await connection.tryAgain()
        XCTAssertEqual(connection.state, .failed("down"))
    }

    func testAMissingAppIsOfferedForDownloadAndAnInstalledOneToOpen() async {
        let preferences = makePreferences()
        let down: LocalServerConnection.ModelLister = { provider, _ in throw LocalServerError.notRunning(provider) }

        let missing = LocalServerConnection(provider: .ollama, preferences: preferences, listModels: down, onSelectionChange: {},
                                            locate: { _ in .missing })
        missing.check()
        await missing.waitForCheck()
        XCTAssertEqual(missing.state, .failed("Ollama isn't on this Mac yet. Get it, add a model, then check again."))
        XCTAssertEqual(missing.action, .download(URL(string: "https://ollama.com/download")!))
        XCTAssertEqual(missing.action?.title(for: "Ollama"), "Get Ollama")

        let app = URL(fileURLWithPath: "/Applications/LM Studio.app")
        let installed = LocalServerConnection(provider: .lmStudio, preferences: preferences, listModels: down, onSelectionChange: {},
                                              locate: { _ in .app(app) })
        installed.check()
        await installed.waitForCheck()
        XCTAssertEqual(installed.state, .failed("LM Studio's server is off. Turn it on in LM Studio's Developer tab."))
        XCTAssertEqual(installed.action, .open(app))

        let commandLine = LocalServerConnection(provider: .ollama, preferences: preferences, listModels: down, onSelectionChange: {},
                                                locate: { _ in .commandLine })
        commandLine.check()
        await commandLine.waitForCheck()
        XCTAssertEqual(commandLine.state, .failed("Ollama isn't running. Open Ollama and try again."))
        XCTAssertNil(commandLine.action)

        // Another failure offers nothing to open.
        let refused = LocalServerConnection(provider: .ollama, preferences: preferences,
                                            listModels: { _, _ in throw LocalServerError.notLoopback }, onSelectionChange: {},
                                            locate: { _ in .missing })
        refused.check()
        await refused.waitForCheck()
        XCTAssertNil(refused.action)
    }

    // MARK: - Cancelling

    /// A chunk ends in the middle of a line and the next keystroke cancels the request: the half line is not
    /// reported as a broken answer (that would read as a broken server in the logs).
    func testACancelledStreamWithAHalfLineIsNotAFailure() async throws {
        let half = Data(("data: " + #"{"choices":[{"text":" mor"#).utf8)
        let transport = StubLocalServerTransport(fallback: .init(chunks: [half], hang: true))
        let failures = LockedBox<[String]>([])
        let backend = LocalServerBackend(provider: .lmStudio, address: "", model: "m", transport: transport,
                                         onFailure: { error in failures.withValue { $0.append(error.localizedDescription) } })
        let consumer = Task {
            for try await _ in backend.complete(InferenceLocalServerTests.request("x")) {}
        }
        while transport.requests.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        try await Task.sleep(for: .milliseconds(20))
        backend.cancelAll()
        _ = await consumer.result
        try await waitFor { transport.terminations > 0 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(failures.value, [])

        // A real broken line still counts.
        let broken = LocalServerBackend(provider: .lmStudio, address: "", model: "m",
                                        transport: StubLocalServerTransport(fallback: .init(chunks: [half])),
                                        onFailure: { error in failures.withValue { $0.append(error.localizedDescription) } })
        _ = try? await InferenceLocalServerTests.collect(broken.complete(InferenceLocalServerTests.request("x")))
        XCTAssertEqual(failures.value.count, 1)
    }

    // MARK: - Back to the built-in model

    func testSwitchingBackFromAServerKeepsTheGGUFPick() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LocalServerBack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recommended = try XCTUnwrap(ModelCatalog.entries.first { $0.recommended && $0.provider == .llama })
        let other = try XCTUnwrap(ModelCatalog.entries.first { !$0.recommended && $0.provider == .llama })
        for entry in [recommended, other] {
            try Data(repeating: 0, count: 16).write(to: folder.appendingPathComponent(entry.fileName))
        }
        let preferences = Preferences(defaults: UserDefaults(suiteName: "LocalServerBack-\(UUID().uuidString)")!)
        var changes = 0
        let store = ModelStore(preferences: preferences, modelsFolder: folder) { changes += 1 }
        store.refresh()
        store.select(other.id)
        XCTAssertEqual(preferences.provider, .llama)

        for server in [ProviderKind.ollama, .lmStudio] {
            store.selectProvider(server)
            XCTAssertEqual(preferences.provider, server)
            store.selectProvider(.llama)
            XCTAssertEqual(preferences.provider, .llama)
            XCTAssertEqual(store.selectedID, other.id, "the pick made before \(server.serverName) is still the pick")
        }
        XCTAssertEqual(changes, 5, "every switch reloads")

        // The kept pick was deleted meanwhile: fall back to the recommended model.
        store.selectProvider(.ollama)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(other.fileName))
        store.refresh()
        store.selectProvider(.llama)
        XCTAssertEqual(store.selectedID, recommended.id)
    }

    // MARK: - What the user sees

    func testCheckupNeverNamesTheServerModel() {
        let snapshot = DiagnosticSnapshot(
            tabbitVersion: "0.3.0", tabbitBuild: "4", macOSVersion: "Version 26.1", macModel: "Mac14,2", architecture: "arm64",
            appName: "Mail", bundleID: "com.apple.mail", appVersion: "16.0", family: .native, probe: FocusProbe(), appBlocked: false,
            suggestionsOn: true, provider: .ollama, modelID: "registry.corp.example/team/project-x:latest", modelState: "ready",
            serverReachable: true, accessibilityGranted: true, inputMonitoringGranted: true)
        let text = DiagnosticReport.text(for: snapshot)
        XCTAssertTrue(text.contains("Model: picked (name not included)"))
        for secret in ["registry", "corp", "project-x"] {
            XCTAssertFalse(text.contains(secret), secret)
            XCTAssertFalse(DiagnosticReport.issueURL(for: snapshot).absoluteString.contains(secret), secret)
        }
        var none = snapshot
        none.modelID = ""
        XCTAssertTrue(DiagnosticReport.text(for: none).contains("Model: none"))
        var builtIn = snapshot
        builtIn.provider = .llama
        builtIn.modelID = "gemma-4-e2b"
        XCTAssertTrue(DiagnosticReport.text(for: builtIn).contains("Model: gemma-4-e2b"))
    }

    func testServerSearchResultsLeadToTheModelsPage() {
        for query in ["check connection", "server address", "ollama", "lm studio", "port"] {
            let result = SettingsSearchIndex.search(query).first
            XCTAssertEqual(result?.subtitle, "Models", query)
        }
        XCTAssertEqual(SettingsSearchIndex.search("provider").first?.subtitle, "Models")
    }
}

extension LockedBox where Value == [String] {
    func withValue(_ change: (inout [String]) -> Void) {
        var copy = value
        change(&copy)
        value = copy
    }
}
