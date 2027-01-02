import os
import XCTest
@testable import Tabbit

/// Runs the real Gemma 4 E2B model when it is present on this Mac; skipped otherwise.
/// Prints each suggestion with time to first piece and total time, cold and warm.
///
/// Debug builds score every word much slower. For real numbers add `-configuration Release ENABLE_TESTABILITY=YES
/// ENABLE_HARDENED_RUNTIME=NO` to the `xcodebuild … test` command.
final class InferenceBenchmarkTests: XCTestCase {
    /// `TABBIT_BENCH_MODEL` points at any GGUF; otherwise the model Tabbit itself downloads.
    private static let modelURL: URL = {
        if let path = ProcessInfo.processInfo.environment["TABBIT_BENCH_MODEL"] { return URL(fileURLWithPath: path) }
        return ModelStore.defaultModelsFolder.appendingPathComponent("gemma-4-E2B-it-Q4_K_M.gguf")
    }()

    private static let prefixes = [
        "My name is Alex and I",
        "Thanks for your email, I will",
        "Can we move the meeting to",
        "Hallo Thomas, vielen Dank für deine Nachricht. Ich melde mich",
        "I'm looking forward to seeing you next wee",
        "The quarterly report shows that revenue ",
        "Hey! Are you free for lunch tomorrow? I was thinking we could try the new",
        "Please find attached the invoice for",
        "Sorry for the late reply, I was",
        "Je voudrais réserver une table pour",
    ]

    private struct Timing {
        var text = ""
        var firstPiece: TimeInterval?
        var total: TimeInterval = 0
    }

