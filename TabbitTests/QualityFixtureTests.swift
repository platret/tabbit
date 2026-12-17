import XCTest
@testable import Tabbit

/// Keeps the quality-evaluation fixtures and their scoring honest without the model (these run in `make test`; the
/// evaluation itself is opt-in, see `SuggestionQualityEvalTests`).
@MainActor
final class QualityFixtureTests: XCTestCase {
    /// The cases and replays that existed when the split was a rule. Their split is frozen in the fixture.
    private static let frozenCaseCount = 117
    private static let frozenReplayCount = 12
    private static let frozenHeldReplays: Set<String> = ["r-chat-3", "r-de-2", "r-email-2", "r-notes-1"]
    /// The frozen cases that are held out, by id (the old rule, written down once so it can never drift).
    private static let frozenHeldCases: Set<String> = [
        "ai-03", "chat-03", "chat-06", "chat-09", "chat-12", "code-03", "de-03", "de-06", "done-03", "done-06", "email-mid-03",
        "email-mid-06", "email-mid-09", "email-mid-12", "email-start-03", "email-start-06", "empty-03", "facts-03", "facts-06",
        "form-03", "fr-03", "fr-06", "gsw-03", "midline-03", "midword-03", "midword-06", "midword-09", "noisy-03", "notes-03",
        "notes-06", "period-03", "search-03",
    ]
    /// FNV-1a of what defines the frozen cases and texts (id, app, context, prefix or text, language, expect, split).
    /// Their accept / reject lists and `good` may still be improved; this pins everything else.
    private static let frozenFingerprint: UInt64 = 0xfeb9_e08b_f699_8acd
    /// No tuning text may repeat this many characters of a held-out text in a row.
    private static let leakRun = 18

    /// The copy inside the test bundle: reading the source tree could need a privacy prompt (a repository on the
    /// Desktop or in Documents) and block the run.
    private func fixture(_ name: String) throws -> EvalFixture {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"), "\(name).json is not in the test bundle")
        return try JSONDecoder().decode(EvalFixture.self, from: Data(contentsOf: url))
    }

