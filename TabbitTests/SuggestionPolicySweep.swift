import Foundation
import XCTest
@testable import Tabbit

/// Offline tuning of `SuggestionPolicy.Thresholds` on a shadow evaluation run (see `SuggestionQualityEvalTests`).
///
/// A shadow run stores every completion's tokens and scores with the permissive policy. Because the policy only ever
/// cuts text, replaying those tokens through the real `ContinuationFilter` with another policy gives exactly what that
/// policy would show, without running the model again.
///
/// The fixture is split once into a tuning part and a held-out part that the search never sees (`EvalSplit`): the
/// first cases and replays keep the split written into the fixture (every third case of each category, four of the
/// twelve original typing replays), later ones fall on a side by a hash of their id.
@MainActor
enum PolicySweep {
    /// `from` to `through` in steps of `by`, plus 0.95 for the show thresholds' top end.
    static func grid(_ from: Float, _ through: Float, by step: Float = 0.1) -> [Float] {
        var values = stride(from: from, through: through + 0.001, by: step).map { ($0 * 100).rounded() / 100 }
        if through >= 0.95, !values.contains(0.95) { values.append(0.95) }
        return values
    }

    /// The original held-out replays, for shadow runs of replays the fixture no longer has.
    static let heldOutReplays: Set<String> = ["r-chat-3", "r-de-2", "r-email-2", "r-notes-1"]
    /// The engine's default word limit (`Preferences.suggestionLength`).
    nonisolated static let userCap = 4

    // MARK: Inputs

    struct ShadowReport: Decodable {
        var cases: [ShadowCase]
        var replay: [ShadowStep]
    }

    struct ShadowCase: Decodable {
        var id: String
        var category: String
        var shown: String
        var traceRequest: TracedRequest?
        var trace: CompletionTrace?
    }

    struct ShadowStep: Decodable {
        var replay: String
        var position: Int
        var actual: String
        var shown: String
        var traceRequest: TracedRequest?
        var trace: CompletionTrace?
    }

    struct BaselineReport: Decodable {
        struct Step: Decodable { var replay: String; var shown: String; var actual: String }
        struct Case: Decodable { var id: String; var shown: String }
        var cases: [Case]
        var replay: [Step]
    }

    struct Judgment: Decodable { var verdict: String }

    struct Fixture: Decodable {
        var cases: [EvalCase]
        var replays: [ReplayText]?
    }

    // MARK: Setting under test

    struct Setting {
        var thresholds: SuggestionPolicy.Thresholds
        /// `RequestGate.modelRejection` (line start, finished text, fewer than two words).
        var gate = true
    }

    struct Metrics {
        var steps = 0, stepsShown = 0, wordsShown = 0, correctWords = 0, firstWordRight = 0
        var cases = 0, casesShown = 0, casesJunk = 0, goodTotal = 0, goodShown = 0, emptyTotal = 0, emptyCorrect = 0
        var caseWords = 0
        /// Fixed cases with the caret inside a word ("presentat|"), and how many of them still get a suggestion.
        var midWordTotal = 0, midWordShown = 0
        /// Fixed cases scored against their own accept / reject lists (`CaseScoring`).
        var caseRight = 0, caseWrong = 0

        var wordPrecision: Double { wordsShown == 0 ? 0 : Double(correctWords) / Double(wordsShown) }
        var firstWordPrecision: Double { stepsShown == 0 ? 0 : Double(firstWordRight) / Double(stepsShown) }
        var shownRate: Double { steps == 0 ? 0 : Double(stepsShown) / Double(steps) }
        var junkRate: Double { casesShown == 0 ? 0 : Double(casesJunk) / Double(casesShown) }
        var goodKeptRate: Double { goodTotal == 0 ? 1 : Double(goodShown) / Double(goodTotal) }
        var midWordShownRate: Double { midWordTotal == 0 ? 1 : Double(midWordShown) / Double(midWordTotal) }
        var meanWords: Double {
            let shown = stepsShown + casesShown
            return shown == 0 ? 0 : Double(wordsShown + caseWords) / Double(shown)
        }
    }

    // MARK: Run

