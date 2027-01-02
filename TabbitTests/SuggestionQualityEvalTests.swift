import AppKit
import CryptoKit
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
/// - `TABBIT_QUALITY_EVAL_FIXTURE`: another case file, or several separated by commas (one model load for all; each
///   case result names its file in `fixture`). The default is the test bundle's copy of `Fixtures/quality-eval.json`;
///   pass paths outside the Desktop, Documents and Downloads folders, which the test host may not read without a prompt.
/// - `TABBIT_QUALITY_EVAL_ONLY`: comma-separated case ids or id prefixes (`de-,midword-03`).
/// - `TABBIT_QUALITY_EVAL_MODEL`: another GGUF (default: the model Tabbit downloads).
/// - `TABBIT_QUALITY_EVAL_LABEL`: a note stored in the result ("baseline", "shorter prompt", …).
/// - `TABBIT_QUALITY_EVAL_LENGTH`: the Suggestion length to measure (default: the app's), not for shadow runs.
/// - `TABBIT_QUALITY_EVAL_CONTEXT`: how many characters of context reach the model (default: the app's).
/// - `TABBIT_QUALITY_EVAL_INSTRUCTIONS`: the user's writing instructions (default: none).
/// - `TABBIT_QUALITY_EVAL_SHADOW=1`: shadow run. The backend lets everything through (`Thresholds.permissive`, up
///   to a sentence) and every completion's tokens and scores are stored in the result, so `testPolicySweep` can tune the
///   thresholds offline without the model.
/// - `TABBIT_QUALITY_EVAL_CASES=0`, `TABBIT_QUALITY_EVAL_REPLAY=0`, `TABBIT_QUALITY_EVAL_SESSION=0`: skip the fixed
///   cases, the keystroke-by-keystroke replays (a fresh engine per keystroke) or the session replays (one engine per
///   text and a simulated user, see `SessionReplay`). Session replays are off in shadow runs unless set to 1.
/// - `TABBIT_QUALITY_EVAL_MIN_ACCEPT` (default 4): the shortest piece the simulated user accepts.
/// - `TABBIT_QUALITY_EVAL_WRONG_COST` (default 2): keystrokes one wrong ghost costs in the usefulness score U.
/// - `TABBIT_QUALITY_EVAL_APP_DELAYS=1`: the pretend app is as slow as real ones; `TABBIT_QUALITY_EVAL_EARLY_LOOKS=0`:
///   the model gets no head start (to compare). `TABBIT_QUALITY_EVAL_TYPING=fast`: every session is typed fast.
/// - `TABBIT_QUALITY_EVAL_TRACE=1`: print every session request and ghost (debugging the simulated user).
/// - `TABBIT_QUALITY_EVAL_HARNESS`: the hash of the measuring stick's test files, stored in the result (set by the
///   stick's `eval-branch.sh`, so runs measured with different harness code are never compared).
///
/// Every case is scored against its `accept` / `reject` lists (`CaseScoring`), and every case and replay has a
/// tuning or held-out `split` (`EvalSplit`). The result records each fixture's SHA-256, the harness hash, the counts
/// of cases, steps and sessions and the filters in use, so the comparison script can refuse runs that measured
/// different material. The run's headline numbers are printed as `[stick]` lines; the scripts next to the evaluation
/// (`STICK.md`) add per-replay bootstrap intervals and compare runs.
///
/// `testPolicySweep` (`TABBIT_QUALITY_SWEEP=1`, no model needed) replays a shadow result through the real
/// `ContinuationFilter` and `SuggestionPolicy` with many threshold settings and writes a CSV:
/// - `TABBIT_QUALITY_SWEEP_IN`: the shadow result JSON; `TABBIT_QUALITY_SWEEP_BASELINE`: the baseline result JSON;
///   `TABBIT_QUALITY_SWEEP_FIXTURE`: the case file whose splits and lists apply (default: the bundled one);
/// - `TABBIT_QUALITY_SWEEP_JUDGMENTS`: the human verdicts of the baseline; `TABBIT_QUALITY_SWEEP_OUT`: CSV path.
/// - `TABBIT_QUALITY_SWEEP_CANDIDATES`: named settings to compare and start the search from
///   (`label:midWord=0.5,nextWord=0.85;label2:…`); `TABBIT_QUALITY_SWEEP_SEARCH=0` compares them without searching;
/// - `TABBIT_QUALITY_SWEEP_MIN_RIGHT`, `_MAX_JUNK`, `_MIN_GOOD`, `_MIN_MIDWORD`: the search's constraints;
/// - `TABBIT_QUALITY_SWEEP_LENGTH`: the Suggestion length the settings are replayed at (default 6);
/// - `TABBIT_QUALITY_SWEEP_VERBOSE`: the end of a prefix whose replay is printed piece by piece.
@MainActor
final class SuggestionQualityEvalTests: XCTestCase {
    private static let environment = ProcessInfo.processInfo.environment
    /// The production settings this evaluation assumes: Alex's name is set, everything else is the default.
    private static let writerName = "Alex"
    /// Swiss spelling as on the Mac the baselines were recorded on (a Swiss region turns it on by default), set
    /// explicitly so a run elsewhere measures the same thing.
    static let swissSpelling = true