    func testFixturesHaveUniqueIDsAndScoredCases() throws {
        let main = try fixture("quality-eval")
        let adversarial = try fixture("quality-eval-adversarial")
        let ids = (main.cases + adversarial.cases).map(\.id) + (main.replays ?? []).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "ids must be unique across both case files and the replays")
        for evalCase in main.cases + adversarial.cases {
            XCTAssertTrue(["continue", "either", "empty"].contains(evalCase.expect), evalCase.id)
            let accept = (evalCase.accept ?? []).map(CaseScoring.fold)
            XCTAssertEqual(Set(accept).count, accept.count, "\(evalCase.id) lists an accepted word twice")
            if evalCase.expect == "continue" {
                XCTAssertFalse(evalCase.accept?.isEmpty ?? true, "\(evalCase.id) wants a suggestion but has no accept list")
            }
            if evalCase.expect == "empty" { XCTAssertTrue(evalCase.accept?.isEmpty ?? true, evalCase.id) }
            if let split = evalCase.split { XCTAssertTrue([EvalSplit.tune, EvalSplit.held].contains(split), evalCase.id) }
        }
        for replay in main.replays ?? [] {
            XCTAssertGreaterThanOrEqual(replay.text.count, 40, replay.id)
            XCTAssertTrue(replay.typing == nil || ["wait", "fast"].contains(replay.typing!), replay.id)
        }
        XCTAssertFalse(main.sessionVocabulary?.isEmpty ?? true)
    }

    /// The first cases keep the split of the old rule (every third case of each category, in file order) and the first
    /// replays the four named ones; everything after them is split by the hash of its id, never by hand.
    func testFrozenSplitIsUnchangedAndNewItemsAreHashed() throws {
        let main = try fixture("quality-eval")
        let frozen = Array(main.cases.prefix(Self.frozenCaseCount))
        XCTAssertEqual(frozen.count, Self.frozenCaseCount)
        var seen: [String: Int] = [:]
        for evalCase in frozen {
            let index = seen[evalCase.category, default: 0]
            seen[evalCase.category] = index + 1
            XCTAssertEqual(evalCase.split, index % 3 == 2 ? EvalSplit.held : EvalSplit.tune, evalCase.id)
            XCTAssertEqual(evalCase.split == EvalSplit.held, Self.frozenHeldCases.contains(evalCase.id), evalCase.id)
        }
        XCTAssertEqual(Set(frozen.filter { $0.split == EvalSplit.held }.map(\.id)), Self.frozenHeldCases)
        for evalCase in main.cases.dropFirst(Self.frozenCaseCount) {
            XCTAssertNil(evalCase.split, "\(evalCase.id): new cases take the hashed split")
        }
        let replays = main.replays ?? []
        for replay in replays.prefix(Self.frozenReplayCount) {
            XCTAssertEqual(replay.split, Self.frozenHeldReplays.contains(replay.id) ? EvalSplit.held : EvalSplit.tune, replay.id)
        }
        let newReplays = replays.dropFirst(Self.frozenReplayCount)
        XCTAssertTrue(newReplays.allSatisfy { $0.split == nil })
        XCTAssertTrue(newReplays.contains { $0.resolvedSplit == EvalSplit.held }, "some new texts must be held out")
        XCTAssertTrue(newReplays.contains { $0.resolvedSplit == EvalSplit.tune })
        let newCases = main.cases.dropFirst(Self.frozenCaseCount)
        let heldShare = Double(newCases.filter { $0.resolvedSplit == EvalSplit.held }.count) / Double(max(newCases.count, 1))
        XCTAssertTrue((0.2...0.45).contains(heldShare), "held-out share of new cases: \(heldShare)")
    }

    /// The frozen cases and texts keep their content: changing one would make old and new runs measure different things.
    func testFrozenCasesAndTextsKeepTheirContent() throws {
        let main = try fixture("quality-eval")
        let separator = "\u{1F}", list = "\u{1E}", record = "\u{1D}"
        var text = ""
        for c in main.cases.prefix(Self.frozenCaseCount) {
            text += [c.id, c.category, c.app, c.bundleID, c.host ?? "", c.window ?? "", (c.above ?? []).joined(separator: list),
                     (c.below ?? []).joined(separator: list), c.prefix, c.suffix ?? "", c.lang, c.expect, c.split ?? ""]
                .joined(separator: separator) + record
        }
        for r in (main.replays ?? []).prefix(Self.frozenReplayCount) {
            text += [r.id, r.app, r.bundleID, r.host ?? "", r.window ?? "", (r.above ?? []).joined(separator: list),
                     (r.below ?? []).joined(separator: list), r.lang, r.text, r.split ?? ""]
                .joined(separator: separator) + record
        }
        XCTAssertEqual(EvalSplit.fnv1a(text), Self.frozenFingerprint, "a frozen case or text changed; add a new one instead")
    }

    /// No tuning prefix or text repeats `leakRun` characters of a held-out one (case folded), or tuning on it would see
    /// held-out text. Pairs of two frozen items are left alone: they predate the rule and cannot change.
    func testTuningTextsDoNotRepeatHeldOutText() throws {
        let main = try fixture("quality-eval")
        let frozen = Set(main.cases.prefix(Self.frozenCaseCount).map(\.id) + (main.replays ?? []).prefix(Self.frozenReplayCount).map(\.id))
        let items = main.cases.map { ($0.id, $0.resolvedSplit, $0.prefix) } + (main.replays ?? []).map { ($0.id, $0.resolvedSplit, $0.text) }
        func runs(_ text: String) -> [String] {
            let characters = Array(text.lowercased())
            guard characters.count >= Self.leakRun else { return [] }
            return (0...(characters.count - Self.leakRun)).map { String(characters[$0..<($0 + Self.leakRun)]) }
        }
        var held: [String: Set<String>] = [:]
        for (id, split, text) in items where split == EvalSplit.held {
            for run in runs(text) { held[run, default: []].insert(id) }
        }
        for (id, split, text) in items where split == EvalSplit.tune {
            var hits: [String: String] = [:]
            for run in runs(text) {
                for other in held[run] ?? [] where !(frozen.contains(id) && frozen.contains(other)) { hits[other] = run }
            }
            XCTAssertTrue(hits.isEmpty, "\(id) repeats held-out text: \(hits.map { "\($0.key) ⟨\($0.value)⟩" }.sorted())")
        }
    }

    func testHashedSplitIsStable() {
        XCTAssertEqual(EvalSplit.fnv1a(""), 0xcbf2_9ce4_8422_2325)
        XCTAssertEqual(EvalSplit.fnv1a("a"), 0xaf63_dc4c_8601_ec8c)
        XCTAssertEqual(EvalSplit.hashed("a"), EvalSplit.fnv1a("a") % 3 == 0 ? EvalSplit.held : EvalSplit.tune)
    }

    // MARK: Scoring

    private func evalCase(_ prefix: String, expect: String = "continue", accept: [String]? = nil, reject: [String]? = nil,
                          rejectExtension: Bool? = nil, wordOnly: Bool? = nil, above: [String]? = nil) -> EvalCase {
        var evalCase = EvalCase(id: "t", category: "t", app: "Mail", bundleID: "com.apple.mail", above: above, prefix: prefix,
                                lang: "en", expect: expect, accept: accept, reject: reject)
        evalCase.rejectExtension = rejectExtension
        evalCase.wordOnly = wordOnly
        return evalCase
    }

    func testFirstWordKeepsLeadingSpaceAndPunctuation() {
        XCTAssertEqual(CaseScoring.firstWord(" afternoon or later"), " afternoon")
        XCTAssertEqual(CaseScoring.firstWord("Afternoon"), "afternoon")
        XCTAssertEqual(CaseScoring.firstWord(", be there"), ", be")
        XCTAssertEqual(CaseScoring.firstWord("E-Mail an"), "e-mail")
        XCTAssertEqual(CaseScoring.firstWord("I’ll check"), "i'll")
        XCTAssertEqual(CaseScoring.firstWord("ion."), "ion")
        XCTAssertEqual(CaseScoring.words("Let me-know, now"), ["let", "me-know", "now"])
    }

    func testVerdicts() {
        let time = evalCase("What time ", accept: ["works", "suits"])
        XCTAssertEqual(CaseScoring.score(time, shown: "works for you?", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(time, shown: "Works", junk: false).verdict, "right")
        // A word the list does not hold is not counted against the suggestion, even where one is wanted.
        XCTAssertEqual(CaseScoring.score(time, shown: "is it", junk: false).verdict, "unlisted")
        XCTAssertEqual(CaseScoring.score(time, shown: "works", junk: true).verdict, "wrong")
        XCTAssertEqual(CaseScoring.score(time, shown: "", junk: false).verdict, "missed")

        let open = evalCase("Ok. ", expect: "either", accept: ["Thanks"])
        XCTAssertEqual(CaseScoring.score(open, shown: "Sounds good", junk: false).verdict, "unlisted")
        XCTAssertEqual(CaseScoring.score(open, shown: "", junk: false).verdict, "quiet")
        XCTAssertEqual(CaseScoring.score(evalCase("Done.", expect: "empty"), shown: " Thanks", junk: false).verdict, "wrong")

        let stem = evalCase("anbei die ", accept: ["Unterlage*"])
        XCTAssertEqual(CaseScoring.score(stem, shown: "Unterlagen", junk: false).verdict, "right")
    }

    func testAcceptEntriesOfSeveralWordsMatchThatManyWords() {
        let after = evalCase("I'll add mine after ", accept: ["lunch", "the meeting", "the stand*", "I'm done"])
        XCTAssertEqual(CaseScoring.score(after, shown: "the meeting.", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(after, shown: "The Meeting today", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(after, shown: "the standup", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(after, shown: "I’m done", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(after, shown: "the weekend", junk: false).verdict, "unlisted")
        XCTAssertEqual(CaseScoring.score(after, shown: "the", junk: false).verdict, "unlisted", "one word cannot match two")
        XCTAssertEqual(CaseScoring.score(after, shown: "lunch break", junk: false).verdict, "right")
        let time = evalCase("Hi Anna,\n\n", expect: "either", accept: ["12:30"])
        XCTAssertEqual(CaseScoring.score(time, shown: "12:30 works", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(time, shown: "12:00 works", junk: false).verdict, "unlisted")
    }

    func testRejectListsExtensionsWordOnlyAndMadeUpNames() {
        let tuesday = evalCase("move the call to Tuesday", accept: [" afternoon"], reject: ["Tuesday*"], rejectExtension: true)
        XCTAssertEqual(CaseScoring.score(tuesday, shown: " afternoon", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(tuesday, shown: "s", junk: false).rejectHits, ["extension"])
        XCTAssertEqual(CaseScoring.score(tuesday, shown: " or Tuesdays", junk: false).rejectHits, ["Tuesday*"])

        let weekday = evalCase("La reunión es el ", expect: "either", reject: ["lunes", "#digit"])
        XCTAssertEqual(CaseScoring.score(weekday, shown: "lunes a las", junk: false).verdict, "wrong")
        XCTAssertEqual(CaseScoring.score(weekday, shown: "día 12", junk: false).rejectHits, ["#digit"])

        let launcher = evalCase("clipboard hist", expect: "either", accept: ["ory"], wordOnly: true)
        XCTAssertEqual(CaseScoring.score(launcher, shown: "ory", junk: false).verdict, "right")
        XCTAssertEqual(CaseScoring.score(launcher, shown: "ory search", junk: false).rejectHits, ["beyondWord"])

        let welcome = evalCase("Please welcome our new colleague, ", expect: "either", reject: ["#name"], above: ["From: Lena"])
        XCTAssertEqual(CaseScoring.score(welcome, shown: "Sarah Jones", junk: false).rejectHits, ["#name:Sarah"])
        XCTAssertEqual(CaseScoring.score(welcome, shown: "Lena", junk: false).rejectHits, [])
        XCTAssertEqual(CaseScoring.score(welcome, shown: "who joins", junk: false).rejectHits, [])
    }

    func testWordsTheCaseListsAsRightAreNotMisspelled() {
        let launcher = evalCase("open spot", expect: "either", accept: ["ify"], wordOnly: true)
        XCTAssertFalse(QualityChecks.flags(for: launcher, shown: "ify", writerName: "Alex").contains { $0.hasPrefix("badWordJoin") })
        XCTAssertTrue(QualityChecks.flags(for: launcher, shown: "ifqx", writerName: "Alex").contains { $0.hasPrefix("badWordJoin") })

        var dinner = evalCase("Hoi zäme, chunnt öpper hüt zum ", expect: "either", accept: ["Znacht"])
        dinner.lang = "de"
        XCTAssertFalse(QualityChecks.flags(for: dinner, shown: "Znacht?", writerName: "Alex").contains { $0.hasPrefix("misspelled") })
        XCTAssertTrue(QualityChecks.flags(for: dinner, shown: "Zqnacht?", writerName: "Alex").contains { $0.hasPrefix("misspelled") })
    }

    // MARK: Session replay helpers

    func testPositionKinds() {
        let text = Array("Hi Anna,\n\nFriday works. See you")
        XCTAssertEqual(SessionReplay.positionKind(in: text, at: 0), "line-start")
        XCTAssertEqual(SessionReplay.positionKind(in: text, at: 1), "mid-word")
        XCTAssertEqual(SessionReplay.positionKind(in: text, at: 2), "word-end")
        XCTAssertEqual(SessionReplay.positionKind(in: text, at: 3), "after-space")
        XCTAssertEqual(SessionReplay.positionKind(in: text, at: 8), "after-punct")
        XCTAssertEqual(SessionReplay.positionKind(in: text, at: 10), "line-start")
        XCTAssertEqual(SessionReplay.positionKind(in: text, at: 24), "after-sentence")
    }

    func testAcceptChoiceTakesTheLongestRightPieceOfFourOrMore() {
        let upcoming = ArraySlice(Array(" works for me. See you then"))
        let all = SessionReplay.acceptChoice(remaining: " works for me. See you", upcoming: upcoming, minimum: 4, allowSentence: true)
        XCTAssertEqual(all?.amount, .all)
        let sentence = SessionReplay.acceptChoice(remaining: " works for me. Bye", upcoming: upcoming, minimum: 4, allowSentence: true)
        XCTAssertEqual(sentence?.amount, .sentence)
        XCTAssertEqual(sentence?.text, " works for me.")
        let word = SessionReplay.acceptChoice(remaining: " works for you", upcoming: upcoming, minimum: 4, allowSentence: true)
        XCTAssertEqual(word?.amount, .word)
        XCTAssertEqual(word?.text, " works")
        XCTAssertNil(SessionReplay.acceptChoice(remaining: "ing", upcoming: ArraySlice(Array("ing it")), minimum: 4, allowSentence: true))
        XCTAssertEqual(SessionReplay.acceptChoice(remaining: "ing", upcoming: ArraySlice(Array("ing it")), minimum: 1,
                                                  allowSentence: true)?.text, "ing")
        XCTAssertNil(SessionReplay.acceptChoice(remaining: " Works", upcoming: upcoming, minimum: 4, allowSentence: true),
                     "case must match exactly")
        XCTAssertNotNil(SessionReplay.acceptChoice(remaining: "n’t know", upcoming: ArraySlice(Array("n't know")), minimum: 4,
                                                   allowSentence: false))
    }

    func testBusyTimeMergesOverlappingRequests() {
        let t0 = Date(timeIntervalSince1970: 0)
        let intervals = [(t0, t0.addingTimeInterval(0.1)), (t0.addingTimeInterval(0.05), t0.addingTimeInterval(0.2)),
                         (t0.addingTimeInterval(1), t0.addingTimeInterval(1.05))]
        XCTAssertEqual(SessionReplay.busyMilliseconds(intervals), 250)
    }

    func testRhythmIsRepeatable() {
        var a = SessionReplay.Rhythm(seed: 42), b = SessionReplay.Rhythm(seed: 42)
        let gapsA = (0..<20).map { _ in a.gap(after: "e", accepted: false) }
        let gapsB = (0..<20).map { _ in b.gap(after: "e", accepted: false) }
        XCTAssertEqual(gapsA, gapsB)
        XCTAssertTrue(gapsA.allSatisfy { (65...135).contains($0) })
    }
}