    private func makeBackend() async throws -> LlamaBackend {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.modelURL.path), "Model file not on this Mac")
        let backend = LlamaBackend(modelURL: Self.modelURL)
        // Latency of the full six words: nothing is held back for confidence or content here.
        var thresholds = SuggestionPolicy.Thresholds.permissive
        thresholds.maxWordsOverride = 6
        backend.thresholds = thresholds
        let start = Date()
        try await backend.prepare()
        print(String(format: "[bench] model load %.2f s", Date().timeIntervalSince(start)))
        return backend
    }

    private func request(_ prefix: String, suffix: String = "", maxWords: Int = 6, writerName: String = "") -> CompletionRequest {
        CompletionRequest(prefix: prefix, suffix: suffix, context: nil, vocabulary: [], maxWords: maxWords, appName: "Mail",
                          writerName: writerName)
    }

    private func measure(_ stream: AsyncThrowingStream<String, Error>) async throws -> Timing {
        var timing = Timing()
        let start = Date()
        for try await piece in stream {
            if timing.firstPiece == nil { timing.firstPiece = Date().timeIntervalSince(start) }
            timing.text += piece
        }
        timing.total = Date().timeIntervalSince(start)
        return timing
    }

    private func log(_ label: String, _ prefix: String, _ timing: Timing) {
        let ttft = timing.firstPiece.map { String(format: "%4.0f", $0 * 1000) } ?? "   -"
        print("[bench] \(label) ttft \(ttft) ms  total \(String(format: "%4.0f", timing.total * 1000)) ms  | \(prefix)⟨\(timing.text)⟩")
    }

    /// The numbered next words right after a suggestion, as the app asks for them (the prompt is cached).
    func testWordChoicesLatency() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        // The whole search, also where a number is likely ("une table pour") and the app lists nothing.
        backend.maxNumberChance = 2
        for prefix in Self.prefixes {
            _ = try await measure(backend.complete(request(prefix)))
            var words: [String] = []
            let start = Date()
            for try await word in backend.wordChoices(request(prefix), minChance: 0) { words.append(word) }
            print(String(format: "[bench] choices %4.0f ms  | ", Date().timeIntervalSince(start) * 1000) + prefix + "⟨" + words.joined(separator: "|") + "⟩")
            XCTAssertFalse(words.isEmpty, prefix)
        }
    }

    func testCompletionLatencyColdAndWarm() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }

        var warmTotals: [TimeInterval] = []
        for prefix in Self.prefixes {
            let cold = try await measure(backend.complete(request(prefix)))
            log("cold", prefix, cold)
            XCTAssertFalse(cold.text.isEmpty, "No suggestion for \(prefix)")
            XCTAssertLessThanOrEqual(cold.text.split(whereSeparator: \.isWhitespace).count, 6)
            XCTAssertFalse(cold.text.contains("\n"))

            // Typing the first character of the suggestion: the cache already holds the prompt.
            let typed = prefix + String(cold.text.prefix(1))
            let warm = try await measure(backend.complete(request(typed)))
            log("warm", typed, warm)
            warmTotals.append(warm.total)
        }
        let sorted = warmTotals.sorted()
        let median = sorted[sorted.count / 2]
        print(String(format: "[bench] warm median %.0f ms, max %.0f ms", median * 1000, (sorted.last ?? 0) * 1000))
        XCTAssertLessThan(median, 0.25, "Warm 6-word suggestions should take under 250 ms")
    }

    /// The alternative to plain continuation: ask the instruction-tuned model, through its chat template, to
    /// continue the text, and fit the reply on with the same adapter Apple Intelligence uses. Printed next to the
    /// continuation numbers so the choice made in `LlamaBackend` can be checked.
    func testChatTemplateVariantForComparison() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }

        func chatCompletion(_ prefix: String) async throws -> Timing {
            let request = request(prefix)
            let prompt = PromptBuilder().completionPrompt(for: request)
            var adapter = ChatCompletionAdapter(request: request, typedText: prompt.typedText)
            var timing = Timing()
            var reply = ""
            let start = Date()
            for try await piece in backend.generate(
                system: ChatCompletionAdapter.instructions(maxWords: 6, writerName: ""), user: prompt.header + prompt.typedText, maxTokens: 22
            ) {
                reply += piece
                let output = adapter.process(cumulative: reply)
                if !output.text.isEmpty, timing.firstPiece == nil { timing.firstPiece = Date().timeIntervalSince(start) }
                timing.text += output.text
                if output.isFinished { break }
            }
            timing.text += adapter.finish().text
            timing.total = Date().timeIntervalSince(start)
            return timing
        }

        var warmTotals: [TimeInterval] = []
        for prefix in Self.prefixes {
            let cold = try await chatCompletion(prefix)
            log("chat cold", prefix, cold)
            let typed = prefix + String(cold.text.prefix(1))
            let warm = try await chatCompletion(typed)
            log("chat warm", typed, warm)
            warmTotals.append(warm.total)
        }
        let sorted = warmTotals.sorted()
        print(String(format: "[bench] chat warm median %.0f ms", sorted[sorted.count / 2] * 1000))
    }

    /// The writer's name in the header must not turn greetings into "Hi Maya," (the writer is not the
    /// addressee), while a sign-off may use it. Prints each pair, without and with a name.
    func testWriterNameStaysOutOfGreetings() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }

        let greetings = ["Hi ", "Dear ", "Hey ", "Hello ", "Good morning "]
        let signOffs = [
            "Thanks for the update. I’ll send the slides tomorrow. Best, ",
            "Thanks for the notes! I’ll send the final draft by Friday. Cheers, ",
        ]
        for prefix in greetings + signOffs {
            let plain = try await measure(backend.complete(request(prefix)))
            log("name -", prefix, plain)
            let named = try await measure(backend.complete(request(prefix, writerName: "Maya Rossi")))
            log("name +", prefix, named)
            if greetings.contains(prefix) {
                XCTAssertFalse(named.text.contains("Maya"), "The writer was greeted: \(prefix)⟨\(named.text)⟩")
            } else {
                XCTAssertTrue(named.text.contains("Maya"), "The sign-off missed the name: \(prefix)⟨\(named.text)⟩")
            }
        }
    }

    func testTypingCharacterByCharacterReusesCache() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        let sentence = "Thanks for the update. I will review the document and get back to you"
        var timings: [TimeInterval] = []
        for length in stride(from: 20, through: sentence.count, by: 1) {
            let timing = try await measure(backend.complete(request(String(sentence.prefix(length)))))
            timings.append(timing.total)
        }
        let sorted = timings.sorted()
        print(String(format: "[bench] typing %d keystrokes: median %.0f ms, p90 %.0f ms", timings.count,
                     sorted[sorted.count / 2] * 1000, sorted[sorted.count * 9 / 10] * 1000))
    }

    // MARK: Full-size prompts

    /// What a request costs in the situations of a normal day, with as much text and context as the app ever sends and
    /// the app's own thresholds. "read again" are the prompt tokens the model could not take from its cache.
    func testRealisticSituations() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        backend.thresholds = .default
        let traces = OSAllocatedUnfairLock(initialState: [CompletionTrace]())
        backend.traceSink = { trace in traces.withLock { $0.append(trace) } }

        struct Sample { var firstToken: Double; var firstPiece: Double?; var total: Double; var prompt: Int; var readAgain: Int }
        func ask(_ request: CompletionRequest) async throws -> Sample {
            traces.withLock { $0.removeAll() }
            let timing = try await measure(backend.complete(request))
            let trace = try XCTUnwrap(traces.withLock { $0.last })
            let prompt = try XCTUnwrap(trace.promptTokens)
            return Sample(firstToken: trace.firstTokenMs ?? 0, firstPiece: timing.firstPiece.map { $0 * 1000 },
                          total: timing.total * 1000, prompt: prompt, readAgain: prompt - (trace.reusedTokens ?? 0))
        }
        func report(_ name: String, _ samples: [Sample]) throws {
            func spread(_ values: [Double]) -> String {
                RequestTimings.Spread(values).map { String(format: "%.1f / %.1f", $0.median, $0.p95) } ?? "-"
            }
            let shown = samples.compactMap(\.firstPiece)
            print("[bench] \(name): n=\(samples.count), prompt \(spread(samples.map { Double($0.prompt) })) tokens, "
                  + "read again \(spread(samples.map { Double($0.readAgain) })), first token \(spread(samples.map(\.firstToken))) ms, "
                  + "first piece \(spread(shown)) ms (n=\(shown.count)), whole request \(spread(samples.map(\.total))) ms (median / p95)")
            XCTAssertFalse(samples.isEmpty)
        }

        let mail = LongField(app: "Mail", window: "Re: Autumn hike", seed: 0)
        let chat = LongField(app: "Slack", window: "#website", seed: 5)
        // Load the shaders and the cache once, so the first case is not charged for it.
        _ = try await ask(mail.request(typed: 1_400))

        // One field, key by key. The start of the visible text jumps by 256 characters every 256 keys: those are apart.
        var keys: [Sample] = [], jumps: [Sample] = []
        _ = try await ask(mail.request(typed: 1_760))
        for typed in 1_761...1_880 { keys.append(try await ask(mail.request(typed: typed))) }
        try report("next key, full-size prompt", keys)
        for index in 0..<20 {
            let edge = PromptBuilder().maxPrefixCharacters + PromptBuilder().windowStride * (1 + index % 2)
            _ = try await ask(mail.request(typed: edge - 1))
            jumps.append(try await ask(mail.request(typed: edge)))
        }
        try report("key that moves the visible text", jumps)

        var short: [Sample] = [], full: [Sample] = [], changed: [Sample] = []
        for index in 0..<20 {
            let other = LongField(app: "Mail", window: "Re: Plan \(index)", seed: index + 11)
            short.append(try await ask(other.request(typed: 24 + index)))
        }
        try report("new field, full context, first words", short)
        for index in 0..<20 {
            let other = LongField(app: "Mail", window: "Re: Plan \(index)", seed: index + 11)
            full.append(try await ask(other.request(typed: 1_500 + index)))
        }
        try report("new field, full context, long text", full)
        for index in 0..<20 {
            changed.append(try await ask(mail.request(typed: 700 + index, newLine: "Peter Lang: message number \(index), see you at the lake")))
        }
        try report("same field, changed context", changed)

        var afterRewrite: [Sample] = []
        for index in 0..<20 {
            _ = try await ask(mail.request(typed: 700 + index))
            // 40 tokens are enough to leave a rewrite in the cache, and too few to finish it.
            do {
                for try await _ in backend.generate(system: "Rewrite the user's text in a more formal tone. Reply with the rewritten text only.",
                                                    user: chat.text(300), maxTokens: 40) {}
            } catch RewriteLimitError.cutOff {}
            afterRewrite.append(try await ask(mail.request(typed: 701 + index)))
        }
        try report("first key after a Rewrite", afterRewrite)

        var alternating: [Sample] = []
        for index in 0..<20 {
            alternating.append(try await ask(mail.request(typed: 700 + index)))
            alternating.append(try await ask(chat.request(typed: 700 + index)))
        }
        try report("two fields in turn", alternating)
    }

    func testMidLineSuggestionDoesNotRepeatSuffix() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        let timing = try await measure(backend.complete(request("Can we move the ", suffix: "to Friday afternoon?")))
        log("midline", "Can we move the ", timing)
        XCTAssertFalse(timing.text.contains("Friday"))
    }

    func testCancelStopsQuickly() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        let stream = backend.generate(system: "You are a helpful writer.", user: "Write a long story about a rabbit.", maxTokens: 400)
        let start = Date()
        var pieces = 0
        do {
            for try await _ in stream {
                pieces += 1
                if pieces == 5 { backend.cancelAll() }
            }
            XCTFail("Cancelled stream should throw")
        } catch is CancellationError {}
        XCTAssertLessThan(pieces, 8)
        print(String(format: "[bench] cancel after %d pieces, %.0f ms", pieces, Date().timeIntervalSince(start) * 1000))
    }

    func testRewriteUsesChatTemplate() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        var text = ""
        for try await piece in backend.generate(
            system: "Rewrite the user's text in a more formal tone. Reply with the rewritten text only.",
            user: "hey, can't make it today, sorry. let's do tmrw?",
            maxTokens: 80
        ) { text += piece }
        print("[bench] rewrite ⟨\(text)⟩")
        XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(text.contains("<"), "Chat control tokens leaked into the output")
    }

    func testATextLongerThanTheContextIsRefusedAndCompletionsGoOn() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        func summarise(repeats: Int) async throws -> String {
            let text = String(repeating: "The weather report said it would rain all week. ", count: repeats)
            var answer = ""
            for try await piece in backend.generate(system: "Summarise in one sentence.", user: text, maxTokens: 200) { answer += piece }
            return answer
        }
        do {
            _ = try await summarise(repeats: 600)
            XCTFail("The model can't see the whole text, so it must not answer")
        } catch RewriteLimitError.tooLong {}
        let summary = try await summarise(repeats: 120)
        XCTAssertFalse(summary.isEmpty)

        // The cache now holds an unrelated long prompt; a completion must still work.
        let timing = try await measure(backend.complete(request("Thanks for your email, I will")))
        XCTAssertFalse(timing.text.isEmpty)
    }

    func testAppleIntelligenceCompletion() async throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { throw XCTSkip("Needs macOS 26") }
        if let reason = AppleIntelligence.unavailableReason { throw XCTSkip(reason) }
        let backend = AppleIntelligenceBackend()
        try await backend.prepare()
        for prefix in Self.prefixes.prefix(5) {
            let timing = try await measure(backend.complete(request(prefix)))
            log("apple", prefix, timing)
            XCTAssertLessThanOrEqual(timing.text.split(whereSeparator: \.isWhitespace).count, 6)
            XCTAssertFalse(timing.text.contains("\n"))
        }
        #else
        throw XCTSkip("FoundationModels is not in this SDK")
        #endif
    }
}