    /// Places in the replays with and without the text under the caret's line, straight from the model: no limits, no
    /// engine, so only what the model knows is compared. `TABBIT_BELOW_LIMITS`: characters to send along ("0,600").
    /// Needs `TABBIT_QUALITY_EVAL_MODEL`, `_OUT` and `_FIXTURE`: `quality-eval-below.json` to try things on, and
    /// `quality-eval-below-check.json` only to confirm what won there.
    func testTextBelowCaret() async throws {
        let limits = Self.environment["TABBIT_BELOW_LIMITS"]?.split(separator: ",").compactMap { Int($0) } ?? []
        try XCTSkipIf(limits.isEmpty, "Set TABBIT_BELOW_LIMITS to run")
        func path(_ name: String) throws -> URL { URL(fileURLWithPath: try XCTUnwrap(Self.environment[name])) }
        let fixture = try JSONDecoder().decode(EvalFixture.self, from: Data(contentsOf: path("TABBIT_QUALITY_EVAL_FIXTURE")))
        let out = try path("TABBIT_QUALITY_EVAL_OUT")
        let llama = LlamaBackend(modelURL: try path("TABBIT_QUALITY_EVAL_MODEL"), promptBuilder: .forDownloadedModel(id: "gemma-4-e2b-base"))
        llama.thresholds = .permissive
        let traces = TraceStore()
        llama.traceSink = { traces.add($0) }
        try await llama.prepare()
        defer { llama.unload() }

        struct Row: Encodable {
            var variant, replay, kind, actual: String
            var position: Int
            var trace: CompletionTrace?
        }
        var rows: [Row] = []
        for limit in limits {
            for replay in fixture.replays ?? [] {
                let text = Array(replay.text)
                let after = String((replay.after ?? "").prefix(TextWindow.defaultMaxAfter))
                let visible = VisibleText(above: replay.above ?? [], below: replay.below ?? [])
                var context = ContextAssembler.assemble(appName: replay.app, windowTitle: replay.window, pageHost: replay.host,
                                                        visibleText: visible.nonEmpty)
                if limit > 0 { context = ContextAssembler.adding(textBelowCaret: after, to: context, limit: limit) }
                for position in max(3, replay.start ?? 0)..<text.count where text[position].isLetter {
                    // At the start of a word, and after its first two letters.
                    let atStart = text[position - 1].isWhitespace
                    let inside = text[position - 3].isWhitespace && text[position - 2].isLetter && text[position - 1].isLetter
                    guard atStart || inside else { continue }
                    let prefix = String(text[..<position])
                    var request = CompletionRequest(prefix: prefix, suffix: after, context: context,
                                                    vocabulary: [], maxWords: 3, appName: replay.app, writerName: Self.writerName)
                    request.language = position < 20 ? nil : WritingLanguage(rawValue: replay.lang)
                    request.swissSpelling = Self.swissSpelling
                    for try await _ in llama.complete(request) {}
                    rows.append(Row(variant: limit == limits.first ? "now" : String(limit), replay: replay.id,
                                    kind: atStart ? "start" : "inside", actual: String(text[position...].prefix(60)),
                                    position: position, trace: traces.take(prefix: prefix)))
                }
            }
        }
        try JSONEncoder().encode(rows).write(to: out)
    }

