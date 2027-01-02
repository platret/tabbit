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

    func testWaitsForAModelThatIsStillLoading() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Could you send the Q3 numbers?"]
        let session = RewriteSession(originalText: original, sourceAppName: nil, backend: { nil }, loadBackend: {
            try await Task.sleep(for: .milliseconds(20))
            return backend
        }, writerName: "")
        session.choose(.tone(.professional))
        XCTAssertEqual(session.phase, .streaming(""))
        await waitUntilSettled(session)
        XCTAssertEqual(session.phase, .done("Could you send the Q3 numbers?"))
    }

    func testSaysWhyTheModelCouldNotLoad() async {
        let session = RewriteSession(originalText: original, sourceAppName: nil, backend: { nil },
                                     loadBackend: { throw ModelCrashed() }, writerName: "")
        session.choose(.tone(.professional))
        await waitUntilSettled(session)
        XCTAssertEqual(session.phase, .failed("Couldn’t rewrite this time. The model stopped unexpectedly."))
    }

    func testChoosingAToneStreamsACleanedResult() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Here is the rewritten text:\n", "\"Could you send", " the Q3 numbers?\"", "\n"]
        let session = makeSession(backend)

        session.choose(.tone(.professional))
        XCTAssertEqual(session.phase, .streaming(""))
        await waitUntilSettled(session)

        XCTAssertEqual(session.phase, .done("Could you send the Q3 numbers?"))
        XCTAssertEqual(session.result, "Could you send the Q3 numbers?")
        XCTAssertEqual(session.activePreset, .tone(.professional))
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

        session.choose(.tone(.shorter))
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
        session.choose(.tone(.casual))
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

        session.choose(.tone(.friendly))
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

        session.choose(.tone(.simplify))
        await waitUntilSettled(session)

        guard case .failed = session.phase else { return XCTFail("Expected a failure, got \(session.phase)") }
    }

    func testMissingModelFailsWithoutCallingTheBackend() {
        let unready = ScriptedRewriteBackend()
        unready.isReady = false
        for backend in [nil, unready] {
            let session = makeSession(backend)
            session.choose(.tone(.professional))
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
        session.choose(.tone(.professional))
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
        XCTAssertEqual(session.activePreset, .translate)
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

    func testAGermanRewriteFollowsSwissSpellingUnlessTheTextHasAnEszett() async throws {
        func rewritten(_ original: String, swiss: Bool) throws -> String {
            let instruction = try XCTUnwrap(RewriteInstruction(tone: .longer, custom: nil))
            return instruction.respelled("Alles ist ordnungsgemäß.", original: original, swiss: swiss, british: false)
        }
        XCTAssertEqual(try rewritten("Alles ist gross.", swiss: true), "Alles ist ordnungsgemäss.")
        XCTAssertEqual(try rewritten("Alles ist gut.", swiss: true), "Alles ist ordnungsgemäss.")
        XCTAssertEqual(try rewritten("Alles ist groß.", swiss: true), "Alles ist ordnungsgemäß.", "written for a German reader")
        XCTAssertEqual(try rewritten("Alles ist gross.", swiss: false), "Alles ist ordnungsgemäß.")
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

        session.choose(.tone(.friendly))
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

// MARK: - Presets

extension RewriteSessionTests {
    private func makeSession(_ backend: ScriptedRewriteBackend, store: PresetStore) -> RewriteSession {
        RewriteSession(originalText: original, sourceAppName: "Mail", backend: { backend }, writerName: "",
                       savedPresets: { store.list }, savePresets: { store.list = $0 })
    }

    @MainActor
    private final class PresetStore {
        var list: [RewritePreset]
        init(_ list: [RewritePreset] = RewritePreset.defaults) { self.list = list }
    }

    func testRunningACustomPresetAndTryingAgain() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["Roses are red."]
        let preset = RewritePreset(id: .custom(UUID()), ownName: "Poem", ownPrompt: "Make it rhyme.")
        let store = PresetStore([preset] + RewritePreset.defaults)
        let session = makeSession(backend, store: store)

        session.choose(preset.id)
        await waitUntilSettled(session)
        XCTAssertEqual(session.result, "Roses are red.")
        XCTAssertEqual(session.activePreset, preset.id)
        XCTAssertEqual(session.lastInstruction?.label, "Poem")
        XCTAssertTrue(backend.calls.first?.system.hasSuffix("Task: Make it rhyme.") ?? false)

        session.retry()
        await waitUntilSettled(session)
        XCTAssertEqual(backend.calls.count, 2)
        XCTAssertEqual(backend.calls[0].system, backend.calls[1].system)
        XCTAssertEqual(backend.calls[0].maxTokens, backend.calls[1].maxTokens)
    }

    func testThePanelKeepsThePresetsItOpenedWith() {
        let store = PresetStore(RewritePresetEditing.settingHidden(true, for: .tone(.casual), in: RewritePreset.defaults))
        let backend = ScriptedRewriteBackend()
        let session = makeSession(backend, store: store)
        XCTAssertFalse(session.presets.contains { $0.id == .tone(.casual) }, "hidden presets do not show")
        let shown = session.presets
        store.list = []
        XCTAssertEqual(session.presets, shown)

        session.choose(.tone(.casual))
        XCTAssertTrue(backend.calls.isEmpty, "a preset that does not show cannot run")
        session.choose(.translate)
        XCTAssertTrue(session.isPickingLanguage)
    }

    func testSavingTheInstructionAsAPreset() {
        let store = PresetStore()
        let session = makeSession(ScriptedRewriteBackend(), store: store)
        XCTAssertFalse(session.canSaveAsPreset, "nothing to save yet")
        session.startNamingPreset()
        XCTAssertFalse(session.isNamingPreset)

        session.customInstruction = " Make it rhyme. "
        XCTAssertTrue(session.canSaveAsPreset)
        session.startNamingPreset()
        XCTAssertNil(session.presetProblem, "an empty name is not a mistake yet")
        session.saveAsPreset()
        XCTAssertEqual(session.presetProblem, .emptyName)
        session.presetName = "casual"
        XCTAssertEqual(session.presetProblem, .nameTaken("Casual"))
        session.saveAsPreset()
        XCTAssertEqual(store.list, RewritePreset.defaults)

        session.presetName = "Poem"
        session.saveAsPreset()
        XCTAssertFalse(session.isNamingPreset)
        XCTAssertTrue(session.showsPresetSaved)
        XCTAssertEqual(store.list.last?.name, "Poem")
        XCTAssertEqual(store.list.last?.prompt, "Make it rhyme.")
        XCTAssertFalse(store.list.contains { $0.prompt.contains(original) || $0.name.contains(original) }, "the selection is never stored")
        XCTAssertEqual(session.presets, RewritePreset.defaults, "it shows the next time the panel opens")
        XCTAssertEqual(session.customInstruction, " Make it rhyme. ", "the instruction stays")
    }

    func testCancellingTheNamingStoresNothing() {
        let store = PresetStore()
        let session = makeSession(ScriptedRewriteBackend(), store: store)
        session.customInstruction = "Make it rhyme."
        session.startNamingPreset()
        session.presetName = "Poem"
        session.cancelNamingPreset()
        XCTAssertFalse(session.isNamingPreset)
        XCTAssertFalse(session.showsPresetSaved)
        XCTAssertEqual(store.list, RewritePreset.defaults)
        session.startNamingPreset()
        XCTAssertEqual(session.presetName, "", "naming starts over")
    }

    func testAFullListSaysSoRightAway() {
        let store = PresetStore(RewritePreset.defaults + (1...20).map {
            RewritePreset(id: .custom(UUID()), ownName: "P\($0)", ownPrompt: "x")
        })
        let session = makeSession(ScriptedRewriteBackend(), store: store)
        session.customInstruction = "Make it rhyme."
        session.startNamingPreset()
        XCTAssertEqual(session.presetProblem, .tooMany)
    }

    // MARK: Changes

    private func finished(_ result: String, showChanges: Bool = true, instruction: RewriteInstruction? = RewriteInstruction(tone: .casual, custom: nil),
                          remember: @escaping @MainActor (Bool) -> Void = { _ in }) -> RewriteSession {
        RewriteSession(originalText: "please send the q3 numbers today", sourceAppName: "Mail", backend: { nil }, writerName: "",
                       showChanges: showChanges, rememberShowChanges: remember, phase: .done(result), lastInstruction: instruction)
    }

    func testTheChangesShowOnceTheRewriteIsFinished() async {
        let backend = ScriptedRewriteBackend()
        backend.pieces = ["hey can you send", " the q3 numbers"]
        let session = makeSession(backend)
        session.choose(.tone(.fixGrammar))
        XCTAssertNil(session.changes)
        XCTAssertFalse(session.showsChanges)
        await waitUntilSettled(session)
        XCTAssertTrue(session.showsChanges)
        XCTAssertEqual(session.result, "hey can you send the q3 numbers", "the result itself carries no marks")

        session.retry()
        XCTAssertNil(session.changes, "a new run starts plain")
        await waitUntilSettled(session)
        XCTAssertTrue(session.showsChanges)
    }

    func testTheChangesSwitchIsRemembered() {
        var remembered: [Bool] = []
        let session = finished("please send the Q3 numbers today", remember: { remembered.append($0) })
        session.showsChanges.toggle()
        XCTAssertFalse(session.showsChanges)
        session.showsChanges.toggle()
        XCTAssertTrue(session.showsChanges)
        XCTAssertEqual(remembered, [false, true])
        XCTAssertFalse(finished("please send the Q3 numbers today", showChanges: false).showsChanges)
    }

    func testAMostlyNewRewriteStartsPlainAndLeavesThePreferenceAlone() {
        var remembered: [Bool] = []
        let session = finished("Could I have last quarter's figures?", remember: { remembered.append($0) })
        XCTAssertTrue(session.canShowChanges)
        XCTAssertFalse(session.showsChanges)
        session.showsChanges = true
        XCTAssertTrue(session.showsChanges)
        session.showsChanges = false
        XCTAssertEqual(remembered, [])
    }

    func testNothingToSwitchForATranslationOrAnUnchangedText() {
        let translation = finished("bitte schick mir heute die Zahlen", instruction: RewriteInstruction(translation: .german, custom: nil))
        XCTAssertNil(translation.changes)
        XCTAssertFalse(translation.canShowChanges)
        let unchanged = finished("please send the q3 numbers today")
        XCTAssertNotNil(unchanged.changes)
        XCTAssertFalse(unchanged.canShowChanges)
        XCTAssertFalse(unchanged.showsChanges)
    }
}
