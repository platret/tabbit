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

    private func makeSession(_ backend: ScriptedRewriteBackend?) -> RewriteSession {
        RewriteSession(originalText: original, sourceAppName: "Mail", backend: { backend }, writerName: "")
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