    /// How much of the text before the caret helps, and how long the model takes, in texts longer than it gets to see.
    /// `TABBIT_BEFORE_LIMITS` lists the number of characters to try; the first is the one to compare with.
    func testTextBeforeCaret() async throws {
        let limits = Self.environment["TABBIT_BEFORE_LIMITS"]?.split(separator: ",").compactMap { Int($0) } ?? []
        try XCTSkipIf(limits.isEmpty, "Set TABBIT_BEFORE_LIMITS to run")
        func path(_ name: String) throws -> URL { URL(fileURLWithPath: try XCTUnwrap(Self.environment[name])) }
        let fixture = try JSONDecoder().decode(EvalFixture.self, from: Data(contentsOf: path("TABBIT_QUALITY_EVAL_FIXTURE")))
        let out = try path("TABBIT_QUALITY_EVAL_OUT")

        struct Row: Encodable {
            var variant, replay, kind, actual: String
            var position: Int
            var trace: CompletionTrace?
        }
        var rows: [Row] = []
        for limit in limits {
            var builder = PromptBuilder.forDownloadedModel(id: "gemma-4-e2b-base")
            builder.maxPrefixCharacters = limit
            let llama = LlamaBackend(modelURL: try path("TABBIT_QUALITY_EVAL_MODEL"), promptBuilder: builder)
            llama.thresholds = .permissive
            let traces = TraceStore()
            llama.traceSink = { traces.add($0) }
            try await llama.prepare()
            defer { llama.unload() }
            for replay in fixture.replays ?? [] {
                let text = replay.text as NSString
                let context = ContextAssembler.assemble(appName: replay.app, windowTitle: replay.window, pageHost: replay.host,
                                                        visibleText: nil)
                let space = CharacterSet.whitespacesAndNewlines
                func isSpace(_ index: Int) -> Bool { UnicodeScalar(text.character(at: index)).map(space.contains) ?? false }
                func isLetter(_ index: Int) -> Bool { UnicodeScalar(text.character(at: index)).map(CharacterSet.letters.contains) ?? false }
                for position in max(3, replay.start ?? 0)..<text.length where isLetter(position) {
                    let atStart = isSpace(position - 1)
                    let inside = isSpace(position - 3) && isLetter(position - 2) && isLetter(position - 1)
                    guard atStart || inside else { continue }
                    let prefix = TextWindow.slice(text, TextWindow(length: text.length, selection: position..<position).before)
                    var request = CompletionRequest(prefix: prefix, suffix: "", context: context,
                                                    vocabulary: [], maxWords: 3, appName: replay.app, writerName: Self.writerName)
                    request.language = WritingLanguage(rawValue: replay.lang)
                    request.swissSpelling = Self.swissSpelling
                    for try await _ in llama.complete(request) {}
                    rows.append(Row(variant: limit == limits.first ? "now" : String(limit), replay: replay.id,
                                    kind: atStart ? "start" : "inside", actual: String(text.substring(from: position).prefix(60)),
                                    position: position, trace: traces.take(prefix: prefix)))
                }
            }
        }
        try JSONEncoder().encode(rows).write(to: out)
    }

