import AppKit
import XCTest
@testable import Tabbit

/// Session replay: one whole text typed into one `CompletionEngine`, key by key, by a simulated user, with the real
/// model behind it (part of `SuggestionQualityEvalTests`). Unlike the keystroke-by-keystroke replays (a fresh engine
/// for every prefix), this measures what typing feels like: the ghost that follows the typing, chained suggestions
/// after an accept, typing through a ghost, ghosts that are replaced on the spot, typo fixes (on, as shipped) and the
/// time to each ghost.
///
/// The simulated user types the text exactly, never presses Delete, and takes a piece of the ghost with one key when
/// it is exactly what they are about to type and at least `Options.minAccept` characters long (a leading space
/// counts): the whole ghost (`), the rest of its sentence (→) or its next word (Tab), whichever is longest. Typo fixes
/// are never taken (the text has no typos the writer wants fixed). In "wait" typing (the default) the user looks at
/// the field only once the engine is idle, so every request is answered and the run is repeatable; in "fast" typing
/// keys come at a seeded rhythm whatever the model is doing.
///
/// A completion ghost counts as used when a piece of it was accepted, or when its whole first chunk was typed through:
/// everything up to the first whitespace after its first word, attached punctuation included ("orrow." is not used
/// when the text goes on "orrow and"). Ghosts that went unused although their first word was right apart from case or
/// attached punctuation are counted on their own (`nearMisses`).
///
/// Typo-fix ghosts depend on the Mac's spell checker (its languages and learned words), not on the model, and the texts
/// hold no typos the writer wants fixed; they are counted apart from the prediction numbers (`typoGhosts`,
/// `wrongTypo`, `typoBlinks`) and their key-to-ghost times are left out of `latenciesMs`.
///
/// Settings are the shipped defaults (typo fixes on, four words, no trigger delay, arrow accepts on), plus the
/// writer's name, Swiss spelling and the fixture's small made-up vocabulary.
@MainActor
final class SessionReplay {
    struct Options {
        var writerName: String
        var swissSpelling: Bool
        var vocabulary: [String]
        /// The shortest piece the simulated user takes, leading space included.
        var minAccept = 4
        /// "wait" typing: the engine is idle once nothing has happened for this long and no request is running.
        var quiet: Duration = .milliseconds(50)
        /// Print every request (the action it followed, the end of its prefix, what the model said) after the run.
        var trace = false
    }

    enum Amount: String { case word, sentence, all }

    let replay: ReplayText
    let backend: RecordingBackend
    let options: Options

    private let target: [Character]
    private let preferences: Preferences
    private let suiteName = "SessionReplay-\(UUID().uuidString)"
    private let focus: SessionFocus
    private let presenter = SessionPresenter()
    private let monitor = FakeKeyMonitor()
    private let inserter: SessionInserter
    private let engine: CompletionEngine

    /// Characters of the text the user has typed or accepted so far.
    private var position = 0
    private var actionIndex = 0
    private var lastActionAt = Date()
    private var lastActionWasAccept = false
    /// How many times the engine had read the field, and how many requests it had made, when the last action happened.
    private var snapshotsAtAction = 0
    private var callsAtAction = 0
    private var ghosts: [GhostRecord] = []
    private var current: Int?
    /// The part of the current ghost the user typed through or accepted (mirrors the engine's progress).
    private var consumed = ""
    /// The action after which a ghost the user had not used up was taken away (a key that did not match it).
    private var killedAtAction: Int?
    /// The action after which the user used up a ghost (typed through or accepted all of it).
    private var usedUpAtAction: Int?
    private var finishing = false
    private var result: SessionResult
    /// When each action happened (for `Options.trace`).
    private var actionTimes: [Date] = []

    /// Whether the engine offers typo fixes in this replay (the shipped default).
    var fixTypos: Bool { preferences.fixTypos }