    static func run(environment: [String: String]) throws {
        func url(_ key: String) throws -> URL {
            guard let path = environment[key] else { throw XCTSkip("Set \(key)") }
            return URL(fileURLWithPath: path)
        }
        let shadow = try JSONDecoder().decode(ShadowReport.self, from: Data(contentsOf: url("TABBIT_QUALITY_SWEEP_IN")))
        let baseline = try JSONDecoder().decode(BaselineReport.self, from: Data(contentsOf: url("TABBIT_QUALITY_SWEEP_BASELINE")))
        let judgments = try JSONDecoder().decode([String: Judgment].self, from: Data(contentsOf: url("TABBIT_QUALITY_SWEEP_JUDGMENTS")))
        let outURL = try url("TABBIT_QUALITY_SWEEP_OUT")
        // The test bundle's copy by default: reading the source tree may need a privacy prompt.
        let fixtureURL = try environment["TABBIT_QUALITY_SWEEP_FIXTURE"].map { URL(fileURLWithPath: $0) }
            ?? XCTUnwrap(Bundle(for: SuggestionQualityEvalTests.self).url(forResource: "quality-eval", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixtureURL))
        let sweep = Sweeper(shadow: shadow, fixture: fixture.cases, replays: fixture.replays ?? [], judgments: judgments)

        let baselineTune = sweep.baselineCorrectWords(baseline, heldOut: false)
        let baselineHeld = sweep.baselineCorrectWords(baseline, heldOut: true)
        print("[sweep] baseline correct words: tune \(baselineTune), held-out \(baselineHeld)")

        // Constraints of the search (see plan.md), each overridable for exploring the trade-off.
        func limit(_ key: String, _ fallback: Double) -> Double { environment[key].flatMap(Double.init) ?? fallback }
        let minRightWords = limit("TABBIT_QUALITY_SWEEP_MIN_RIGHT", 0.60)
        let maxJunk = limit("TABBIT_QUALITY_SWEEP_MAX_JUNK", 0.05)
        let minGoodKept = limit("TABBIT_QUALITY_SWEEP_MIN_GOOD", 0.85)
        let minMidWord = limit("TABBIT_QUALITY_SWEEP_MIN_MIDWORD", 0.85)
        print(String(format: "[sweep] constraints: right words ≥ %.0f%% of baseline, junk ≤ %.0f%%, judged-good kept ≥ %.0f%%, mid-word cases shown ≥ %.0f%%",
                     minRightWords * 100, maxJunk * 100, minGoodKept * 100, minMidWord * 100))

        var rows: [String] = [Sweeper.csvHeader]
        func score(_ setting: Setting) -> (Double, Metrics) {
            let tune = sweep.metrics(setting, heldOut: false)
            var violation = 0.0
            violation += max(0, minRightWords * Double(baselineTune) - Double(tune.correctWords)) / Double(max(baselineTune, 1))
            violation += max(0, tune.junkRate - maxJunk)
            violation += max(0, minGoodKept - tune.goodKeptRate)
            violation += max(0, minMidWord - tune.midWordShownRate)
            rows.append(Sweeper.csvRow(setting, tune: tune, held: nil, violation: violation))
            return (violation > 0 ? -violation : tune.wordPrecision, tune)
        }

        let floatAxes: [(String, WritableKeyPath<SuggestionPolicy.Thresholds, Float>, [Float])] = [
            ("midWord", \.midWord, Self.grid(0.2, 0.95)),
            ("afterWord", \.afterWord, Self.grid(0.2, 0.95)),
            ("afterSpace", \.afterSpace, Self.grid(0.2, 0.95)),
            ("afterClause", \.afterClause, Self.grid(0.2, 0.95)),
            ("sentenceStart", \.sentenceStart, Self.grid(0.2, 0.95)),
            ("midLineExtra", \.midLineExtra, [0, 0.05, 0.1, 0.15, 0.2]),
            ("nextWord", \.nextWord, Self.grid(0.3, 0.95, by: 0.05)),
            ("afterDanglingWord", \.afterDanglingWord, Self.grid(0.3, 0.95, by: 0.05)),
            ("runningProduct", \.runningProduct, Self.grid(0.2, 0.7, by: 0.05)),
            ("minimumToken", \.minimumToken, [0, 0.1, 0.2, 0.25, 0.3, 0.4]),
            ("firstTokenMargin", \.firstTokenMargin, [0, 0.05, 0.1, 0.2]),
            ("clauseCrossing", \.clauseCrossing, [0.6, 0.75, 0.9]),
            ("allowedMass", \.allowedMass, [0, 0.0001]),
        ]
        let guardAxes: [(String, SuggestionGuard.Rules)] = [
            ("markup", .markup), ("emoji", .emoji), ("specifics", .specifics), ("unknownNames", .unknownNames),
            ("repetition", .repetition), ("contextCopy", .contextCopy), ("namesInLists", .namesInLists),
        ]
        func parse(_ spec: String) -> Setting {
            var setting = Setting(thresholds: .default)
            for pair in spec.split(separator: ",") {
                let parts = pair.split(separator: "=").map(String.init)
                guard parts.count == 2 else { continue }
                if parts[0] == "gate" { setting.gate = parts[1] == "1"; continue }
                if parts[0] == "guards" { setting.thresholds.guards = SuggestionGuard.Rules(rawValue: Int(parts[1]) ?? 63); continue }
                // "midLineSilent=none" or "midLineSilent=afterWord+sentenceStart".
                if parts[0] == "midLineSilent" {
                    setting.thresholds.midLineSilent = Set(parts[1].split(separator: "+").compactMap { CaretPosition.Kind(rawValue: String($0)) })
                    continue
                }
                if let axis = floatAxes.first(where: { $0.0 == parts[0] }), let value = Float(parts[1]) {
                    setting.thresholds[keyPath: axis.1] = value
                }
            }
            return setting
        }
        // Named settings to compare as they are ("label:key=value,…;label:…").
        let candidates: [(String, Setting)] = (environment["TABBIT_QUALITY_SWEEP_CANDIDATES"] ?? "")
            .split(separator: ";").compactMap { item in
                let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
                return parts.count == 2 ? (parts[0], parse(parts[1])) : nil
            }

        // Coordinate search from each starting point; the best feasible result on the tuning part wins.
        let starts = [Setting(thresholds: .default)] + candidates.map(\.1)
        var best = starts[0]
        var bestScore = -Double.infinity
        for (startIndex, start) in starts.enumerated() where environment["TABBIT_QUALITY_SWEEP_SEARCH"] != "0" {
            var current = start
            var (currentScore, _) = score(current)
            for pass in 1...4 {
                let before = currentScore
                for (name, path, values) in floatAxes {
                    for value in values {
                        var candidate = current
                        candidate.thresholds[keyPath: path] = value
                        let (candidateScore, _) = score(candidate)
                        if candidateScore > currentScore + 1e-9 {
                            current = candidate
                            currentScore = candidateScore
                            print("[sweep] start \(startIndex) pass \(pass) \(name)=\(value) → \(String(format: "%.4f", candidateScore))")
                        }
                    }
                }
                for (name, rule) in guardAxes {
                    var candidate = current
                    if candidate.thresholds.guards.contains(rule) { candidate.thresholds.guards.remove(rule) } else { candidate.thresholds.guards.insert(rule) }
                    let (candidateScore, _) = score(candidate)
                    if candidateScore > currentScore + 1e-9 {
                        current = candidate
                        currentScore = candidateScore
                        print("[sweep] start \(startIndex) pass \(pass) guard \(name) → \(candidate.thresholds.guards.contains(rule)) → \(String(format: "%.4f", candidateScore))")
                    }
                }
                var flipped = current
                flipped.gate.toggle()
                let (flippedScore, _) = score(flipped)
                if flippedScore > currentScore + 1e-9 {
                    current = flipped
                    currentScore = flippedScore
                    print("[sweep] start \(startIndex) pass \(pass) gate=\(flipped.gate) → \(String(format: "%.4f", flippedScore))")
                }
                if currentScore <= before + 1e-9 { break }
            }
            print("[sweep] start \(startIndex) ends at \(String(format: "%.4f", currentScore)): " + Sweeper.describe(current))
            if currentScore > bestScore {
                best = current
                bestScore = currentScore
            }
        }

        let reported = [("default", Setting(thresholds: .default)), ("best", best),
                        ("permissive@4", Setting(thresholds: .permissiveAtUserCap, gate: false))] + candidates
        for (label, setting) in reported {
            let tune = sweep.metrics(setting, heldOut: false)
            let held = sweep.metrics(setting, heldOut: true)
            rows.append(Sweeper.csvRow(setting, tune: tune, held: held, violation: 0, label: label))
            print("[sweep] \(label): " + Sweeper.describe(setting))
            print("[sweep]   tune     " + Sweeper.describe(tune, baselineCorrect: baselineTune))
            print("[sweep]   held-out " + Sweeper.describe(held, baselineCorrect: baselineHeld))
        }
        try rows.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
        let dumpURL = outURL.deletingPathExtension().appendingPathExtension("cases.txt")
        let dump = reported.flatMap { ["", "# \($0.0)"] + sweep.dump($0.1) }
        try dump.joined(separator: "\n").write(to: dumpURL, atomically: true, encoding: .utf8)
        print("[sweep] \(rows.count - 1) settings → \(outURL.path)")
    }
}

