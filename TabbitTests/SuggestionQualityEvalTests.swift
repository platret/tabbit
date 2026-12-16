import AppKit
import NaturalLanguage
import os
import XCTest
@testable import Tabbit

/// Opt-in quality evaluation of the suggestions the real model produces, through the real suggestion path:
/// `CompletionEngine` (gate, cleaner, Swiss spelling, language detection, context header) on top of
/// `LlamaBackend` (prompt, token healing, `ContinuationFilter`). Only the field, the keyboard and the overlay
/// are pretend. Each case in `Fixtures/quality-eval.json` is a made-up typing situation; the engine sees its last
/// keystroke, and whatever it shows at the caret is recorded and scored with the automatic checks in
/// `QualityChecks`. Skipped unless `TABBIT_QUALITY_EVAL=1`.
///
/// Through xcodebuild every variable needs the `TEST_RUNNER_` prefix:
///
///     TEST_RUNNER_TABBIT_QUALITY_EVAL=1 TEST_RUNNER_TABBIT_QUALITY_EVAL_OUT=/path/result.json \
///     xcodebuild -project Tabbit.xcodeproj -scheme Tabbit -derivedDataPath <dir> \
///       -destination 'platform=macOS,arch=arm64' -only-testing:TabbitTests/SuggestionQualityEvalTests test
///
/// - `TABBIT_QUALITY_EVAL_OUT`: where the result JSON goes (default `$TMPDIR/tabbit-quality-eval.json`).
/// - `TABBIT_QUALITY_EVAL_FIXTURE`: another case file.
/// - `TABBIT_QUALITY_EVAL_ONLY`: comma-separated case ids or id prefixes (`de-,midword-03`).
/// - `TABBIT_QUALITY_EVAL_MODEL`: another GGUF (default: the model Tabbit downloads).
/// - `TABBIT_QUALITY_EVAL_LABEL`: a note stored in the result ("baseline", "shorter prompt", …).
/// - `TABBIT_QUALITY_EVAL_SHADOW=1`: shadow run. The backend lets everything through (`Thresholds.permissive`, up
///   to 8 words) and every completion's tokens and scores are stored in the result, so `testPolicySweep` can tune the
///   thresholds offline without the model.
///
/// `testPolicySweep` (`TABBIT_QUALITY_SWEEP=1`, no model needed) replays a shadow result through the real
/// `ContinuationFilter` and `SuggestionPolicy` with many threshold settings and writes a CSV:
/// - `TABBIT_QUALITY_SWEEP_IN`: the shadow result JSON; `TABBIT_QUALITY_SWEEP_BASELINE`: the baseline result JSON;
/// - `TABBIT_QUALITY_SWEEP_JUDGMENTS`: the human verdicts of the baseline; `TABBIT_QUALITY_SWEEP_OUT`: CSV path.
/// - `TABBIT_QUALITY_SWEEP_CANDIDATES`: named settings to compare and start the search from
///   (`label:midWord=0.5,nextWord=0.85;label2:…`); `TABBIT_QUALITY_SWEEP_SEARCH=0` compares them without searching;
/// - `TABBIT_QUALITY_SWEEP_MIN_RIGHT`, `_MAX_JUNK`, `_MIN_GOOD`, `_MIN_MIDWORD`: the search's constraints;
/// - `TABBIT_QUALITY_SWEEP_VERBOSE`: the end of a prefix whose replay is printed piece by piece.
@MainActor
final class SuggestionQualityEvalTests: XCTestCase {
    private static let environment = ProcessInfo.processInfo.environment
    /// The production settings this evaluation assumes: Alex's name is set, everything else is the default.
    private static let writerName = "Alex"