    init(replay: ReplayText, backend: RecordingBackend, options: Options) {
        self.replay = replay
        self.backend = backend
        self.options = options
        target = Array(replay.text)
        preferences = Preferences(defaults: UserDefaults(suiteName: suiteName)!)
        preferences.userName = options.writerName
        preferences.swissSpelling = options.swissSpelling
        preferences.learnedWords = options.vocabulary
        focus = SessionFocus(replay: replay)
        inserter = SessionInserter(focus: focus)
        let visible = VisibleText(above: replay.above ?? [], below: replay.below ?? [])
        let context = ContextAssembler.assemble(appName: replay.app, windowTitle: replay.window,
                                                pageHost: replay.host, visibleText: visible.nonEmpty)
        engine = CompletionEngine(
            preferences: preferences, keyMonitor: monitor, focus: focus, inserter: inserter, presenter: presenter,
            backend: { backend }, context: FakeContextProvider(reply: context), stats: FakeStats(),
            vocabulary: VocabularyStore(preferences: preferences), phrases: PhraseStore(preferences: preferences)
        )
        result = SessionResult(id: replay.id, app: replay.app, lang: replay.lang, split: replay.resolvedSplit,
                               typing: replay.isFast ? "fast" : "wait", chars: target.count)
    }

    // MARK: Run

    func run() async -> SessionResult {
        let started = Date()
        let callsBefore = backend.callCount
        var rhythm = Rhythm(seed: EvalSplit.fnv1a(replay.id))
        presenter.onEvent = { [weak self] event, time in self?.observe(event, at: time) }
        engine.start()

        while position < target.count {
            if !replay.isFast { await waitUntilIdle() }
            let choice = currentChoice()
            recordPoint(choice: choice)
            actionIndex += 1
            lastActionAt = Date()
            actionTimes.append(lastActionAt)
            snapshotsAtAction = focus.snapshotCount
            callsAtAction = backend.callCount
            if let choice {
                accept(choice)
            } else {
                typeCharacter(target[position])
            }
            if replay.isFast {
                let gap = rhythm.gap(after: target[max(0, position - 1)], accepted: lastActionWasAccept)
                try? await Task.sleep(for: .milliseconds(gap))
            } else {
                // Let an accept's insertion (queued on the main actor) reach the field before looking again.
                await Task.yield()
            }
        }
        if replay.isFast { try? await Task.sleep(for: .milliseconds(150)) }
        if focus.before != String(target) && CaseScoring.fold(focus.before) != CaseScoring.fold(String(target)) {
            result.mismatches += 1
            result.notes.append("field ends as ⟨\(focus.before.suffix(40))⟩")
        }

        finishing = true
        engine.stop()
        if let current { end(current, reason: "end") }
        UserDefaults.standard.removePersistentDomain(forName: suiteName)

        result.wallSeconds = Date().timeIntervalSince(started)
        let calls = backend.calls(from: callsBefore)
        result.requests = calls.count
        result.gpuBusyMs = Self.busyMilliseconds(calls.map { ($0.started, $0.ended ?? Date()) })
        if options.trace {
            for call in calls {
                let action = actionTimes.lastIndex { $0 <= call.started }.map { $0 + 1 } ?? 0
                let ms = Int(((call.ended ?? Date()).timeIntervalSince(call.started) * 1000).rounded())
                print("[trace] \(replay.id) after action \(action) (\(ms) ms): …\(call.request.prefix.suffix(28).debugDescription) → \(call.text.debugDescription)")
            }
            for ghost in ghosts {
                print("[trace] \(replay.id) ghost \(ghost.index) after action \(ghost.afterAction) @\(ghost.position) \(ghost.kind) ⟨\(ghost.text)⟩ \(ghost.endReason)\(ghost.chained ? " chained" : "")\(ghost.blink ? " blink" : "")")
            }
        }
        result.ghostLog = ghosts
        for ghost in ghosts {
            let typo = ghost.kind == "typo"
            result.ghosts += 1
            if typo { result.typoGhosts += 1 }
            if ghost.used { result.used += 1 } else {
                result.wrong += 1
                if typo { result.wrongTypo += 1 }
                if ghost.kind == "completion", ghost.firstWordRight { result.nearMisses += 1 }
            }
            if ghost.blink {
                result.blinks += 1
                if typo { result.typoBlinks += 1 }
            }
            if ghost.chained {
                result.chained += 1
                if ghost.used { result.chainedUsed += 1 }
            }
            result.typedThrough += ghost.typedThrough
            // Model latency only: a typo fix comes from the spell checker, without a model call.
            if ghost.kind == "completion", let ms = ghost.msFromAction { result.latenciesMs.append(ms) }
        }
        result.netSaved = result.chars - result.keys
        return result
    }