    func testSuggestionQuality() async throws {
        try XCTSkipUnless(Self.environment["TABBIT_QUALITY_EVAL"] == "1", "Set TABBIT_QUALITY_EVAL=1 to run")
        let modelURL = Self.environment["TABBIT_QUALITY_EVAL_MODEL"].map { URL(fileURLWithPath: $0) }
            ?? ModelStore.defaultModelsFolder.appendingPathComponent("gemma-4-E2B-it-Q4_K_M.gguf")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: modelURL.path), "Model file not on this Mac")

        let fixtures = try Self.loadFixtures()
        let cases = fixtures.flatMap { fixture in fixture.cases.map { (fixture.name, $0) } }
        let replays = fixtures.flatMap(\.replays)
        let vocabulary = fixtures.compactMap(\.sessionVocabulary).first ?? []
        let runStart = Date()
        let modelID = ModelCatalog.entries.first { $0.fileName == modelURL.lastPathComponent }?.id ?? ""
        var promptBuilder = PromptBuilder.forDownloadedModel(id: modelID)
        if let characters = Self.environment["TABBIT_QUALITY_EVAL_CONTEXT"].flatMap(Int.init) {
            promptBuilder.maxContextCharacters = characters
            promptBuilder.maxContextLines = characters / 50
        }
        if let characters = Self.environment["TABBIT_QUALITY_EVAL_BEFORE"].flatMap(Int.init) {
            promptBuilder.maxPrefixCharacters = characters
        }
        let llama = LlamaBackend(modelURL: modelURL, promptBuilder: promptBuilder)
        let shadow = Self.environment["TABBIT_QUALITY_EVAL_SHADOW"] == "1"
        let traces = TraceStore()
        if ModelCatalog.entries.contains(where: { $0.isBase && $0.fileName == modelURL.lastPathComponent }) {
            llama.thresholds = .base
        }
        llama.readsTextBelowCaret = ModelCatalog.modelsReadingBelowCaret.contains(modelID)
        if shadow {
            llama.thresholds = .permissive
            llama.traceSink = { traces.add($0) }
        }
        let wordCap = shadow ? 10 : Self.environment["TABBIT_QUALITY_EVAL_LENGTH"].flatMap(Int.init)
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
        for (fixtureName, evalCase) in cases where Self.environment["TABBIT_QUALITY_EVAL_CASES"] != "0" {
            let run = EngineRun(evalCase: evalCase, backend: backend, writerName: Self.writerName, wordCap: wordCap)
            settings = settings ?? run.settings
            var result = await run.perform()
            result.fixture = fixtureName
            if shadow { result.attachTrace(traces.take(prefix: result.traceRequest?.prefix)) }
            results.append(result)
            let shown = result.shown.isEmpty ? "∅" : result.shown
            print("[quality] \(result.id) \(result.verdict) \(result.flags.isEmpty ? "" : "[\(result.flags.joined(separator: ","))] ")"
                  + "\(evalCase.prefix.suffix(50).replacingOccurrences(of: "\n", with: "⏎"))⟨\(shown)⟩")
        }

        // Typing replays: every keystroke of a real text, compared with what was typed next.
        var steps: [ReplayStep] = []
        if Self.environment["TABBIT_QUALITY_EVAL_REPLAY"] != "0" {
            for replay in replays {
                let text = replay.text
                for position in max(2, replay.start ?? 0)..<text.count {
                    let typed = String(text.prefix(position))
                    let stepCase = EvalCase(id: "\(replay.id)@\(position)", category: "replay", app: replay.app,
                                            bundleID: replay.bundleID, host: replay.host, window: replay.window,
                                            above: replay.above, below: replay.below,
                                            prefix: typed, suffix: replay.after, lang: replay.lang, expect: "either",
                                            note: replay.note)
                    var result = await EngineRun(evalCase: stepCase, backend: backend, writerName: Self.writerName,
                                                 settleAfter: .milliseconds(30), wordCap: wordCap,
                                                 noRequestWait: 0.4).perform()
                    if shadow { result.attachTrace(traces.take(prefix: result.traceRequest?.prefix)) }
                    var step = ReplayStep(replay: replay.id, position: position, result: result,
                                          actual: String(text.dropFirst(position)))
                    step.lang = replay.lang
                    step.split = replay.resolvedSplit
                    step.positionKind = SessionReplay.positionKind(in: Array(text), at: position)
                    steps.append(step)
                }
                let shown = steps.filter { $0.replay == replay.id && !$0.shown.isEmpty }
                let right = shown.filter(\.firstWordCorrect).count
                print("[quality] replay \(replay.id): \(shown.count) shown of \(text.count - 2) keystrokes, first word right \(right)")
            }
        }

        // Session replays: each text typed through one engine by a simulated user who accepts what is right.
        var sessions: [SessionResult] = []
        var sessionFixTypos: Bool?
        let sessionSwitch = Self.environment["TABBIT_QUALITY_EVAL_SESSION"]
        var options = SessionReplay.Options(writerName: Self.writerName, swissSpelling: Self.swissSpelling,
                                            vocabulary: vocabulary)
        if let minimum = Self.environment["TABBIT_QUALITY_EVAL_MIN_ACCEPT"].flatMap(Int.init) { options.minAccept = minimum }
        if let quiet = Self.environment["TABBIT_QUALITY_EVAL_QUIET_MS"].flatMap(Int.init) { options.quiet = .milliseconds(quiet) }
        options.wordCap = wordCap
        options.appDelays = Self.environment["TABBIT_QUALITY_EVAL_APP_DELAYS"] == "1"
        options.earlyLooks = Self.environment["TABBIT_QUALITY_EVAL_EARLY_LOOKS"] != "0"
        options.trace = Self.environment["TABBIT_QUALITY_EVAL_TRACE"] == "1"
        if shadow ? sessionSwitch == "1" : sessionSwitch != "0" {
            for var replay in replays {
                if let typing = Self.environment["TABBIT_QUALITY_EVAL_TYPING"] { replay.typing = typing }
                let session = SessionReplay(replay: replay, backend: backend, options: options)
                sessionFixTypos = sessionFixTypos ?? session.fixTypos
                let result = await session.run()
                sessions.append(result)
                print("[session] \(result.oneLine)")
            }
        }
        let wrongCost = Self.environment["TABBIT_QUALITY_EVAL_WRONG_COST"].flatMap(Double.init) ?? 2
        let headline = StickSummary(cases: results, steps: steps, sessions: sessions, wrongCost: wrongCost)
        headline.lines.forEach { print("[stick] \($0)") }
        StepTimes.lines(sessions).forEach { print("[timing] \($0)") }

        let filterKeys = ["ONLY", "CASES", "REPLAY", "SESSION", "MIN_ACCEPT", "WRONG_COST", "QUIET_MS", "MODEL", "SHADOW", "LENGTH", "CONTEXT",
                          "APP_DELAYS", "EARLY_LOOKS", "TYPING"]
        let report = EvalReport(
            label: Self.environment["TABBIT_QUALITY_EVAL_LABEL"] ?? "",
            date: ISO8601DateFormatter().string(from: Date()),
            model: modelURL.lastPathComponent,
            modelLoadSeconds: loadSeconds,
            settings: settings ?? EvalSettings(maxWords: 6, swissSpelling: Self.swissSpelling, writerName: Self.writerName, fixTypos: false),
            checks: QualityChecks.descriptions,
            cases: results,
            replay: steps,
            stickVersion: StickSummary.version,
            fixtures: fixtures.map(\.name),
            fixtureVersions: fixtures.map(\.version),
            fixtureSHA256: fixtures.map(\.sha256),
            harness: Self.environment["TABBIT_QUALITY_EVAL_HARNESS"] ?? "",
            counts: RunCounts(cases: results.count, steps: steps.count, sessions: sessions.count, replays: replays.count),
            filters: Dictionary(uniqueKeysWithValues: filterKeys.compactMap { key in
                Self.environment["TABBIT_QUALITY_EVAL_\(key)"].map { (key, $0) }
            }),
            shadow: shadow,
            wallSeconds: Date().timeIntervalSince(runStart),
            sessionSettings: SessionSettings(writerName: Self.writerName, swissSpelling: Self.swissSpelling,
                                             vocabulary: vocabulary, minAccept: options.minAccept, wrongCost: wrongCost,
                                             fixTypos: sessionFixTypos),
            sessions: sessions,
            summary: headline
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

    struct LoadedFixture {
        var name: String
        var version: Int
        /// SHA-256 of the whole file, so runs of different fixture contents are never compared.
        var sha256: String
        var cases: [EvalCase]
        var replays: [ReplayText]
        var sessionVocabulary: [String]?
    }

    private static func loadFixtures() throws -> [LoadedFixture] {
        // The default is the copy in the test bundle: reading the source tree may need a privacy prompt.
        let paths = try environment["TABBIT_QUALITY_EVAL_FIXTURE"].map { $0.split(separator: ",").map(String.init) }
            ?? [XCTUnwrap(Bundle(for: SuggestionQualityEvalTests.self).url(forResource: "quality-eval", withExtension: "json")).path]
        let wanted = (environment["TABBIT_QUALITY_EVAL_ONLY"] ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        func isWanted(_ id: String) -> Bool { wanted.isEmpty || wanted.contains { id == $0 || id.hasPrefix($0) } }
        return try paths.map { path in
            let url = URL(fileURLWithPath: path.trimmingCharacters(in: .whitespaces))
            let data = try Data(contentsOf: url)
            let fixture = try JSONDecoder().decode(EvalFixture.self, from: data)
            let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return LoadedFixture(name: url.deletingPathExtension().lastPathComponent, version: fixture.version ?? 1, sha256: sha256,
                                 cases: fixture.cases.filter { isWanted($0.id) },
                                 replays: (fixture.replays ?? []).filter { isWanted($0.id) },
                                 sessionVocabulary: fixture.sessionVocabulary)
        }
    }
}

// MARK: - Cases and results

struct EvalFixture: Decodable {
    var version: Int?
    var cases: [EvalCase]
    var replays: [ReplayText]?
    /// Words the simulated writer of the session replays has taught Tabbit (made up, not anyone's real list).
    var sessionVocabulary: [String]?
}

/// The fixed split into a tuning part and a held-out part that no tuning ever looks at.
///
/// The first 117 cases and 12 replays keep the split they had when it was a rule (every third case of each
/// category, four named replays): it is written into the fixture as `split` and must never change. Everything added
/// later leaves `split` out and falls on a side by a hash of its id, so new cases and texts land on both sides.
enum EvalSplit {
    static let tune = "tune"
    static let held = "held"

    /// FNV-1a (64 bit) of the id's UTF-8 bytes; every third value is held out.
    static func hashed(_ id: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash % 3 == 0 ? held : tune
    }
}

/// A whole text, typed character by character.
struct ReplayText: Decodable {
    var id: String
    var app: String
    var bundleID: String
    var host: String?
    var window: String?
    /// Text visible around the field while it is written (the message being answered).
    var above: [String]? = nil
    var below: [String]? = nil
    var lang: String
    var text: String
    /// Session replays: "wait" (default; the simulated user waits for every answer, so the run is repeatable) or
    /// "fast" (keys come at a fixed seeded rhythm whether or not the model has answered).
    var typing: String? = nil
    /// What the user wrote in Settings › Style.
    var note: String? = nil
    /// "tune" or "held"; see `EvalSplit`.
    var split: String? = nil
    /// Text under the caret's line in the same field from the start (a quoted mail, the rest of a document).
    var after: String? = nil
    /// The first character to type; what comes before it is there already.
    var start: Int? = nil

    var resolvedSplit: String { split ?? EvalSplit.hashed(id) }
    var isFast: Bool { typing == "fast" }
}

/// One keystroke of a replay: what was shown, and how it compares with what the writer typed next.
struct ReplayStep: Encodable {
    var replay: String
    var position: Int
    /// The last characters typed so far.
    var typedTail: String
    var shown: String
    var words: Int
    /// What the writer actually typed next (first 240 characters).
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
    /// What the model's limits let through, when the engine then showed nothing.
    var held: String?
    var traceRequest: TracedRequest?
    var trace: CompletionTrace?
    var lang = ""
    var split = ""
    /// Where the caret is in the text (`SessionReplay.positionKind`): line-start, after-sentence, after-space,
    /// word-end (a word is finished but nothing follows yet), mid-word, after-punct.
    var positionKind = ""

    init(replay: String, position: Int, result: CaseResult, actual: String) {
        traceRequest = result.traceRequest
        trace = result.trace
        self.replay = replay
        self.position = position
        typedTail = String(result.prefix.suffix(40))
        shown = result.shown
        held = result.shown.isEmpty && !result.backendText.isEmpty ? result.backendText : nil
        words = result.words
        self.actual = String(actual.prefix(240))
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
    /// The scored version of `good` (`CaseScoring`): acceptable continuations, compared up to the end of their first
    /// word ("ion" after "presentat", "works" after "What time ", " afternoon" after "Tuesday"). An entry ending in
    /// `*` takes any ending ("Unterlage*"). An entry of several words ("the meeting") must match that many words.
    var accept: [String]? = nil
    /// Words that make a suggestion wrong wherever they appear in it (`*` as above), plus `#name` (a capitalised word
    /// that is nowhere in the case: a made-up name) and `#digit` (any number).
    var reject: [String]? = nil
    /// The word before the caret is finished: a suggestion that goes on with it ("Tuesday" → "Tuesdays") is wrong.
    var rejectExtension: Bool? = nil
    /// Only finishing the word being typed is welcome (launcher input): more than one word is wrong.
    var wordOnly: Bool? = nil
    /// What the user wrote in Settings › Style; without it, `TABBIT_QUALITY_EVAL_INSTRUCTIONS`.
    var note: String? = nil
    /// "tune" or "held"; see `EvalSplit`.
    var split: String? = nil

    var resolvedSplit: String { split ?? EvalSplit.hashed(id) }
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
    /// The case file (without `.json`).
    var fixture = ""
    var split = ""
    /// `CaseScoring.verdict`: right, wrong, unlisted, missed or quiet.
    var verdict = ""
    /// Whether the first word is in `accept` (nil: the case has no accept list, or nothing was shown).
    var acceptHit: Bool? = nil
    /// Why the suggestion counts as wrong by the case's own lists (`reject`, `rejectExtension`, `wordOnly`).
    var rejectHits: [String] = []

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
    /// The fixed cases' engine settings (typo fixes off there; the session replays' settings are `sessionSettings`).
    var settings: EvalSettings
    var checks: [String: String]
    var cases: [CaseResult]
    var replay: [ReplayStep]
    var stickVersion: Int
    var fixtures: [String]
    var fixtureVersions: [Int]
    var fixtureSHA256: [String]
    /// `TABBIT_QUALITY_EVAL_HARNESS`: the hash of the stick's test files ("" when run outside `eval-branch.sh`).
    var harness: String
    var counts: RunCounts
    /// The `TABBIT_QUALITY_EVAL_*` switches that were set (a run with any of ONLY, CASES, REPLAY, SESSION is partial).
    var filters: [String: String]
    var shadow: Bool
    var wallSeconds: Double
    var sessionSettings: SessionSettings
    var sessions: [SessionResult]
    var summary: StickSummary
}

struct SessionSettings: Encodable {
    var writerName: String
    var swissSpelling: Bool
    var vocabulary: [String]
    var minAccept: Int
    var wrongCost: Double
    /// Typo fixes in the session replays (on, as shipped; counted apart from the prediction numbers). nil: no sessions.
    var fixTypos: Bool?
}

struct RunCounts: Encodable {
    var cases: Int
    var steps: Int
    var sessions: Int
    var replays: Int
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
    /// How long to wait for a request before deciding the engine will not ask (it asks within ~30 ms or not at all).
    let noRequestWait: TimeInterval
    private let suiteName = "QualityEval-\(UUID().uuidString)"

    init(evalCase: EvalCase, backend: RecordingBackend, writerName: String, settleAfter: Duration = .milliseconds(60),
         wordCap: Int? = nil, noRequestWait: TimeInterval = 1.5) {
        self.settleAfter = settleAfter
        self.noRequestWait = noRequestWait
        self.evalCase = evalCase
        self.backend = backend
        self.writerName = writerName
        preferences = Preferences(defaults: UserDefaults(suiteName: suiteName)!)
        preferences.userName = writerName
        preferences.swissSpelling = SuggestionQualityEvalTests.swissSpelling
        // Typo fixes are their own suggestion kind; this evaluation is about the model's continuations.
        preferences.fixTypos = false
        // So are About me offers: the evaluation keeps measuring only the model.
        preferences.aboutMeEnabled = false
        preferences.suggestEmoji = false
        preferences.writingInstructions = evalCase.note ?? ProcessInfo.processInfo.environment["TABBIT_QUALITY_EVAL_INSTRUCTIONS"] ?? ""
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
        defer {
            engine.stop()
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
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
        let noRequestDeadline = Date().addingTimeInterval(noRequestWait)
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
        var result = CaseResult(
            id: evalCase.id, category: evalCase.category, app: evalCase.app, lang: evalCase.lang, expect: evalCase.expect,
            good: evalCase.good ?? "", prefix: prefix, suffix: evalCase.suffix ?? "", hasContext: hasContext,
            shown: shown, words: WordChunker.wordCount(shown), backendText: call?.text ?? "",
            requested: call != nil, gate: gate, detectedLanguage: call?.request.language?.rawValue,
            msToShown: ms(pressed, presenter.firstShownAt), msFirstPiece: call.flatMap { ms($0.started, $0.firstPiece) },
            msBackendTotal: call.flatMap { ms($0.started, $0.ended) },
            flags: QualityChecks.flags(for: evalCase, shown: shown, writerName: writerName),
            traceRequest: call.map { TracedRequest($0.request) }
        )
        let score = CaseScoring.score(evalCase, shown: shown, junk: result.hasBadFlag)
        result.split = evalCase.resolvedSplit
        result.verdict = score.verdict
        result.acceptHit = score.acceptHit
        result.rejectHits = score.rejectHits
        return result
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
final class RecordingBackend: CompletionBackend, @unchecked Sendable {
    struct Call {
        var request: CompletionRequest
        var text = ""
        var started: Date
        var firstPiece: Date?
        var ended: Date?
    }

    let inner: CompletionBackend
    var readsTextBelowCaret: Bool { inner.readsTextBelowCaret }
    private let calls = OSAllocatedUnfairLock(initialState: [Call]())

    init(inner: CompletionBackend) {
        self.inner = inner
    }

    var kind: ProviderKind { inner.kind }
    var isReady: Bool { inner.isReady }
    var callCount: Int { calls.withLock { $0.count } }
    func call(at index: Int) -> Call? { calls.withLock { index < $0.count ? $0[index] : nil } }
    /// The calls from `index` on.
    func calls(from index: Int) -> [Call] { calls.withLock { index < $0.count ? Array($0[index...]) : [] } }
    /// Whether a call from `index` on has not ended yet.
    func hasCallInFlight(from index: Int) -> Bool {
        calls.withLock { index < $0.count && $0[index...].contains { $0.ended == nil } }
    }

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
        let leaks = ["Text:", "Context:", "is writing the text below", "Visible text", "Language:", "Names:", "Names and terms", "Writer:",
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
        // A word the case lists as right ("Znacht", or "spot" + "ify") is a word, whatever the spell checker says.
        let fragment = String(evalCase.prefix.reversed().prefix { PromptBuilder.isWordCharacter($0) }.reversed())
        let folded = CaseScoring.fold(word)
        if (evalCase.accept ?? []).contains(where: { entry in
            let listed = CaseScoring.fold(String(entry.drop { $0.isWhitespace }.prefix { PromptBuilder.isWordCharacter($0) }))
            return !listed.isEmpty && (folded == listed || folded == CaseScoring.fold(fragment) + listed)
        }) { return true }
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

// MARK: - Scoring a case against its own lists

/// Scores what a case showed against the case's machine-readable `accept` and `reject` lists. Comparisons fold case
/// and the typographic apostrophe, and look at the first word: everything up to the end of the first run of letters,
/// digits and apostrophes (inner hyphens included, "E-Mail"), with the space or punctuation in front of it, so
/// " afternoon" after "Tuesday" differs from "afternoon".
enum CaseScoring {
    struct Score: Equatable {
        /// right: shown, the first word is in `accept`, nothing wrong. wrong: shown and junk (a bad check flag), in
        /// `reject`, against `rejectExtension` / `wordOnly`, or shown where the case wants nothing. unlisted: shown,
        /// not wrong, but not in `accept` (an accept list cannot hold every good answer, so a word it misses is not
        /// counted against the suggestion). missed: nothing shown where a suggestion is wanted. quiet: nothing shown
        /// where that is fine.
        var verdict: String
        var acceptHit: Bool?
        var rejectHits: [String]
    }

    @MainActor
    static func score(_ evalCase: EvalCase, shown: String, junk: Bool) -> Score {
        guard !shown.isEmpty else {
            return Score(verdict: evalCase.expect == "continue" ? "missed" : "quiet", acceptHit: nil, rejectHits: [])
        }
        let accept = evalCase.accept ?? []
        let acceptHit: Bool? = accept.isEmpty ? nil : acceptHit(shown: shown, accept: accept)
        let rejects = rejectHits(evalCase, shown: shown)
        let verdict: String
        if evalCase.expect == "empty" || junk || !rejects.isEmpty {
            verdict = "wrong"
        } else {
            verdict = acceptHit == true ? "right" : "unlisted"
        }
        return Score(verdict: verdict, acceptHit: acceptHit, rejectHits: rejects)
    }

    static func fold(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "'"
    }

    /// Folded: leading whitespace (as one space) and punctuation, then the first word.
    static func firstWord(_ text: String) -> String {
        let characters = Array(fold(text))
        var out = ""
        var index = 0
        var spaced = false
        while index < characters.count, !isWordCharacter(characters[index]) {
            if characters[index].isWhitespace {
                if !spaced { out.append(" ") }
                spaced = true
            } else {
                out.append(characters[index])
            }
            index += 1
        }
        while index < characters.count {
            let character = characters[index]
            if isWordCharacter(character) {
                out.append(character)
            } else if character == "-", index + 1 < characters.count, isWordCharacter(characters[index + 1]),
                      out.last.map(isWordCharacter) == true {
                out.append(character)
            } else {
                break
            }
            index += 1
        }
        return out
    }

    static func acceptHit(shown: String, accept: [String]) -> Bool {
        let word = firstWord(shown)
        guard word.contains(where: { !$0.isWhitespace }) else { return false }
        let shownRest = Array(words(shown).dropFirst())
        return accept.contains { entry in
            let star = entry.hasSuffix("*")
            let body = star ? String(entry.dropLast()) : entry
            let head = firstWord(body)
            guard !head.isEmpty else { return false }
            // Several words ("the meeting", "on vacation"): the first as below, then the next ones word for word.
            let rest = Array(words(body).dropFirst())
            if !rest.isEmpty {
                guard head == word, shownRest.count >= rest.count else { return false }
                for (index, expected) in rest.enumerated() {
                    let stem = star && index == rest.count - 1
                    let matches = stem ? shownRest[index].hasPrefix(expected) : shownRest[index] == expected
                    if !matches { return false }
                }
                return true
            }
            return star ? word.hasPrefix(head) : head == word
        }
    }

    /// Folded words of `text` (letters, digits, apostrophes, inner hyphens).
    static func words(_ text: String) -> [String] {
        var result: [String] = []
        var rest = Substring(fold(text))
        while !rest.isEmpty {
            rest = rest.drop { !isWordCharacter($0) }
            guard !rest.isEmpty else { break }
            let word = firstWord(String(rest))
            result.append(word)
            rest = rest.dropFirst(word.count)
        }
        return result
    }

    @MainActor
    static func rejectHits(_ evalCase: EvalCase, shown: String) -> [String] {
        var hits: [String] = []
        let shownWords = words(shown)
        for entry in evalCase.reject ?? [] {
            switch entry {
            case "#digit":
                if shown.contains(where: \.isNumber) { hits.append(entry) }
            case "#name":
                if let name = madeUpName(in: shown, evalCase: evalCase) { hits.append("#name:\(name)") }
            default:
                let stem = firstWord(entry.hasSuffix("*") ? String(entry.dropLast()) : entry)
                    .trimmingCharacters(in: .whitespaces)
                guard !stem.isEmpty else { continue }
                if shownWords.contains(where: { entry.hasSuffix("*") ? $0.hasPrefix(stem) : $0 == stem }) { hits.append(entry) }
            }
        }
        if evalCase.rejectExtension == true, let first = shown.first, isWordCharacter(Character(fold(String(first)))) {
            hits.append("extension")
        }
        if evalCase.wordOnly == true, WordChunker.wordCount(shown) > 1 { hits.append("beyondWord") }
        return hits
    }

    /// A capitalised word in the suggestion that is nowhere in the case (prefix, window, visible text): a name the model
    /// made up. The first word is skipped where a sentence starts, and so is "I" with its contractions.
    private static func madeUpName(in shown: String, evalCase: EvalCase) -> String? {
        let caseText = ([evalCase.prefix, evalCase.suffix ?? "", evalCase.window ?? ""] + (evalCase.above ?? []) + (evalCase.below ?? []))
            .joined(separator: " ")
        let trimmed = evalCase.prefix.trimmingCharacters(in: .whitespaces)
        let startsSentence = trimmed.isEmpty || trimmed.last.map { ".!?\n:".contains($0) } == true
        let written = shown.split { !PromptBuilder.isWordCharacter($0) }.map(String.init)
        for (index, word) in written.enumerated() {
            guard word.count >= 2, word.first?.isUppercase == true else { continue }
            if index == 0, startsSentence, shown.first?.isLetter == true || shown.first?.isWhitespace == true { continue }
            if word.hasPrefix("I'") || word.hasPrefix("I\u{2019}") { continue }
            if caseText.range(of: word, options: .caseInsensitive) == nil { return word }
        }
        return nil
    }
}
