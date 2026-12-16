import XCTest
@testable import Tabbit

/// A backend that replays scripted pieces and records what it was asked.
private final class ScriptedRewriteBackend: CompletionBackend {
    struct Call {
        var system: String
        var user: String
        var maxTokens: Int
    }

    let kind: ProviderKind = .llama
    var isReady = true
    var pieces: [String] = []
    var failure: Error?
    private(set) var calls: [Call] = []

    func prepare() async throws {}

    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        calls.append(Call(system: system, user: user, maxTokens: maxTokens))
        let pieces = pieces
        let failure = failure
        return AsyncThrowingStream { continuation in
            for piece in pieces { continuation.yield(piece) }
            continuation.finish(throwing: failure)
        }
    }

    func cancelAll() {}
    func unload() {}
}

private struct ModelCrashed: LocalizedError {
    var errorDescription: String? { "The model stopped unexpectedly." }
}

@MainActor
final class RewriteSessionTests: XCTestCase {
    private let original = "hey can u send the q3 numbers"

    private func makeSession(_ backend: ScriptedRewriteBackend?, source: WritingLanguage? = nil, last: WritingLanguage? = nil,
                             swiss: Bool = false,
                             remember: @escaping @MainActor (WritingLanguage) -> Void = { _ in }) -> RewriteSession {
        RewriteSession(originalText: original, sourceAppName: "Mail", backend: { backend }, writerName: "",
                       sourceLanguage: source, lastLanguage: last, swissSpelling: swiss, rememberLanguage: remember)
    }

    private func waitUntilSettled(_ session: RewriteSession, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where session.isStreaming {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(session.isStreaming, "Generation did not finish", file: file, line: line)
    }

    func testChoosingAToneStreamsACleanedResult() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Here is the rewritten text:\n", "\"Could you send", " the Q3 numbers?\"", "\n"]
        let session = makeSession(backend)

        session.choose(.professional)
        XCTAssertEqual(session.phase, .streaming(""))
        await waitUntilSettled(session)

        XCTAssertEqual(session.phase, .done("Could you send the Q3 numbers?"))
        XCTAssertEqual(session.result, "Could you send the Q3 numbers?")
        XCTAssertEqual(session.activeTone, .professional)
        let call = backend.calls.first
        XCTAssertEqual(call?.system, RewritePrompts.system(for: RewriteInstruction(tone: .professional, custom: nil)!, writerName: ""))
        XCTAssertEqual(call?.user, RewritePrompts.user(text: original))
        XCTAssertEqual(call?.maxTokens, RewritePrompts.maxTokens(forOriginal: original, instruction: RewriteInstruction(tone: .professional, custom: nil)!))
    }

    func testToneUsesTheInstructionFieldOnTop() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Send the Q3 numbers."]
        let session = makeSession(backend)
        session.customInstruction = "no greeting"

        session.choose(.shorter)
        await waitUntilSettled(session)

        XCTAssertEqual(session.lastInstruction, RewriteInstruction(tone: .shorter, custom: "no greeting"))
        XCTAssertTrue(backend.calls.first?.system.contains("no greeting") ?? false)
    }

    func testSubmittingTheFieldRunsItAlone() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Schick mir bitte die Q3-Zahlen."]
        let session = makeSession(backend)

        session.submitCustomInstruction()
        XCTAssertEqual(session.phase, .choosing, "An empty field does nothing")
        XCTAssertTrue(backend.calls.isEmpty)

        session.customInstruction = "translate to German"
        session.submitCustomInstruction()
        await waitUntilSettled(session)

        XCTAssertEqual(session.lastInstruction, RewriteInstruction(tone: nil, custom: "translate to German"))
        XCTAssertEqual(session.result, "Schick mir bitte die Q3-Zahlen.")
    }

    func testRetryRunsTheSameInstructionAgain() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["First."]
        let session = makeSession(backend)
        session.choose(.casual)
        await waitUntilSettled(session)

        backend.pieces = ["Second."]
        session.retry()
        await waitUntilSettled(session)

        XCTAssertEqual(backend.calls.count, 2)
        XCTAssertEqual(backend.calls[0].system, backend.calls[1].system)
        XCTAssertEqual(session.result, "Second.")
    }

    func testBackendErrorsBecomeAFailedPhase() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Could you"]
        backend.failure = ModelCrashed()
        let session = makeSession(backend)

        session.choose(.friendly)
        await waitUntilSettled(session)

        guard case .failed(let message) = session.phase else {
            return XCTFail("Expected a failure, got \(session.phase)")
        }
        XCTAssertTrue(message.contains("The model stopped unexpectedly."))
        XCTAssertNil(session.result)
    }

    func testEmptyOutputIsAFailure() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["  \n", "\"\""]
        let session = makeSession(backend)

        session.choose(.simplify)
        await waitUntilSettled(session)

        guard case .failed = session.phase else { return XCTFail("Expected a failure, got \(session.phase)") }
    }

    func testMissingModelFailsWithoutCallingTheBackend() {
        let unready = ScriptedRewriteBackend()
        unready.isReady = false
        for backend in [nil, unready] {
            let session = makeSession(backend)
            session.choose(.professional)
            guard case .failed(let message) = session.phase else { return XCTFail("Expected a failure") }
            XCTAssertTrue(message.contains("Settings › Models"))
        }
        XCTAssertTrue(unready.calls.isEmpty)
    }

    func testTypingOutsideTheFieldStartsAnInstruction() {
        let session = makeSession(ScriptedRewriteBackend())
        session.typeIntoInstruction("m")
        session.typeIntoInstruction("o")
        XCTAssertEqual(session.customInstruction, "mo")
        XCTAssertEqual(session.instructionFocusRequest, 2)
    }
}