    // MARK: The simulated user

    private var ghostRemaining: String {
        guard let current else { return "" }
        return String(ghosts[current].text.dropFirst(consumed.count))
    }

    /// The piece the user takes now, if any.
    private func currentChoice() -> (amount: Amount, text: String)? {
        guard let current, presenter.isVisible, ghosts[current].kind == "completion" else { return nil }
        return Self.acceptChoice(remaining: ghostRemaining, upcoming: target[position...], minimum: options.minAccept,
                                 allowSentence: !replay.isFast)
    }

    /// The longest piece (next word, rest of the sentence, all) that is exactly what comes next and long enough.
    /// Ties go to the next word, then all. → is left out in fast typing: right after typing through a ghost the engine
    /// has not re-read the field yet, and → then moves the caret instead.
    static func acceptChoice(remaining: String, upcoming: ArraySlice<Character>, minimum: Int,
                             allowSentence: Bool) -> (amount: Amount, text: String)? {
        var candidates: [(Amount, String)] = [(.word, String(WordChunker.nextChunk(of: remaining))), (.all, remaining)]
        if allowSentence { candidates.append((.sentence, String(WordChunker.throughSentenceEnd(of: remaining)))) }
        var best: (amount: Amount, text: String)?
        for (amount, piece) in candidates where piece.count >= max(1, minimum) && piece.contains(where: { !$0.isWhitespace }) {
            guard isPrefix(piece, of: upcoming) else { continue }
            if best == nil || piece.count > best!.text.count { best = (amount, piece) }
        }
        return best
    }

    /// Exact, except that ’ and ' are the same.
    static func isPrefix(_ piece: String, of upcoming: ArraySlice<Character>) -> Bool {
        let piece = Array(piece)
        guard piece.count <= upcoming.count else { return false }
        func norm(_ character: Character) -> Character { character == "\u{2019}" ? "'" : character }
        return zip(piece, upcoming).allSatisfy { norm($0) == norm($1) }
    }

    private func accept(_ choice: (amount: Amount, text: String)) {
        let key: KeyStroke
        switch choice.amount {
        case .word: key = KeyStroke(keyCode: 48, characters: "\t", modifiers: [], isRepeat: false)
        case .all: key = KeyStroke(keyCode: 50, characters: "`", modifiers: [], isRepeat: false)
        case .sentence: key = KeyStroke(keyCode: 124, characters: "\u{F703}", modifiers: [.numericPad, .function], isRepeat: false)
        }
        let ghost = current
        // Accepting may use the ghost up; the engine hides it once the text is in the field.
        consumed += choice.text
        lastActionWasAccept = true
        let decision = monitor.onKey?(key) ?? .passThrough
        result.keys += 1
        guard decision == .swallow, let ghost else {
            // The engine did not take it (the simulated user misread the state): the key is wasted.
            consumed.removeLast(choice.text.count)
            result.mismatches += 1
            result.notes.append("accept refused at \(position)")
            return
        }
        result.acceptKeys += 1
        result.acceptedChars += choice.text.count
        result.accepts[choice.amount.rawValue, default: 0] += 1
        ghosts[ghost].accepted += choice.text.count
        ghosts[ghost].used = true
        position += choice.text.count
    }