extension SuggestionPolicy.Thresholds {
    /// Everything through, at the user's word cap (a stand-in for the old behaviour).
    static var permissiveAtUserCap: Self {
        var thresholds = Self.permissive
        thresholds.maxWordsOverride = PolicySweep.userCap
        return thresholds
    }
}

@MainActor
private final class Sweeper {
    let shadow: PolicySweep.ShadowReport
    let casesByID: [String: EvalCase]
    let judgments: [String: PolicySweep.Judgment]
    let heldOutCases: Set<String>
    let replaySplits: [String: String]
    private var flagCache: [String: Bool] = [:]

    init(shadow: PolicySweep.ShadowReport, fixture: [EvalCase], replays: [ReplayText], judgments: [String: PolicySweep.Judgment]) {
        self.shadow = shadow
        casesByID = Dictionary(uniqueKeysWithValues: fixture.map { ($0.id, $0) })
        self.judgments = judgments
        heldOutCases = Set(fixture.filter { $0.resolvedSplit == EvalSplit.held }.map(\.id))
        replaySplits = Dictionary(uniqueKeysWithValues: replays.map { ($0.id, $0.resolvedSplit) })
    }

    func isHeldOut(replay: String) -> Bool {
        replaySplits[replay].map { $0 == EvalSplit.held } ?? PolicySweep.heldOutReplays.contains(replay)
    }