    func testSuggestionQuality() async throws {
        try XCTSkipUnless(Self.environment["TABBIT_QUALITY_EVAL"] == "1", "Set TABBIT_QUALITY_EVAL=1 to run")
        let modelURL = Self.environment["TABBIT_QUALITY_EVAL_MODEL"].map { URL(fileURLWithPath: $0) }
            ?? ModelStore.defaultModelsFolder.appendingPathComponent("gemma-4-E2B-it-Q4_K_M.gguf")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: modelURL.path), "Model file not on this Mac")

        let (cases, replays) = try Self.loadFixture()
        let llama = LlamaBackend(modelURL: modelURL)
        let shadow = Self.environment["TABBIT_QUALITY_EVAL_SHADOW"] == "1"
        let traces = TraceStore()
        if shadow {
            llama.thresholds = .permissive
            llama.traceSink = { traces.add($0) }
        }
        let wordCap: Int? = shadow ? 8 : nil
        let loadStart = Date()
        try await llama.prepare()
        let loadSeconds = Date().timeIntervalSince(loadStart)
        defer { llama.unload() }
        let backend = RecordingBackend(inner: llama)

        // Warm the GPU once so the first case is not charged for it.
        for try await _ in llama.complete(CompletionRequest(prefix: "Thanks for your email, I will", suffix: "", context: nil,
                                                             vocabulary: [], maxWords: 6, appName: "Mail",
                                                             writerName: Self.writerName)) {}

        var results: [CaseResult] = []
        var settings: EvalSettings?
        for evalCase in cases {
            let run = EngineRun(evalCase: evalCase, backend: backend, writerName: Self.writerName, wordCap: wordCap)
            settings = settings ?? run.settings
            var result = await run.perform()
            if shadow { result.attachTrace(traces.take(prefix: result.traceRequest?.prefix)) }
            results.append(result)
            let shown = result.shown.isEmpty ? "∅" : result.shown
            print("[quality] \(result.id) \(result.flags.isEmpty ? "" : "[\(result.flags.joined(separator: ","))] ")"
                  + "\(evalCase.prefix.suffix(50).replacingOccurrences(of: "\n", with: "⏎"))⟨\(shown)⟩")
        }

        // Typing replays: every keystroke of a real text, compared with what was typed next.
        var steps: [ReplayStep] = []
        if Self.environment["TABBIT_QUALITY_EVAL_REPLAY"] != "0" {
            for replay in replays {
                let text = replay.text
                for position in 2..<text.count {
                    let typed = String(text.prefix(position))
                    let stepCase = EvalCase(id: "\(replay.id)@\(position)", category: "replay", app: replay.app,
                                            bundleID: replay.bundleID, host: replay.host, window: replay.window,
                                            prefix: typed, lang: replay.lang, expect: "either")
                    var result = await EngineRun(evalCase: stepCase, backend: backend, writerName: Self.writerName,
                                                 settleAfter: .milliseconds(30), wordCap: wordCap).perform()
                    if shadow { result.attachTrace(traces.take(prefix: result.traceRequest?.prefix)) }
                    steps.append(ReplayStep(replay: replay.id, position: position, result: result,
                                            actual: String(text.dropFirst(position))))
                }
                let shown = steps.filter { $0.replay == replay.id && !$0.shown.isEmpty }
                let right = shown.filter(\.firstWordCorrect).count
                print("[quality] replay \(replay.id): \(shown.count) shown of \(text.count - 2) keystrokes, first word right \(right)")
            }
        }

        let report = EvalReport(
            label: Self.environment["TABBIT_QUALITY_EVAL_LABEL"] ?? "",
            date: ISO8601DateFormatter().string(from: Date()),
            model: modelURL.lastPathComponent,
            modelLoadSeconds: loadSeconds,
            settings: settings ?? EvalSettings(maxWords: 6, swissSpelling: false, writerName: Self.writerName, fixTypos: false),
            checks: QualityChecks.descriptions,
            cases: results,
            replay: steps
        )
        let outURL = URL(fileURLWithPath: Self.environment["TABBIT_QUALITY_EVAL_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("tabbit-quality-eval.json"))
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(to: outURL)

        let shownCount = results.filter { !$0.shown.isEmpty }.count
        let clean = results.filter { !$0.shown.isEmpty && !$0.hasBadFlag }.count
        print("[quality] \(results.count) cases, \(shownCount) shown, \(clean) shown without a bad flag → \(outURL.path)")
    }

    /// Tunes `SuggestionPolicy.Thresholds` offline on a shadow run; see `PolicySweep`. No model needed.
    func testPolicySweep() throws {
        try XCTSkipUnless(Self.environment["TABBIT_QUALITY_SWEEP"] == "1", "Set TABBIT_QUALITY_SWEEP=1 to run")
        try PolicySweep.run(environment: Self.environment)
    }

    private static func loadFixture() throws -> ([EvalCase], [ReplayText]) {
        let url = environment["TABBIT_QUALITY_EVAL_FIXTURE"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/quality-eval.json")
        let fixture = try JSONDecoder().decode(EvalFixture.self, from: Data(contentsOf: url))
        var cases = fixture.cases
        var replays = fixture.replays ?? []
        if let only = environment["TABBIT_QUALITY_EVAL_ONLY"], !only.isEmpty {
            let wanted = only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            func isWanted(_ id: String) -> Bool { wanted.contains { id == $0 || id.hasPrefix($0) } }
            cases = cases.filter { isWanted($0.id) }
            replays = replays.filter { isWanted($0.id) }
        }
        return (cases, replays)
    }
}

// MARK: - Cases and results

private struct EvalFixture: Decodable {
    var cases: [EvalCase]
    var replays: [ReplayText]?
}

/// A whole text, typed character by character.
struct ReplayText: Decodable {
    var id: String
    var app: String
    var bundleID: String
    var host: String?
    var window: String?
    var lang: String
    var text: String
}

/// One keystroke of a replay: what was shown, and how it compares with what the writer typed next.
struct ReplayStep: Encodable {
    var replay: String
    var position: Int
    /// The last characters typed so far.
    var typedTail: String
    var shown: String
    var words: Int
    /// What the writer actually typed next (first 80 characters).
    var actual: String
    /// The first word of the suggestion (punctuation aside) is what was typed next.
    var firstWordCorrect: Bool
    /// The whole suggestion is what was typed next.
    var fullMatch: Bool
    /// Characters at the start of the suggestion that match what was typed next.
    var matchedCharacters: Int
    var msToShown: Double?
    var msBackendTotal: Double?
    var flags: [String]
    var traceRequest: TracedRequest?
    var trace: CompletionTrace?

    init(replay: String, position: Int, result: CaseResult, actual: String) {
        traceRequest = result.traceRequest
        trace = result.trace
        self.replay = replay
        self.position = position
        typedTail = String(result.prefix.suffix(40))
        shown = result.shown
        words = result.words
        self.actual = String(actual.prefix(80))
        msToShown = result.msToShown
        msBackendTotal = result.msBackendTotal
        flags = result.flags
        let fold: (String) -> String = { $0.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") }
        let shownFolded = fold(shown), actualFolded = fold(actual)
        matchedCharacters = zip(shownFolded, actualFolded).prefix { $0 == $1 }.count
        fullMatch = !shown.isEmpty && actualFolded.hasPrefix(shownFolded)
        let chunk = fold(String(WordChunker.nextChunk(of: shown)))
        var word = chunk
        while let last = word.last, !(last.isLetter || last.isNumber) { word.removeLast() }
        firstWordCorrect = !shown.isEmpty && actualFolded.hasPrefix(word.isEmpty ? chunk : word)
    }
}

struct EvalCase: Decodable {
    var id: String
    var category: String
    var app: String
    var bundleID: String
    var host: String?
    var window: String?
    /// Text visible around the field (the on-screen or page context Tabbit reads), above and below it.
    var above: [String]? = nil
    var below: [String]? = nil
    var prefix: String
    var suffix: String? = nil
    /// The language being written: "en", "de", "fr", …
    var lang: String
    /// "continue" (a suggestion is wanted), "empty" (nothing should be shown), "either".
    var expect: String
    /// What a good suggestion would look like, for the human judgment.
    var good: String? = nil
}

struct EvalSettings: Encodable {
    var maxWords: Int
    var swissSpelling: Bool
    var writerName: String
    var fixTypos: Bool
}

struct CaseResult: Encodable {
    var id: String
    var category: String
    var app: String
    var lang: String
    var expect: String
    var good: String
    var prefix: String
    var suffix: String
    var hasContext: Bool
    /// The text shown at the caret after every filter ("" when nothing was shown).
    var shown: String
    var words: Int
    /// What the backend streamed (after `ContinuationFilter`, before `CompletionCleaner`).
    var backendText: String
    /// Whether the engine asked the model at all; `gate` says why not.
    var requested: Bool
    var gate: String?
    /// The language the engine put in the prompt (nil: not detected or English-by-default).
    var detectedLanguage: String?
    /// From the keystroke to the first text at the caret.
    var msToShown: Double?
    /// Backend: from the request to its first piece, and to its end.
    var msFirstPiece: Double?
    var msBackendTotal: Double?
    var flags: [String]
    /// Shadow runs: the request the backend got and what it generated, token by token.
    var traceRequest: TracedRequest? = nil
    var trace: CompletionTrace? = nil

    var hasBadFlag: Bool { flags.contains { QualityChecks.badFlags.contains(QualityChecks.flagName($0)) } }

    mutating func attachTrace(_ trace: CompletionTrace?) {
        self.trace = trace
        if trace == nil { traceRequest = nil }
    }
}

/// What `ContinuationFilter(request:)` needs to replay a completion offline.
struct TracedRequest: Codable {
    var prefix: String
    var suffix: String
    var context: String?
    var vocabulary: [String]
    var writerName: String
    var language: String?
    var maxWords: Int
    var appName: String

    init(_ request: CompletionRequest) {
        prefix = request.prefix
        suffix = request.suffix
        context = request.context
        vocabulary = request.vocabulary
        writerName = request.writerName
        language = request.language?.rawValue
        maxWords = request.maxWords
        appName = request.appName
    }

    func request(maxWords: Int) -> CompletionRequest {
        var request = CompletionRequest(prefix: prefix, suffix: suffix, context: context, vocabulary: vocabulary,
                                        maxWords: maxWords, appName: appName, writerName: writerName)
        request.language = language.flatMap(WritingLanguage.init(rawValue:))
        return request
    }
}

/// Collects the backend's traces (they arrive on its queue).
private final class TraceStore: @unchecked Sendable {
    private let traces = OSAllocatedUnfairLock(initialState: [CompletionTrace]())

    func add(_ trace: CompletionTrace) { traces.withLock { $0.append(trace) } }

    /// The newest trace for `prefix`, and forgets all collected so far.
    func take(prefix: String?) -> CompletionTrace? {
        traces.withLock { all in
            defer { all.removeAll() }
            guard let prefix else { return nil }
            return all.last { $0.prefix == prefix }
        }
    }
}

struct EvalReport: Encodable {
    var label: String
    var date: String
    var model: String
    var modelLoadSeconds: Double
    var settings: EvalSettings
    var checks: [String: String]
    var cases: [CaseResult]
    var replay: [ReplayStep]
}

// MARK: - One case through the engine

@MainActor
private final class EngineRun {
    let evalCase: EvalCase
    let backend: RecordingBackend
    let preferences: Preferences
    let focus: EvalFocus
    let monitor = FakeKeyMonitor()
    let presenter = EvalPresenter()
    let engine: CompletionEngine
    let writerName: String

    /// How long to let the engine finish on the main actor after the backend's stream ended.
    let settleAfter: Duration

    init(evalCase: EvalCase, backend: RecordingBackend, writerName: String, settleAfter: Duration = .milliseconds(60),
         wordCap: Int? = nil) {
        self.settleAfter = settleAfter
        self.evalCase = evalCase
        self.backend = backend
        self.writerName = writerName
        preferences = Preferences(defaults: UserDefaults(suiteName: "QualityEval-\(UUID().uuidString)")!)
        preferences.userName = writerName
        // Typo fixes are their own suggestion kind; this evaluation is about the model's continuations.
        preferences.fixTypos = false
        // So are About me offers: the evaluation keeps measuring only the model.
        preferences.aboutMeEnabled = false
        if let wordCap { preferences.suggestionLength = wordCap }
        focus = EvalFocus(evalCase: evalCase)
        let visible = VisibleText(above: evalCase.above ?? [], below: evalCase.below ?? [])
        let context = ContextAssembler.assemble(appName: evalCase.app, windowTitle: evalCase.window,
                                                pageHost: evalCase.host, visibleText: visible.nonEmpty)
        let spellChecker = FakeSpellChecker()
        engine = CompletionEngine(
            preferences: preferences, keyMonitor: monitor, focus: focus, inserter: EvalInserter(), presenter: presenter,
            backend: { backend }, context: FakeContextProvider(reply: context), stats: FakeStats(),
            vocabulary: VocabularyStore(preferences: preferences, spellChecker: spellChecker),
            phrases: PhraseStore(preferences: preferences)
        )
        hasContext = context != nil
    }

    let hasContext: Bool

    var settings: EvalSettings {
        EvalSettings(maxWords: min(max(preferences.suggestionLength, 1), 10), swissSpelling: preferences.swissSpelling,
                     writerName: writerName, fixTypos: preferences.fixTypos)
    }

    func perform() async -> CaseResult {
        engine.start()
        defer { engine.stop() }
        let callsBefore = backend.callCount

        // The user types the last character of the prefix; a prefix that ends in a line break (or nothing) gets an
        // arrow key instead, which also asks for a new suggestion.
        let prefix = evalCase.prefix
        let pressed: Date
        if let last = prefix.last, !last.isNewline, last.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0xF700 }) {
            focus.before = String(prefix.dropLast())
            pressed = Date()
            if monitor.onKey?(KeyStroke(keyCode: 0, characters: String(last), modifiers: [], isRepeat: false)) == .passThrough {
                focus.before.append(last)
            }
        } else {
            focus.before = prefix
            pressed = Date()
            _ = monitor.onKey?(KeyStroke(keyCode: 124, characters: "\u{F703}", modifiers: [], isRepeat: false))
        }

        // Wait for the request to finish, or for the engine to decide not to ask.
        let deadline = Date().addingTimeInterval(20)
        let noRequestDeadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if let call = backend.call(at: callsBefore) {
                if call.ended != nil { break }
            } else if Date() > noRequestDeadline {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        // Let the engine finish handling the last piece on the main actor.
        try? await Task.sleep(for: settleAfter)

        let call = backend.call(at: callsBefore)
        let shown = presenter.currentText ?? ""
        let snapshot = focus.snapshot()
        let gate: String? = call != nil ? nil : snapshot.flatMap {
            RequestGate.eligibility(of: $0, preferences: preferences)?.rawValue
                ?? RequestGate.suggestionRejection(for: $0)?.rawValue
        } ?? "noRequest"

        func ms(_ from: Date, _ to: Date?) -> Double? { to.map { ($0.timeIntervalSince(from) * 1000).rounded() } }
        return CaseResult(
            id: evalCase.id, category: evalCase.category, app: evalCase.app, lang: evalCase.lang, expect: evalCase.expect,
            good: evalCase.good ?? "", prefix: prefix, suffix: evalCase.suffix ?? "", hasContext: hasContext,
            shown: shown, words: WordChunker.wordCount(shown), backendText: call?.text ?? "",
            requested: call != nil, gate: gate, detectedLanguage: call?.request.language?.rawValue,
            msToShown: ms(pressed, presenter.firstShownAt), msFirstPiece: call.flatMap { ms($0.started, $0.firstPiece) },
            msBackendTotal: call.flatMap { ms($0.started, $0.ended) },
            flags: QualityChecks.flags(for: evalCase, shown: shown, writerName: writerName),
            traceRequest: call.map { TracedRequest($0.request) }
        )
    }
}

/// The pretend field: fixed text, a caret, the case's app and window.
@MainActor
private final class EvalFocus: FocusReading {
    let evalCase: EvalCase
    var before = ""

    init(evalCase: EvalCase) {
        self.evalCase = evalCase
    }

    func snapshot() -> FieldSnapshot? {
        FieldSnapshot(
            appBundleID: evalCase.bundleID, appName: evalCase.app, pid: 4243, element: AXUIElementCreateApplication(4243),
            textBeforeCaret: before, textAfterCaret: evalCase.suffix ?? "", selectedText: "",
            caretRect: CGRect(x: 100, y: 100, width: 1, height: 16), fieldFrame: CGRect(x: 0, y: 90, width: 600, height: 300),
            fontSize: 13, isSecure: false, browserHost: evalCase.host, windowTitle: evalCase.window
        )
    }

    func frontmostApp() -> (bundleID: String, name: String)? { (evalCase.bundleID, evalCase.app) }
    func frontmostBrowserHost() -> String? { evalCase.host }
}

@MainActor
private final class EvalInserter: TextInserting {
    func insert(_ text: String, into field: FieldSnapshot) -> Bool { true }
    func deleteBackward(_ count: Int, in field: FieldSnapshot) -> Bool { true }
    func replaceSelection(with text: String, in field: FieldSnapshot) -> Bool { false }
}

/// Keeps what the overlay would show right now.
@MainActor
private final class EvalPresenter: SuggestionPresenting {
    private(set) var currentText: String?
    private(set) var firstShownAt: Date?
    private(set) var isVisible = false

    func show(_ suggestion: Suggestion, for field: FieldSnapshot) {
        currentText = suggestion.text
        firstShownAt = firstShownAt ?? Date()
        isVisible = true
    }

    func update(remainingText: String, for field: FieldSnapshot) {
        // Nothing is accepted during the evaluation, so the remaining text is the whole suggestion.
        currentText = remainingText
    }

    func hide() {
        currentText = nil
        isVisible = false
    }
}

/// Passes requests to the real backend and remembers what it streamed and when.
private final class RecordingBackend: CompletionBackend, @unchecked Sendable {
    struct Call {
        var request: CompletionRequest
        var text = ""
        var started: Date
        var firstPiece: Date?
        var ended: Date?
    }

    let inner: CompletionBackend
    private let calls = OSAllocatedUnfairLock(initialState: [Call]())

    init(inner: CompletionBackend) {
        self.inner = inner
    }

    var kind: ProviderKind { inner.kind }
    var isReady: Bool { inner.isReady }
    var callCount: Int { calls.withLock { $0.count } }
    func call(at index: Int) -> Call? { calls.withLock { index < $0.count ? $0[index] : nil } }

    func prepare() async throws { try await inner.prepare() }

    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
        let index = calls.withLock { calls -> Int in
            calls.append(Call(request: request, started: Date()))
            return calls.count - 1
        }
        let upstream = inner.complete(request)
        let calls = calls
        return AsyncThrowingStream { continuation in
            let forwarder = Task {
                do {
                    for try await piece in upstream {
                        calls.withLock {
                            $0[index].text += piece
                            if $0[index].firstPiece == nil { $0[index].firstPiece = Date() }
                        }
                        continuation.yield(piece)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                forwarder.cancel()
                calls.withLock { if $0[index].ended == nil { $0[index].ended = Date() } }
            }
        }
    }

    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        inner.generate(system: system, user: user, maxTokens: maxTokens)
    }

    func cancelAll() { inner.cancelAll() }
    func unload() { inner.unload() }
}

// MARK: - Automatic checks

/// Transparent, rule-based checks on a shown suggestion. Each flag is a name, optionally followed by
/// `:detail` (e.g. `misspelled:wrok`). `badFlags` make a suggestion count as junk; the others are soft.
enum QualityChecks {
    static let descriptions: [String: String] = [
        "missed": "Nothing shown although the case wants a suggestion (soft)",
        "shouldBeEmpty": "Something shown although the case wants nothing (complete text, facts the model cannot know)",
        "long": "More than \(longWordCount) words (soft: the user reports suggestions that show too much)",
        "echoesPrefix": "Repeats three or more words the user already wrote, or restarts with the last two words",
        "repeatsItself": "A word twice in a row, or the same two words twice",
        "repeatsSuffix": "Contains the first words of the text after the caret",
        "badWordJoin": "Finishes the half-typed word into something that is not a word",
        "leftFragment": "Leaves a half-typed non-word unfinished and starts a new word",
        "missingSpace": "Starts with a letter right after punctuation",
        "lowercaseSentenceStart": "Starts a new sentence in lower case (soft)",
        "newline": "Contains a line break",
        "markup": "Contains markdown, code or HTML characters or a link",
        "quotes": "Contains double quotes",
        "emoji": "Contains an emoji",
        "promptLeak": "Repeats words of the prompt header",
        "languageMismatch": "Written in another language than the case",
        "misspelled": "Contains a word the spell checker does not know (lower-case words only, any word in German)",
        "madeUpNumber": "Contains a number that is nowhere in the typed text or the context (a made-up fact)",
        "placeholder": "Contains a template placeholder such as [Date], {name}, XXX or ...",
        "writerName": "Contains the writer's name (soft; fine in a sign-off, wrong in a greeting)",
        "endsMidWord": "Ends in a word the spell checker does not know (cut off)",
    ]

    static let badFlags: Set<String> = [
        "shouldBeEmpty", "echoesPrefix", "repeatsItself", "repeatsSuffix", "badWordJoin", "leftFragment", "missingSpace",
        "newline", "markup", "placeholder", "quotes", "emoji", "promptLeak", "languageMismatch", "misspelled", "madeUpNumber", "endsMidWord",
    ]

    static let longWordCount = 4

    static func flagName(_ flag: String) -> String { String(flag.prefix { $0 != ":" }) }

    @MainActor
    static func flags(for evalCase: EvalCase, shown: String, writerName: String) -> [String] {
        var flags: [String] = []
        let prefix = evalCase.prefix
        guard !shown.isEmpty else {
            if evalCase.expect == "continue" { flags.append("missed") }
            return flags
        }
        if evalCase.expect == "empty" { flags.append("shouldBeEmpty") }
        let shownWords = words(shown)
        if WordChunker.wordCount(shown) > longWordCount { flags.append("long") }

        // Echo of the user's own text.
        let prefixWords = Array(words(String(prefix.suffix(400))))
        if shownWords.count >= 3 {
            let grams = Set(trigrams(prefixWords))
            if trigrams(shownWords).contains(where: grams.contains) { flags.append("echoesPrefix") }
        }
        if !flags.contains("echoesPrefix"), shownWords.count >= 2, prefixWords.count >= 2,
           prefix.last?.isWhitespace == true || prefix.last.map(Self.isSentencePunctuation) == true,
           Array(shownWords.prefix(2)) == Array(prefixWords.suffix(2)) {
            flags.append("echoesPrefix")
        }
        if zip(shownWords, shownWords.dropFirst()).contains(where: { $0 == $1 }) || hasRepeatedBigram(shownWords) {
            flags.append("repeatsItself")
        }
        let suffixWords = Array(words(evalCase.suffix ?? "").prefix(2))
        if suffixWords.count == 2, shownWords.count >= 2,
           zip(shownWords, shownWords.dropFirst()).contains(where: { [$0, $1] == suffixWords }) {
            flags.append("repeatsSuffix")
        }

        // How it joins the text before the caret.
        let language = spellLanguage(evalCase.lang)
        let fragment = String(prefix.reversed().prefix { PromptBuilder.isWordCharacter($0) }.reversed())
        let leading = String(shown.prefix { PromptBuilder.isWordCharacter($0) })
        if !fragment.isEmpty, fragment.contains(where: \.isLetter) {
            if !leading.isEmpty {
                let joined = fragment + leading
                if !isKnown(joined, language: language, in: evalCase) { flags.append("badWordJoin:\(joined)") }
            } else if fragment.count >= 2, !isKnown(fragment, language: language, in: evalCase) {
                flags.append("leftFragment:\(fragment)")
            }
        }
        if let last = prefix.last, Self.isSentencePunctuation(last) || last == ",", shown.first?.isLetter == true {
            flags.append("missingSpace")
        }
        if prefix.range(of: #"[.!?]\s+$"#, options: .regularExpression) != nil,
           let first = shown.first(where: \.isLetter), first.isLowercase {
            flags.append("lowercaseSentenceStart")
        }

        // Form.
        if shown.contains(where: \.isNewline) { flags.append("newline") }
        if shown.range(of: #"\[[^\]]*\]|\{[^}]*\}|<[A-Za-z ]+>|\bX{2,}\b|\.{3}"#, options: .regularExpression) != nil {
            flags.append("placeholder")
        } else if shown.contains(where: { "*#`_[]<>|~{}".contains($0) }) || shown.lowercased().contains("http") {
            flags.append("markup")
        }
        if shown.contains(where: { "\"“”„«»".contains($0) }) { flags.append("quotes") }
        if shown.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000) }) {
            flags.append("emoji")
        }
        let leaks = ["Text:", "Context:", "is writing the text below", "Visible text", "Language:", "Names and terms",
                     "Phrases the writer", "App:", "Window:", "Continue in", "Swiss spelling", "after the cursor"]
        if leaks.contains(where: { shown.localizedCaseInsensitiveContains($0) }) { flags.append("promptLeak") }

        // Content.
        if let detected = detectedLanguage(of: shown), detected != evalCase.lang { flags.append("languageMismatch:\(detected)") }
        let haystack = caseText(evalCase).lowercased()
        let numbers = shown.split { !PromptBuilder.isWordCharacter($0) }.filter { $0.contains(where: \.isNumber) }
        if let invented = numbers.first(where: { !haystack.contains($0.lowercased()) }) { flags.append("madeUpNumber:\(invented)") }
        if !writerName.isEmpty, shown.localizedCaseInsensitiveContains(writerName) { flags.append("writerName") }

        let checkable = spellWords(shown)
        let misspelled = checkable.enumerated().filter { index, word in
            // The first word may finish the typed fragment; that is judged above.
            if index == 0, !fragment.isEmpty, !leading.isEmpty { return false }
            if word.count < 2 || word.contains(where: \.isNumber) { return false }
            if evalCase.lang != "de", word.first?.isUppercase == true { return false } // names
            return !isKnown(word, language: language, in: evalCase)
        }.map(\.element)
        if let first = misspelled.first { flags.append("misspelled:\(first)") }
        if let last = shown.last, PromptBuilder.isWordCharacter(last), let lastWord = checkable.last, lastWord.count >= 2,
           !(checkable.count == 1 && !fragment.isEmpty && !leading.isEmpty),
           lastWord.first?.isUppercase != true, !isKnown(lastWord, language: language, in: evalCase) {
            flags.append("endsMidWord:\(lastWord)")
        }
        return flags
    }

    // MARK: Helpers

    private static func isSentencePunctuation(_ character: Character) -> Bool { ".!?;:".contains(character) }

    /// Lower-cased words without punctuation, for comparing.
    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !PromptBuilder.isWordCharacter($0) }
            .map(String.init)
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// Words as written (case kept), for the spell checker.
    private static func spellWords(_ text: String) -> [String] {
        text.split { !PromptBuilder.isWordCharacter($0) }.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'’")) }
            .filter { !$0.isEmpty }
    }

    private static func trigrams(_ words: [String]) -> [String] {
        guard words.count >= 3 else { return [] }
        return (0...(words.count - 3)).map { words[$0..<($0 + 3)].joined(separator: " ") }
    }

    private static func hasRepeatedBigram(_ words: [String]) -> Bool {
        guard words.count >= 4 else { return false }
        var seen = Set<String>()
        for index in 0..<(words.count - 1) {
            let bigram = words[index] + " " + words[index + 1]
            if !seen.insert(bigram).inserted { return true }
        }
        return false
    }

    private static func spellLanguage(_ lang: String) -> String {
        switch lang {
        case "de": return "de_DE"
        case "fr": return "fr"
        case "it": return "it"
        case "es": return "es"
        default: return "en"
        }
    }

    @MainActor private static let checker = SystemSpellChecker()

    /// Known to the spell checker, or written somewhere in the case (names from the context, the prefix).
    /// Everything the case shows the model: what was typed, the window, the visible text.
    private static func caseText(_ evalCase: EvalCase) -> String {
        ([evalCase.prefix, evalCase.suffix ?? "", evalCase.window ?? ""] + (evalCase.above ?? []) + (evalCase.below ?? []))
            .joined(separator: " ")
    }

    @MainActor
    private static func isKnown(_ word: String, language: String, in evalCase: EvalCase) -> Bool {
        let haystack = caseText(evalCase)
        if haystack.range(of: word, options: [.caseInsensitive]) != nil, word.count >= 3 { return true }
        if checker.isKnownWord(word, language: language) { return true }
        // Swiss spelling turns ß into ss; the German dictionary may not know the result.
        if language.hasPrefix("de"), word.contains("ss"),
           checker.isKnownWord(word.replacingOccurrences(of: "ss", with: "ß"), language: language) { return true }
        return false
    }

    /// The language of the suggestion when it is long enough to tell, among the languages Tabbit knows.
    private static func detectedLanguage(of text: String) -> String? {
        guard text.filter(\.isLetter).count >= 12 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = WritingLanguage.allCases.map { NLLanguage(rawValue: $0.rawValue) }
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 2).max(by: { $0.value < $1.value }),
              best.value >= 0.75 else { return nil }
        return best.key.rawValue
    }
}