    private func typeCharacter(_ character: Character) {
        lastActionWasAccept = false
        // The engine moves the ghost along when the key matches it (`KeyPolicy`): mirror that before the key, since
        // using the ghost up hides it at once.
        var advances = false
        if let current, presenter.isVisible, ghosts[current].kind == "completion", ghostRemaining.hasPrefix(String(character)) {
            advances = true
            consumed.append(character)
            ghosts[current].typedThrough += 1
            let rest = ghostRemaining
            if !ghosts[current].used, !character.isWhitespace, rest.isEmpty || rest.first!.isWhitespace {
                ghosts[current].used = true
            }
        }
        let ghostBefore = current
        let key = character.isNewline
            ? KeyStroke(keyCode: 36, characters: "\r", modifiers: [], isRepeat: false)
            : KeyStroke(keyCode: 0, characters: String(character), modifiers: [], isRepeat: false)
        let decision = monitor.onKey?(key) ?? .passThrough
        if decision == .passThrough { focus.before.append(character) } else {
            result.mismatches += 1
            result.notes.append("key swallowed at \(position)")
        }
        if advances, ghostBefore != nil, current == nil, let last = ghosts.last, last.endReason == "killed" {
            result.mismatches += 1
            result.notes.append("typed-through ghost killed at \(position)")
        }
        result.keys += 1
        result.typedKeys += 1
        position += 1
    }

    // MARK: Ghost bookkeeping

    private func observe(_ event: SessionPresenter.Event, at time: Date) {
        switch event {
        case .show(let kind, let text):
            var blink = false
            if let current {
                end(current, reason: "replaced")
                blink = true
            } else if killedAtAction == actionIndex {
                blink = true
            }
            let ghost = GhostRecord(
                index: ghosts.count, position: position, positionKind: Self.positionKind(in: target, at: position),
                kind: kind, text: text, afterAction: actionIndex,
                msFromAction: ((time.timeIntervalSince(lastActionAt)) * 1000).rounded(),
                blink: blink, chained: !blink && usedUpAtAction == actionIndex
            )
            ghosts.append(ghost)
            current = ghosts.count - 1
            consumed = ""
        case .update(let remaining):
            guard let current else { return }
            ghosts[current].text = consumed + remaining
        case .hide:
            guard let current else { return }
            end(current, reason: finishing ? "end" : (ghosts[current].text.count <= consumed.count ? "used-up" : "killed"))
        }
    }

    private func end(_ index: Int, reason: String) {
        guard ghosts[index].endReason.isEmpty else { return }
        ghosts[index].endReason = reason
        let upcoming = String(target[min(ghosts[index].position, target.count)...])
        ghosts[index].firstWordRight = ghosts[index].kind == "completion"
            && Self.firstWordCorrect(shown: ghosts[index].text, actual: upcoming)
        ghosts[index].fullRight = ghosts[index].kind == "completion"
            && CaseScoring.fold(upcoming).hasPrefix(CaseScoring.fold(ghosts[index].text))
        switch reason {
        case "killed": killedAtAction = actionIndex
        case "used-up": usedUpAtAction = actionIndex
        default: break
        }
        if current == index { current = nil }
    }

    private func recordPoint(choice: (amount: Amount, text: String)?) {
        var point = SessionPoint(p: position, kind: Self.positionKind(in: target, at: position))
        if let current, presenter.isVisible {
            point.ghost = ghosts[current].kind
            if ghosts[current].kind == "completion" {
                point.right = Self.firstWordCorrect(shown: ghostRemaining, actual: String(target[position...]))
            }
        }
        point.took = choice.map { $0.amount.rawValue + ":" + String($0.text.count) } ?? ""
        result.points.append(point)
    }

    /// Wait-mode typing: returns once the engine has read the field after the last action, no request is running and
    /// nothing has happened for `Options.quiet`.
    private func waitUntilIdle() async {
        let start = Date()
        let callsBefore = max(0, callsAtAction - 1)
        var seenSnapshot = focus.snapshotCount > snapshotsAtAction
        var lastActivity = Date()
        var snapshots = focus.snapshotCount, calls = backend.callCount, events = presenter.eventCount
        let quiet = Double(options.quiet.components.attoseconds) / 1e18 + Double(options.quiet.components.seconds)
        let firstAction = actionIndex == 0
        while Date().timeIntervalSince(start) < 20 {
            try? await Task.sleep(for: .milliseconds(4))
            if focus.snapshotCount != snapshots || backend.callCount != calls || presenter.eventCount != events {
                if focus.snapshotCount > snapshotsAtAction { seenSnapshot = true }
                snapshots = focus.snapshotCount
                calls = backend.callCount
                events = presenter.eventCount
                lastActivity = Date()
            }
            if backend.hasCallInFlight(from: callsBefore) {
                lastActivity = Date()
                continue
            }
            // The engine reads the field ~25 ms after a key; nothing at all within 150 ms means nothing was scheduled.
            if !seenSnapshot, !firstAction, Date().timeIntervalSince(start) < 0.15 { continue }
            if Date().timeIntervalSince(lastActivity) >= quiet { break }
        }
        let expected = String(target[..<position])
        if CaseScoring.fold(focus.before) != CaseScoring.fold(expected) {
            result.mismatches += 1
            result.notes.append("field differs at \(position)")
            focus.before = expected
        }
    }