/// A made-up field with a full screen of context above it and a long text in it. `seed` turns the sentences, so two
/// fields share no more than their first line.
private struct LongField {
    let app: String
    let window: String
    let seed: Int

    private static let sentences = [
        "The autumn hike is planned for the last weekend of the month, and we start at the lake in the morning.",
        "I can drive and still have three free seats in my car, so please tell me where I should pick you up.",
        "The mountain hut serves soup and sandwiches, but they only take cash and close at four in the afternoon.",
        "Please remember good shoes, because the last part before the hut is steep and can be slippery after rain.",
        "The new version of the website goes online on Thursday once the last two pages have been checked.",
        "Could you look at the numbers for the third quarter and send me a short summary before the meeting?",
        "The landlord wants to repair the heating next week and needs somebody at home between nine and eleven.",
        "We moved the training to the big room, since more people signed up than we expected at the beginning.",
        "Thank you for the photos, my parents loved them and want to print a few for the living room wall.",
        "The supplier confirmed the delivery for Monday, but two of the boxes will arrive a few days later.",
        "If the weather stays like this we should rather take the train and walk the short way through the forest.",
        "I have written down the open questions and would like to go through them together tomorrow morning.",
        "My sister recommends the small restaurant behind the station, where you usually get a table without booking.",
    ]