extension RewriteSessionTests {
    func testTheWritersNameGoesIntoTheSystemPrompt() async throws {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Could you send the Q3 numbers? Best, Maya"]
        let session = RewriteSession(originalText: original, sourceAppName: "Mail", backend: { backend },
                                     writerName: "Maya")
        session.choose(.professional)
        await waitUntilSettled(session)
        let system = try XCTUnwrap(backend.calls.first?.system)
        XCTAssertTrue(system.contains("The user's name is Maya."))
        XCTAssertFalse(system.contains("never sign"), "the rule never tells the model to re-sign other people's text")
    }
}

// MARK: - Translate

extension RewriteSessionTests {
    func testChoosingALanguageSendsTheTranslationPrompt() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Hier ist die Übersetzung:\n", "Kannst du die Q3-Zahlen schicken?"]
        let session = makeSession(backend, source: .english)

        session.translate(into: .german)
        XCTAssertEqual(session.phase, .streaming(""))
        await waitUntilSettled(session)

        let instruction = RewriteInstruction(translation: .german, custom: nil)
        let call = backend.calls.first
        XCTAssertEqual(call?.system, RewritePrompts.system(for: instruction, writerName: ""))
        XCTAssertEqual(call?.user, RewritePrompts.user(text: original, instruction: instruction))
        XCTAssertEqual(call?.maxTokens, RewritePrompts.maxTokens(forOriginal: original, instruction: instruction))
        XCTAssertEqual(session.result, "Kannst du die Q3-Zahlen schicken?")
        XCTAssertEqual(session.activeLanguage, .german)
        XCTAssertNil(session.activeTone)
        XCTAssertEqual(session.lastInstruction?.label, "Deutsch")
    }

    func testGermanTranslationFollowsSwissSpelling() async throws {
        let swiss = ScriptedRewriteBackend()
        swiss.pieces = ["Grüße aus der ", "Straße"]
        let swissSession = makeSession(swiss, swiss: true)
        swissSession.translate(into: .german)
        await waitUntilSettled(swissSession)
        XCTAssertEqual(swissSession.result, "Grüsse aus der Strasse")
        XCTAssertTrue(try XCTUnwrap(swiss.calls.first?.system).contains(WritingLanguage.swissSpellingLine))

        let standard = ScriptedRewriteBackend()
        standard.pieces = ["Grüße aus der ", "Straße"]
        let standardSession = makeSession(standard, swiss: false)
        standardSession.translate(into: .german)
        await waitUntilSettled(standardSession)
        XCTAssertEqual(standardSession.result, "Grüße aus der Straße")
        XCTAssertFalse(try XCTUnwrap(standard.calls.first?.system).contains(WritingLanguage.swissSpellingLine))

        let french = ScriptedRewriteBackend()
        french.pieces = ["Grüße aus der ", "Straße"]
        let frenchSession = makeSession(french, swiss: true)
        frenchSession.translate(into: .french)
        await waitUntilSettled(frenchSession)
        XCTAssertEqual(frenchSession.result, "Grüße aus der Straße", "names in other languages are left alone")
        XCTAssertFalse(try XCTUnwrap(french.calls.first?.system).contains(WritingLanguage.swissSpellingLine))
    }

    func testTranslationUsesTheInstructionFieldOnTop() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Können Sie die Q3-Zahlen schicken?"]
        let session = makeSession(backend)
        session.customInstruction = "use Sie"

        session.translate(into: .german)
        await waitUntilSettled(session)

        XCTAssertEqual(session.lastInstruction, RewriteInstruction(translation: .german, custom: "use Sie"))
        XCTAssertTrue(backend.calls.first?.system.contains("use Sie") ?? false)
        XCTAssertEqual(session.lastInstruction?.label, "Deutsch + your note")
    }

    func testChoosingALanguageRemembersItButKeepsTheChipOrder() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Puoi mandarmi i numeri del Q3?"]
        var remembered: [WritingLanguage] = []
        let session = makeSession(backend, source: .english, last: .french, remember: { remembered.append($0) })
        XCTAssertEqual(session.offeredLanguages, [.french, .german, .italian, .spanish])

        session.translate(into: .italian)
        await waitUntilSettled(session)

        XCTAssertEqual(remembered, [.italian])
        XCTAssertEqual(session.offeredLanguages, [.french, .german, .italian, .spanish], "the chips never move while the panel is open")
    }

    func testTheLanguageRowTogglesAndStaysAfterChoosing() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Bonjour."]
        let session = makeSession(backend)
        XCTAssertFalse(session.isPickingLanguage)
        session.toggleLanguages()
        XCTAssertTrue(session.isPickingLanguage)
        session.translate(into: .french)
        await waitUntilSettled(session)
        XCTAssertTrue(session.isPickingLanguage, "another language is one key away")
        session.toggleLanguages()
        XCTAssertFalse(session.isPickingLanguage)
        XCTAssertEqual(session.activeLanguage, .french, "the result stays a translation while the tones show")
    }

    func testRetryRepeatsTheTranslation() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Hola."]
        let session = makeSession(backend)
        session.translate(into: .spanish)
        await waitUntilSettled(session)

        backend.pieces = ["¡Hola!"]
        session.retry()
        await waitUntilSettled(session)

        XCTAssertEqual(backend.calls.count, 2)
        XCTAssertEqual(backend.calls[0].system, backend.calls[1].system)
        XCTAssertEqual(backend.calls[0].user, backend.calls[1].user)
        XCTAssertEqual(session.result, "¡Hola!")
    }

    func testAFailedTranslationSaysTranslate() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Bonjour"]
        backend.failure = ModelCrashed()
        let session = makeSession(backend)
        session.translate(into: .french)
        await waitUntilSettled(session)

        guard case .failed(let message) = session.phase else { return XCTFail("Expected a failure, got \(session.phase)") }
        XCTAssertEqual(message, "Couldn’t translate this time. The model stopped unexpectedly.")

        session.choose(.friendly)
        await waitUntilSettled(session)
        guard case .failed(let rewriteMessage) = session.phase else { return XCTFail("Expected a failure, got \(session.phase)") }
        XCTAssertEqual(rewriteMessage, "Couldn’t rewrite this time. The model stopped unexpectedly.")
    }

    func testEmptyTranslationAsksForAnotherLanguage() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["  "]
        let session = makeSession(backend)
        session.translate(into: .italian)
        await waitUntilSettled(session)

        guard case .failed(let message) = session.phase else { return XCTFail("Expected a failure, got \(session.phase)") }
        XCTAssertTrue(message.contains("pick another language"), message)
    }
}