    func suggestion(trace: CompletionTrace?, request: TracedRequest?, setting: PolicySweep.Setting) -> String {
        explain(trace: trace, request: request, setting: setting).text
    }

    /// The suggestion and why it ended.
    func explain(trace: CompletionTrace?, request: TracedRequest?, setting: PolicySweep.Setting) -> (text: String, why: String) {
        guard let trace, let request else { return ("", "not asked") }
        if setting.gate, let rejection = RequestGate.modelRejection(prefix: request.prefix, suffix: request.suffix) { return ("", "gate:\(rejection.rawValue)") }
        var filter = ContinuationFilter(request: request.request(maxWords: PolicySweep.userCap), healing: trace.healing,
                                        thresholds: setting.thresholds, scored: true)
        var text = ""
        let verbose = ProcessInfo.processInfo.environment["TABBIT_QUALITY_SWEEP_VERBOSE"].map { !$0.isEmpty && request.prefix.hasSuffix($0) } ?? false
        for step in trace.steps {
            let output = filter.feed(step.text, score: step.score)
            if verbose { print("[sweep]   feed ⟨\(step.text)⟩ p=\(step.score.p) → ⟨\(output.text)⟩ finished=\(output.isFinished) \(filter.stopReason?.rawValue ?? "")") }
            text += output.text
            if output.isFinished { break }
        }
        if !filter.isFinished { text += filter.finish(endOfText: trace.endOfText).text }
        let why = (filter.stopReason?.rawValue ?? "?") + (filter.stoppedBy.map { ":\($0.rawValue)" } ?? "")
        return (CompletionCleaner.clean(text, prefix: request.prefix, suffix: request.suffix)?.text ?? "", why)
    }

    /// One line per fixed case: verdict, what was shown at baseline (shadow, uncut) and with `setting`, and why.
    func dump(_ setting: PolicySweep.Setting) -> [String] {
        shadow.cases.map { result in
            let (text, why) = explain(trace: result.trace, request: result.traceRequest, setting: setting)
            let verdict = judgments[result.id]?.verdict ?? "-"
            let split = heldOutCases.contains(result.id) ? "H" : "T"
            let firstWord = result.trace.map { Self.firstWordScore($0) } ?? -1
            return "\(split) \(result.id) [\(verdict)] p1=\(String(format: "%.2f", firstWord)) …\(result.traceRequest?.prefix.suffix(30).replacingOccurrences(of: "\n", with: "⏎") ?? "")⟨\(text)⟩ \(why) | shadow ⟨\(result.shown)⟩"
        }
    }