    // MARK: Helpers

    /// Where the caret is in `text` before character `index`: line-start, after-sentence (". "), after-space,
    /// word-end (right after a word that is finished, which only the rest of the text can tell), mid-word, or
    /// after-punct (right after a comma, a dash, a bracket…).
    nonisolated static func positionKind(in text: [Character], at index: Int) -> String {
        guard index > 0, index <= text.count else { return "line-start" }
        let previous = text[index - 1]
        if previous.isNewline { return "line-start" }
        if PromptBuilder.isWordCharacter(previous) {
            return index < text.count && PromptBuilder.isWordCharacter(text[index]) ? "mid-word" : "word-end"
        }
        if previous.isWhitespace {
            var look = index - 1
            while look >= 0, text[look].isWhitespace, !text[look].isNewline { look -= 1 }
            if look < 0 || text[look].isNewline { return "line-start" }
            return CaretPosition.sentenceEnders.contains(text[look]) ? "after-sentence" : "after-space"
        }
        return "after-punct"
    }

    /// Same rule as `ReplayStep.firstWordCorrect`: the suggestion's next chunk, without trailing punctuation, is what
    /// comes next (case and apostrophes folded).
    nonisolated static func firstWordCorrect(shown: String, actual: String) -> Bool {
        guard !shown.isEmpty else { return false }
        let chunk = CaseScoring.fold(String(WordChunker.nextChunk(of: shown)))
        var word = chunk
        while let last = word.last, !(last.isLetter || last.isNumber) { word.removeLast() }
        return CaseScoring.fold(actual).hasPrefix(word.isEmpty ? chunk : word)
    }

    /// Milliseconds during which at least one request was running.
    nonisolated static func busyMilliseconds(_ intervals: [(Date, Date)]) -> Double {
        var total = 0.0
        var spanStart: Date?
        var spanEnd: Date?
        for (start, end) in intervals.sorted(by: { $0.0 < $1.0 }) {
            if let currentEnd = spanEnd, start <= currentEnd {
                spanEnd = max(currentEnd, end)
            } else {
                if let s = spanStart, let e = spanEnd { total += e.timeIntervalSince(s) }
                spanStart = start
                spanEnd = end
            }
        }
        if let s = spanStart, let e = spanEnd { total += e.timeIntervalSince(s) }
        return (total * 1000).rounded()
    }

    /// Fast typing: milliseconds before the next key, from a fixed seeded generator (a quick, steady typist: about
    /// 100 ms within words, longer after a space, a sentence end, a line break and an accept).
    struct Rhythm {
        private var state: UInt64

        init(seed: UInt64) { state = seed }

        private mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }

        mutating func gap(after character: Character, accepted: Bool) -> Int {
            let base: Double
            if accepted { base = 260 } else if character.isNewline { base = 450 } else if CaretPosition.sentenceEnders.contains(character) {
                base = 300
            } else if character == " " { base = 150 } else { base = 100 }
            return Int(base * (0.65 + 0.7 * next()))
        }
    }
}