    private func sentence(_ index: Int) -> String {
        let all = Self.sentences
        // A stride that shares no factor with the 13 sentences, so every seed gives another order.
        return all[(seed * 3 + index * (1 + seed % 12)) % all.count]
    }

    /// The first `count` characters of the field's text.
    func text(_ count: Int) -> String {
        var text = ""
        var index = 20
        while text.count < count {
            text += (text.isEmpty ? "" : " ") + sentence(index)
            index += 1
        }
        return String(text.prefix(count))
    }

    /// `newLine`: a message that just came in, the line nearest to the field.
    func request(typed count: Int, newLine: String? = nil) -> CompletionRequest {
        // Other words than the field's own text: the prompt leaves out screen lines that repeat it.
        var lines = (0..<40).map { "\(["Helen", "Peter", "Maya", "Jonas"][($0 + seed) % 4]) wrote at \(8 + $0 % 12):\(10 + ($0 * 7 + seed) % 50): note \($0 * 13 + seed) about \(sentence($0).split(separator: " ").suffix(5).joined(separator: " "))" }
        if let newLine { lines.append(newLine) }
        let context = ContextAssembler.assemble(appName: app, windowTitle: window, pageHost: nil, visibleText: VisibleText(above: lines))
        let vocabulary = (0..<32).map { "Project\(Character(UnicodeScalar(65 + $0 % 26)!))\($0)" }
        return CompletionRequest(prefix: text(count), suffix: "", context: context, vocabulary: vocabulary, language: .english,
                                 maxWords: 6, appName: app, writerName: "Alex")
    }
}