    /// The product of the scores up to the end of the first word (for reading dumps).
    static func firstWordScore(_ trace: CompletionTrace) -> Float {
        var p: Float = 1
        var seen = false
        for step in trace.steps {
            if seen, step.text.first?.isWhitespace == true { break }
            p *= step.score.p
            if step.text.contains(where: { !$0.isWhitespace }) { seen = true }
        }
        return p
    }

    func metrics(_ setting: PolicySweep.Setting, heldOut: Bool) -> PolicySweep.Metrics {
        var metrics = PolicySweep.Metrics()
        for step in shadow.replay where isHeldOut(replay: step.replay) == heldOut {
            metrics.steps += 1
            let shown = suggestion(trace: step.trace, request: step.traceRequest, setting: setting)
            guard !shown.isEmpty else { continue }
            metrics.stepsShown += 1
            metrics.wordsShown += WordChunker.wordCount(shown)
            metrics.correctWords += Self.correctWords(shown: shown, actual: step.actual)
            if Self.firstWordCorrect(shown: shown, actual: step.actual) { metrics.firstWordRight += 1 }
        }
        for result in shadow.cases where heldOutCases.contains(result.id) == heldOut {
            guard let evalCase = casesByID[result.id] else { continue }
            metrics.cases += 1
            let shown = suggestion(trace: result.trace, request: result.traceRequest, setting: setting)
            let verdict = judgments[result.id]?.verdict
            if verdict == "good" { metrics.goodTotal += 1 }
            if evalCase.category == "mid-word" { metrics.midWordTotal += 1 }
            if evalCase.expect == "empty" {
                metrics.emptyTotal += 1
                if shown.isEmpty { metrics.emptyCorrect += 1 }
            }
            guard !shown.isEmpty else { continue }
            metrics.casesShown += 1
            metrics.caseWords += WordChunker.wordCount(shown)
            if verdict == "good" { metrics.goodShown += 1 }
            if evalCase.category == "mid-word" { metrics.midWordShown += 1 }
            let junk = isJunk(evalCase, shown)
            if junk { metrics.casesJunk += 1 }
            switch CaseScoring.score(evalCase, shown: shown, junk: junk).verdict {
            case "right": metrics.caseRight += 1
            case "wrong": metrics.caseWrong += 1
            default: break
            }
        }
        return metrics
    }

    private func isJunk(_ evalCase: EvalCase, _ shown: String) -> Bool {
        let key = evalCase.id + "\u{0}" + shown
        if let cached = flagCache[key] { return cached }
        let flags = QualityChecks.flags(for: evalCase, shown: shown, writerName: "Alex")
        let junk = flags.contains { QualityChecks.badFlags.contains(QualityChecks.flagName($0)) }
        flagCache[key] = junk
        return junk
    }

    func baselineCorrectWords(_ baseline: PolicySweep.BaselineReport, heldOut: Bool) -> Int {
        baseline.replay.filter { isHeldOut(replay: $0.replay) == heldOut && !$0.shown.isEmpty }
            .map { Self.correctWords(shown: $0.shown, actual: $0.actual) }.reduce(0, +)
    }

    // MARK: Scoring (same rules as report.py and ReplayStep)