extension EvalSplit {
    static func fnv1a(_ id: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}

// MARK: - Results

/// One session replay. Counts are over the whole text; `chars` is what typing it without Tabbit takes. `ghosts`,
/// `wrong` and `blinks` include typo fixes; the prediction numbers leave them out (`predictionWrong` and friends).
struct SessionResult: Encodable {
    var id: String
    var app: String
    var lang: String
    var split: String
    var typing: String
    var chars: Int
    /// Keys the simulated user pressed: typed characters plus accept keys.
    var keys = 0
    var typedKeys = 0
    var acceptKeys = 0
    var acceptedChars = 0
    /// Accepts by key: word (Tab), sentence (→), all (`).
    var accepts: [String: Int] = [:]
    /// chars − keys.
    var netSaved = 0
    /// Ghost appearances (completions and typo fixes).
    var ghosts = 0
    var typoGhosts = 0
    /// Ghosts whose whole first chunk (first word with attached punctuation) was typed through, or of which a piece
    /// was accepted.
    var used = 0
    /// Ghosts that went away unused (the strict W count), typo fixes included.
    var wrong = 0
    var wrongTypo = 0
    /// Unused completion ghosts whose first word was right but for its case or attached punctuation.
    var nearMisses = 0
    /// Ghosts that replaced another ghost on the spot (the key that took the old one away brought this one), and how
    /// many of them were typo fixes.
    var blinks = 0
    var typoBlinks = 0
    /// Characters typed while they matched the ghost.
    var typedThrough = 0
    /// Ghosts that appeared right after the previous one was used up (accepted or typed to the end).
    var chained = 0
    var chainedUsed = 0
    /// Model requests, and how long at least one was running.
    var requests = 0
    var gpuBusyMs = 0.0
    var wallSeconds = 0.0
    /// From the key to the completion ghost it brought (typo fixes left out: no model call).
    var latenciesMs: [Double] = []
    /// The simulated user's picture of the engine and the engine disagreed (should be 0).
    var mismatches = 0
    var notes: [String] = []
    var points: [SessionPoint] = []
    var ghostLog: [GhostRecord] = []

    var predictionGhosts: Int { ghosts - typoGhosts }
    var predictionWrong: Int { wrong - wrongTypo }
    var predictionBlinks: Int { blinks - typoBlinks }

    var oneLine: String {
        let per100 = { (x: Int) in String(format: "%.1f", 100 * Double(x) / Double(max(chars, 1))) }
        return "\(id) [\(typing)] chars \(chars) keys \(keys) saved \(netSaved) accepts \(acceptKeys) · ghosts \(predictionGhosts) "
            + "(+ typo \(typoGhosts)) used \(used) wrong \(predictionWrong) blinks \(predictionBlinks) · W100 \(per100(predictionWrong)) "
            + "B100 \(per100(predictionBlinks)) "
            + "· requests \(requests) GPU \(Int(gpuBusyMs)) ms · \(String(format: "%.1f", wallSeconds)) s"
            + (mismatches > 0 ? " · MISMATCHES \(mismatches): \(notes.prefix(3).joined(separator: "; "))" : "")
    }
}

/// The moment before one key of the simulated user.
struct SessionPoint: Encodable {
    /// Characters of the text done.
    var p: Int
    /// `SessionReplay.positionKind`.
    var kind: String
    /// The ghost on screen: "" (none), "completion", "typo", "shortcut".
    var ghost = ""
    /// The ghost's next word is what comes next.
    var right = false
    /// What the key took: "" (typed a character) or "word:5", "all:12", "sentence:9".
    var took = ""
}

struct GhostRecord: Encodable {
    var index: Int
    /// Characters of the text done when it appeared, and what kind of position that was.
    var position: Int
    var positionKind: String
    var kind: String
    /// Its text (the latest version while streaming).
    var text: String
    var afterAction: Int
    var msFromAction: Double?
    var blink: Bool
    var chained: Bool
    var used = false
    var typedThrough = 0
    var accepted = 0
    /// used-up, killed (a key that did not match it), replaced (another ghost took its place), end (text finished).
    var endReason = ""
    var firstWordRight = false
    var fullRight = false
}

// MARK: - Pretend field, inserter and overlay

@MainActor
final class SessionFocus: FocusReading {
    let replay: ReplayText
    var before = ""
    private(set) var snapshotCount = 0

    init(replay: ReplayText) {
        self.replay = replay
    }

    func snapshot() -> FieldSnapshot? {
        snapshotCount += 1
        return FieldSnapshot(
            appBundleID: replay.bundleID, appName: replay.app, pid: 4244, element: AXUIElementCreateApplication(4244),
            textBeforeCaret: before, textAfterCaret: "", selectedText: "",
            caretRect: CGRect(x: 100, y: 100, width: 1, height: 16), fieldFrame: CGRect(x: 0, y: 90, width: 600, height: 300),
            fontSize: 13, isSecure: false, browserHost: replay.host, windowTitle: replay.window
        )
    }

    func frontmostApp() -> (bundleID: String, name: String)? { (replay.bundleID, replay.app) }
    func frontmostBrowserHost() -> String? { replay.host }
}

@MainActor
final class SessionInserter: TextInserting {
    private let focus: SessionFocus

    init(focus: SessionFocus) {
        self.focus = focus
    }

    func insert(_ text: String, into field: FieldSnapshot) -> Bool {
        focus.before += text
        return true
    }

    func deleteBackward(_ count: Int, in field: FieldSnapshot) -> Bool {
        focus.before.removeLast(min(count, focus.before.count))
        return true
    }

    func replaceSelection(with text: String, in field: FieldSnapshot) -> Bool { false }
}

@MainActor
final class SessionPresenter: SuggestionPresenting {
    enum Event {
        case show(kind: String, text: String)
        case update(String)
        case hide
    }

    private(set) var isVisible = false
    private(set) var eventCount = 0
    var onEvent: ((Event, Date) -> Void)?

    func show(_ suggestion: Suggestion, for field: FieldSnapshot) {
        let kind: String
        switch suggestion.kind {
        case .completion: kind = "completion"
        case .typo: kind = "typo"
        case .shortcut: kind = "shortcut"
        }
        isVisible = true
        eventCount += 1
        onEvent?(.show(kind: kind, text: suggestion.text), Date())
    }

    func update(remainingText: String, for field: FieldSnapshot) {
        eventCount += 1
        onEvent?(.update(remainingText), Date())
    }

    func hide() {
        let wasVisible = isVisible
        isVisible = false
        eventCount += 1
        if wasVisible { onEvent?(.hide, Date()) }
    }
}

// MARK: - Headline numbers

/// The run's headline numbers, pooled over everything (the scripts next to the evaluation add per-replay bootstrap
/// intervals, splits and comparisons). Session numbers are per 100 characters of text, the keys typing it would take
/// without Tabbit.
struct StickSummary: Encodable {
    /// 2: prediction numbers leave typo fixes out; "continue" cases outside `accept` are unlisted, not wrong;
    /// multi-word `accept` entries; fixture and harness hashes in the run.
    static let version = 2

    struct CaseCounts: Encodable {
        var fixture: String
        var n = 0, shown = 0, right = 0, wrong = 0, unlisted = 0, missed = 0, quiet = 0, junk = 0
        /// `expect: empty` cases, and how many stayed quiet.
        var emptyCases = 0, emptyQuiet = 0
    }

    struct SessionCounts: Encodable {
        var typing: String
        /// Prediction ghosts only (typo fixes are `typoGhosts`, `wrongTypo`, `typoBlinks`).
        var replays = 0, chars = 0, keys = 0, netSaved = 0, ghosts = 0, used = 0, wrong = 0, blinks = 0, nearMisses = 0
        var typoGhosts = 0, wrongTypo = 0, typoBlinks = 0
        var acceptKeys = 0, chained = 0, chainedUsed = 0, mismatches = 0
        var gpuBusyMs = 0.0
        var latenciesMs: [Double] = []
        var wrongCost = 2.0

        func per100(_ x: Double) -> Double { chars == 0 ? 0 : 100 * x / Double(chars) }
        /// Usefulness: characters saved by the simulated user, minus `wrongCost` keys per wrong ghost, per 100 characters.
        var u: Double { per100(Double(netSaved) - wrongCost * Double(wrong)) }
        var rKSR: Double { per100(Double(netSaved)) }
        var w100: Double { per100(Double(wrong)) }
        var b100: Double { per100(Double(blinks)) }
        var g100: Double { per100(Double(ghosts)) }
        var gpuMsPerChar: Double { chars == 0 ? 0 : gpuBusyMs / Double(chars) }
    }