    private static func fold(_ text: String) -> [Character] {
        Array(text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'"))
    }

    /// How many shown words, from the start, are exactly what was typed next.
    static func correctWords(shown: String, actual: String) -> Int {
        let s = fold(shown), a = fold(actual)
        var index = 0, count = 0
        while index < s.count {
            while index < s.count, s[index].isWhitespace { index += 1 }
            if index >= s.count { break }
            while index < s.count, !s[index].isWhitespace { index += 1 }
            let end = index
            if a.count < end || Array(a[0..<end]) != Array(s[0..<end]) { break }
            if end < a.count, a[end].isLetter || a[end].isNumber { break }
            count += 1
        }
        return count
    }

    static func firstWordCorrect(shown: String, actual: String) -> Bool {
        let actualFolded = String(fold(actual))
        let chunk = String(fold(String(WordChunker.nextChunk(of: shown))))
        var word = chunk
        while let last = word.last, !(last.isLetter || last.isNumber) { word.removeLast() }
        return !shown.isEmpty && actualFolded.hasPrefix(word.isEmpty ? chunk : word)
    }

    // MARK: Output

    static let csvHeader = "label,gate,midWord,afterWord,afterSpace,afterClause,sentenceStart,midLineExtra,midLineSilent,nextWord,runningProduct,"
        + "minimumToken,firstTokenMargin,clauseCrossing,allowedMass,guards,violation,"
        + "tune_shownRate,tune_wordPrecision,tune_firstWordPrecision,tune_correctWords,tune_junkRate,tune_goodKept,tune_emptyCorrect,tune_meanWords,tune_caseRight,tune_caseWrong,"
        + "held_shownRate,held_wordPrecision,held_firstWordPrecision,held_correctWords,held_junkRate,held_goodKept,held_emptyCorrect,held_meanWords,held_caseRight,held_caseWrong"

    static func csvRow(_ setting: PolicySweep.Setting, tune: PolicySweep.Metrics, held: PolicySweep.Metrics?,
                       violation: Double, label: String = "") -> String {
        let t = setting.thresholds
        func m(_ x: PolicySweep.Metrics?) -> [String] {
            guard let x else { return Array(repeating: "", count: 10) }
            return [String(format: "%.4f", x.shownRate), String(format: "%.4f", x.wordPrecision),
                    String(format: "%.4f", x.firstWordPrecision), "\(x.correctWords)", String(format: "%.4f", x.junkRate),
                    String(format: "%.4f", x.goodKeptRate), "\(x.emptyCorrect)/\(x.emptyTotal)", String(format: "%.2f", x.meanWords),
                    "\(x.caseRight)", "\(x.caseWrong)"]
        }
        let values: [String] = [label, "\(setting.gate)"] + [t.midWord, t.afterWord, t.afterSpace, t.afterClause, t.sentenceStart,
                                                             t.midLineExtra].map { String(format: "%.4g", $0) }
            + [silentMidLine(t)]
            + [t.nextWord, t.runningProduct, t.minimumToken, t.firstTokenMargin, t.clauseCrossing, t.allowedMass].map { String(format: "%.4g", $0) }
            + ["\(t.guards.rawValue)", String(format: "%.4f", violation)] + m(tune) + m(held)
        return values.joined(separator: ",")
    }

    /// The mid-line positions where nothing is shown (`Thresholds.midLineSilent`), "none" when there are none.
    static func silentMidLine(_ t: SuggestionPolicy.Thresholds) -> String {
        t.midLineSilent.isEmpty ? "none" : t.midLineSilent.map(\.rawValue).sorted().joined(separator: "+")
    }

    static func describe(_ setting: PolicySweep.Setting) -> String {
        let t = setting.thresholds
        return String(format: "gate %@ midWord %.2f afterWord %.2f afterSpace %.2f afterClause %.2f sentenceStart %.2f midLine+%.2f "
                      + "silent %@ next %.2f afterDangling %.2f running %.2f minTok %.2f margin %.2f clause %.2f mass %.4g guards %d",
                      setting.gate ? "on" : "off", t.midWord, t.afterWord, t.afterSpace, t.afterClause, t.sentenceStart, t.midLineExtra,
                      silentMidLine(t), t.nextWord, t.afterDanglingWord, t.runningProduct, t.minimumToken, t.firstTokenMargin, t.clauseCrossing, t.allowedMass, t.guards.rawValue)
    }

    static func describe(_ m: PolicySweep.Metrics, baselineCorrect: Int) -> String {
        String(format: "replays: shown %.0f%% (%d/%d), word precision %.0f%% (%d/%d), first word right %.0f%%, right words %d (%.0f%% of baseline %d) · "
               + "cases: shown %d/%d, junk %.0f%%, judged-good kept %.0f%% (%d/%d), mid-word shown %d/%d, empty correct %d/%d, "
               + "scored right %d wrong %d · mean words %.2f",
               m.shownRate * 100, m.stepsShown, m.steps, m.wordPrecision * 100, m.correctWords, m.wordsShown, m.firstWordPrecision * 100,
               m.correctWords, Double(m.correctWords) / Double(max(baselineCorrect, 1)) * 100, baselineCorrect,
               m.casesShown, m.cases, m.junkRate * 100, m.goodKeptRate * 100, m.goodShown, m.goodTotal, m.midWordShown, m.midWordTotal,
               m.emptyCorrect, m.emptyTotal, m.caseRight, m.caseWrong, m.meanWords)
    }
}