    var version = Self.version
    var cases: [CaseCounts] = []
    var sessions: [SessionCounts] = []
    /// Keystroke-by-keystroke replays: steps, shown, first word right.
    var steps = 0, stepsShown = 0, stepsFirstWordRight = 0
    var lines: [String] = []

    init(cases results: [CaseResult], steps: [ReplayStep], sessions: [SessionResult], wrongCost: Double) {
        var byFixture: [String: CaseCounts] = [:]
        for result in results {
            var counts = byFixture[result.fixture] ?? CaseCounts(fixture: result.fixture)
            counts.n += 1
            if !result.shown.isEmpty { counts.shown += 1 }
            if !result.shown.isEmpty, result.hasBadFlag { counts.junk += 1 }
            switch result.verdict {
            case "right": counts.right += 1
            case "wrong": counts.wrong += 1
            case "unlisted": counts.unlisted += 1
            case "missed": counts.missed += 1
            default: counts.quiet += 1
            }
            if result.expect == "empty" {
                counts.emptyCases += 1
                if result.shown.isEmpty { counts.emptyQuiet += 1 }
            }
            byFixture[result.fixture] = counts
        }
        cases = byFixture.values.sorted { $0.fixture < $1.fixture }
        self.steps = steps.count
        stepsShown = steps.filter { !$0.shown.isEmpty }.count
        stepsFirstWordRight = steps.filter(\.firstWordCorrect).count
        for typing in ["wait", "fast"] {
            let group = sessions.filter { $0.typing == typing }
            guard !group.isEmpty else { continue }
            var counts = SessionCounts(typing: typing, wrongCost: wrongCost)
            for session in group {
                counts.replays += 1
                counts.chars += session.chars
                counts.keys += session.keys
                counts.netSaved += session.netSaved
                counts.ghosts += session.predictionGhosts
                counts.used += session.used
                counts.wrong += session.predictionWrong
                counts.blinks += session.predictionBlinks
                counts.nearMisses += session.nearMisses
                counts.typoGhosts += session.typoGhosts
                counts.wrongTypo += session.wrongTypo
                counts.typoBlinks += session.typoBlinks
                counts.acceptKeys += session.acceptKeys
                counts.chained += session.chained
                counts.chainedUsed += session.chainedUsed
                counts.mismatches += session.mismatches
                counts.gpuBusyMs += session.gpuBusyMs
                counts.latenciesMs += session.latenciesMs
            }
            self.sessions.append(counts)
        }

        for counts in cases {
            lines.append("cases \(counts.fixture): \(counts.n) · shown \(counts.shown) · right \(counts.right) · wrong \(counts.wrong) "
                         + "(junk \(counts.junk)) · unlisted \(counts.unlisted) · missed \(counts.missed) · quiet \(counts.quiet) "
                         + "· empty cases quiet \(counts.emptyQuiet)/\(counts.emptyCases)")
        }
        if self.steps > 0 {
            lines.append("keystroke replays: \(self.steps) steps · shown \(stepsShown) · first word right \(stepsFirstWordRight)")
        }
        for counts in self.sessions {
            let sorted = counts.latenciesMs.sorted()
            func percentile(_ p: Double) -> Int { sorted.isEmpty ? 0 : Int(sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]) }
            lines.append(String(format: "sessions %@ (%d texts, %d chars): U %.1f · rKSR %.1f%% · W100 %.1f · B100 %.1f · ghosts/100 %.1f "
                                + "· typo fixes %d (blinks %d) · accepts %d · chained %d (used %d) · ghost latency p50 %d / p95 %d ms · GPU %.1f ms per char%@",
                                counts.typing, counts.replays, counts.chars, counts.u, counts.rKSR, counts.w100,
                                counts.b100, counts.g100, counts.typoGhosts, counts.typoBlinks, counts.acceptKeys, counts.chained, counts.chainedUsed,
                                percentile(0.5), percentile(0.95), counts.gpuMsPerChar,
                                counts.mismatches > 0 ? " · MISMATCHES \(counts.mismatches)" : ""))
        }
    }
}
