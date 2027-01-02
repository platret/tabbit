import AppKit
import XCTest
@testable import Tabbit

// MARK: - Fakes

@MainActor
final class FakeKeyMonitor: KeyMonitoring {
    var onKey: ((KeyStroke) -> KeyDecision)?
    var onCaretMayHaveMoved: (() -> Void)?
    var onClick: (() -> Void)?
    var isRunning = false
    func start() -> Bool { isRunning = true; return true }
    func stop() { isRunning = false }
}

/// A text field in a pretend app. Keys that pass through are applied to it, like a real app would.
@MainActor
final class FakeFocus: FocusReading {
    var before = ""
    var after = ""
    var selected = ""
    var bundleID = "com.apple.TextEdit"
    var appName = "TextEdit"
    var isSecure = false
    var isFocused = true
    /// The pretend app; another one stands for another field.
    var pid: pid_t = 4242
    /// Another field in the same app; nil for the app's one field.
    var element: AXUIElement?
    /// The page's host when the pretend field is inside a browser.
    var browserHost: String?
    /// What the pretend field says about itself (placeholder, ids).
    var hints = FieldHints()
    /// The pretend field's visible label (`fieldLabel(of:)`).
    var label: String?
    /// False: the app gives no text, so `before` and `after` stand for nothing.
    var isTextReadable = true
    /// Reads without a caret before the pretend app has its text boxes.
    var readsWithoutCaret = 0
    var isCaretComing = false
    /// Tells pretend fields apart (another compose window in the same app); the app's pid stays the same.
    var elementID: pid_t?
    /// How long a read takes, in milliseconds: an app that answers slowly.
    var readTime = 0.0
    /// Sites whose text the real reader leaves out.
    var isBlockedHost: (String) -> Bool = { _ in false }
    private(set) var snapshotCount = 0
    private(set) var labelReads = 0
    private(set) var glanceCount = 0
    /// Text the pretend app has not applied yet, and how many more reads leave it out.
    private var late: (text: String, reads: Int)?
    private var failingReads = 0

    /// A busy app: the next `count` reads find nothing.
    func failNextReads(_ count: Int) { failingReads = count }

    /// An app slow to apply a key: `text` joins `before` only after `reads` more reads.
    func applyLate(_ text: String, afterReads reads: Int) {
        late = (text, reads)
    }

    func snapshot() -> FieldSnapshot? {
        var field = requestedSnapshot()
        if let browserHost, isBlockedHost(browserHost) {
            field?.textBeforeCaret = ""
            field?.textAfterCaret = ""
            field?.selectedText = ""
            field?.caretRect = nil
        }
        return field
    }

    func requestedSnapshot() -> FieldSnapshot? {
        snapshotCount += 1
        if readTime > 0 { usleep(UInt32(readTime * 1000)) }
        if let pending = late {
            if pending.reads == 0 {
                before += pending.text
                late = nil
            } else {
                late?.reads -= 1
            }
        }
        if failingReads > 0 {
            failingReads -= 1
            return nil
        }
        guard isFocused else { return nil }
        let hasCaret = readsWithoutCaret == 0
        if !hasCaret { readsWithoutCaret -= 1 }
        return FieldSnapshot(
            appBundleID: bundleID, appName: appName, pid: pid, element: element ?? AXUIElementCreateApplication(elementID ?? pid),
            textBeforeCaret: before, textAfterCaret: after, selectedText: selected,
            caretRect: hasCaret ? CGRect(x: 100, y: 100, width: 1, height: 16) : nil, fieldFrame: CGRect(x: 0, y: 90, width: 400, height: 36),
            fontSize: 13, isSecure: isSecure, browserHost: browserHost, windowTitle: "Untitled", hints: hints,
            isTextReadable: isTextReadable
        )
    }

    func frontmostApp() -> (bundleID: String, name: String)? { (bundleID, appName) }
    func frontmostBrowserHost() -> String? { nil }

    func fieldLabel(of element: AXUIElement) -> String? {
        labelReads += 1
        return label
    }

    func glance() -> FieldGlance? {
        glanceCount += 1
        if failingReads > 0 {
            failingReads -= 1
            return nil
        }
        guard isFocused else { return nil }
        return FieldGlance(element: element ?? AXUIElementCreateApplication(elementID ?? pid), hints: hints,
                           characterCount: isTextReadable ? (before + after).count : nil, isSecure: isSecure)
    }
}

@MainActor
final class FakeInserter: TextInserting {
    private let focus: FakeFocus
    private(set) var inserted: [String] = []
    private(set) var deletedCounts: [Int] = []
    /// Text with a line break has to be pasted, and macOS does not let Tabbit read the clipboard.
    var refusesLineBreaks = false

    init(focus: FakeFocus) {
        self.focus = focus
    }

    func insert(_ text: String, into field: FieldSnapshot) -> Bool {
        if refusesLineBreaks, text.contains(where: \.isNewline) { return false }
        inserted.append(text)
        focus.before += text
        return true
    }

    func deleteBackward(_ count: Int, in field: FieldSnapshot) -> Bool {
        deletedCounts.append(count)
        focus.before.removeLast(min(count, focus.before.count))
        return true
    }

    private(set) var replacements: [String] = []

    func replaceSelection(with text: String, in field: FieldSnapshot) -> Bool {
        guard !focus.selected.isEmpty else { return false }
        replacements.append(text)
        focus.before += text
        focus.selected = ""
        return true
    }
}

@MainActor
final class FakePresenter: SuggestionPresenting {
    enum Event: Equatable {
        case show(String)
        case typo(TypoFix)
        case shortcut(ShortcutExpansion)
        case update(String)
        case hide
    }

    private(set) var events: [Event] = []
    private(set) var isVisible = false

    func show(_ suggestion: Suggestion, for field: FieldSnapshot) {
        switch suggestion.kind {
        case .completion: events.append(.show(suggestion.text))
        case .typo(let fix): events.append(.typo(fix))
        case .shortcut(let expansion): events.append(.shortcut(expansion))
        }
        isVisible = true
    }

    func update(remainingText: String, for field: FieldSnapshot) {
        events.append(.update(remainingText))
    }

    /// The numbered next words on screen.
    private(set) var choices: [String] = []
    var areChoicesVisible: Bool { !choices.isEmpty && !isOnAnotherDesktop }
    var isOnAnotherDesktop = false

    func showChoices(_ words: [String], for field: FieldSnapshot?) -> Bool {
        choices = words
        return !words.isEmpty
    }

    func hide() {
        events.append(.hide)
        choices = []
        isVisible = false
    }
}

/// Streams scripted replies, one per request; later requests get an empty reply. Only used on the main actor.
final class FakeBackend: CompletionBackend, @unchecked Sendable {
    /// `.apple` stands for a chat backend whose reply is fitted onto the typed text (`ReplyJoiner`).
    var kind = ProviderKind.llama
    var isReady = true
    var readsTextBelowCaret = false
    var replies: [[String]]
    var delayBeforeEachPiece: Duration = .zero
    private(set) var requests: [CompletionRequest] = []
    /// The next words `wordChoices` lists, and what it was asked.
    var choices: [String] = []
    private(set) var choiceRequests: [CompletionRequest] = []

    func wordChoices(_ request: CompletionRequest, minChance: Float) -> AsyncThrowingStream<String, Error> {
        choiceRequests.append(request)
        return AsyncThrowingStream { continuation in
            choices.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
    /// Requests nobody waited for to the end.
    private(set) var stopped = 0
    /// How often the engine asked for the backend: each time keeps a real model in memory, or loads it again.
    var lookups = 0

    init(replies: [[String]]) {
        self.replies = replies
    }

    func prepare() async throws {}

    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let pieces = replies.isEmpty ? [] : replies.removeFirst()
        let delay = delayBeforeEachPiece
        return AsyncThrowingStream { continuation in
            let producer = Task {
                for piece in pieces {
                    if delay > .zero { try? await Task.sleep(for: delay) }
                    continuation.yield(piece)
                }
                continuation.finish()
            }
            continuation.onTermination = { [weak self] end in
                producer.cancel()
                if case .cancelled = end { Task { @MainActor in self?.stopped += 1 } }
            }
        }
    }

    var synonyms = ""
    private(set) var synonymRequests: [SynonymRequest] = []

    func synonyms(_ request: SynonymRequest) -> AsyncThrowingStream<String, Error> {
        synonymRequests.append(request)
        return AsyncThrowingStream { continuation in
            continuation.yield(synonyms)
            continuation.finish()
        }
    }

    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func cancelAll() {}
    func unload() {}
}

@MainActor
final class FakeStats: StatsUndoRecording {
    struct Accepted: Equatable {
        var words: Int
        var keystrokesSaved: Int
    }

    private(set) var shownWords: [Int] = []
    private(set) var accepted: [Accepted] = []
    private(set) var typedWords: [Int] = []
    private(set) var typosOffered = 0
    private(set) var typosAccepted = 0
    private(set) var apps: Set<String> = []
    private(set) var undone: [Accepted] = []
    private(set) var typosUndone = 0

    func recordSuggestionShown(words: Int, app: String) { shownWords.append(words); apps.insert(app) }
    func recordAccepted(words: Int, keystrokesSaved: Int, app: String) { accepted.append(.init(words: words, keystrokesSaved: keystrokesSaved)); apps.insert(app) }
    func recordTypedWords(_ count: Int, app: String) { typedWords.append(count); apps.insert(app) }
    func recordTypoOffered(app: String) { typosOffered += 1; apps.insert(app) }
    func recordTypoAccepted(app: String) { typosAccepted += 1; apps.insert(app) }
    func recordAcceptUndone(words: Int, keystrokesSaved: Int, app: String) { undone.append(.init(words: words, keystrokesSaved: keystrokesSaved)); apps.insert(app) }
    func recordTypoUndone(app: String) { typosUndone += 1; apps.insert(app) }
}

@MainActor
final class FakeContextProvider: ContextProviding {
    var reply: String?
    /// False: the reply stands for a lookup where a source missed the time box.
    var isComplete = true
    var delay: Duration = .zero
    private(set) var calls = 0

    init(reply: String?) {
        self.reply = reply
    }

    func context(for field: FieldSnapshot) async -> ContextAnswer {
        calls += 1
        if delay > .zero { try? await Task.sleep(for: delay) }
        return ContextAnswer(text: reply, isComplete: isComplete)
    }
}

// MARK: - Harness

@MainActor
final class EngineHarness {
    let preferences = Preferences(defaults: UserDefaults(suiteName: "EngineHarness-\(UUID().uuidString)")!)
    let monitor = FakeKeyMonitor()
    let focus = FakeFocus()
    let presenter = FakePresenter()
    let stats = FakeStats()
    let spellChecker: FakeSpellChecker
    let backend: FakeBackend
    let inserter: FakeInserter
    let vocabulary: VocabularyStore
    let phrases: PhraseStore
    let engine: CompletionEngine

    static let tab = KeyStroke(keyCode: 48, characters: "\t", modifiers: [], isRepeat: false)
    static let grave = KeyStroke(keyCode: 50, characters: "`", modifiers: [], isRepeat: false)
    static let escape = KeyStroke(keyCode: 53, characters: "\u{1b}", modifiers: [], isRepeat: false)
    /// Delete. The pretend app does not apply it: take the character off `focus.before` after pressing it.
    static let delete = KeyStroke(keyCode: 51, characters: nil, modifiers: [], isRepeat: false)
    static let leftArrow = KeyStroke(keyCode: 123, characters: "\u{F702}", modifiers: [], isRepeat: false)
    static let commandC = KeyStroke(keyCode: 8, characters: "c", modifiers: [.command], isRepeat: false)
    static let f5 = KeyStroke(keyCode: 96, characters: "\u{F708}", modifiers: [], isRepeat: false)
    static let returnKey = KeyStroke(keyCode: 36, characters: "\r", modifiers: [], isRepeat: false)
    static let shiftTab = KeyStroke(keyCode: 48, characters: "\t", modifiers: [.shift], isRepeat: false)
    /// Real → key-downs carry the numeric pad and Fn flags.
    static let rightArrow = KeyStroke(keyCode: 124, characters: "\u{F703}", modifiers: [.numericPad, .function], isRepeat: false)
    static let optionRightArrow = KeyStroke(keyCode: 124, characters: "\u{F703}", modifiers: [.option, .numericPad, .function],
                                            isRepeat: false)
    static let shiftRightArrow = KeyStroke(keyCode: 124, characters: "\u{F703}", modifiers: [.shift, .numericPad, .function],
                                           isRepeat: false)
    static let commandRightArrow = KeyStroke(keyCode: 124, characters: "\u{F703}", modifiers: [.command, .numericPad, .function],
                                             isRepeat: false)
    static let controlRightArrow = KeyStroke(keyCode: 124, characters: "\u{F703}", modifiers: [.control, .numericPad, .function],
                                             isRepeat: false)

    /// - Parameter timing: the engine's timing; by default a fast one, so tests do not wait on the app's settle time.
    init(replies: [[String]], knownWords: Set<String> = ["my", "i", "saw", "the", "name", "is", "alex"],
         guesses: [String: [String]] = [:], context: ContextProviding? = nil, undoLifetime: TimeInterval = 5,
         focusTabGrace: TimeInterval = 0, choiceNumberGrace: TimeInterval = 0, contextPause: TimeInterval = 1,
         fieldCheck: Duration = .seconds(60), timing customTiming: CompletionEngine.Timing? = nil) {
        spellChecker = FakeSpellChecker(known: knownWords, guesses: guesses)
        backend = FakeBackend(replies: replies)
        inserter = FakeInserter(focus: focus)
        vocabulary = VocabularyStore(preferences: preferences, spellChecker: spellChecker)
        phrases = PhraseStore(preferences: preferences)
        var timing = CompletionEngine.Timing()
        timing.settle = .zero
        timing.resync = .milliseconds(5)
        timing.resyncAttempts = 5
        timing.caretComing = .milliseconds(5)
        timing.contextTimeout = .milliseconds(50)
        timing.contextPause = contextPause
        timing.undoLifetime = undoLifetime
        timing.focusSettle = .zero
        timing.choicePause = .milliseconds(10)
        timing.bareChoicePause = .milliseconds(20)
        timing.focusTabGrace = focusTabGrace
        timing.fieldCheck = fieldCheck
        timing.choiceNumberGrace = choiceNumberGrace
        let backend = backend
        engine = CompletionEngine(
            preferences: preferences, keyMonitor: monitor, focus: focus, inserter: inserter, presenter: presenter,
            backend: { backend.lookups += 1; return backend }, context: context, stats: stats, vocabulary: vocabulary, phrases: phrases,
            typoDetector: TypoDetector(spellChecker: spellChecker), timing: customTiming ?? timing
        )
        engine.start()
    }

    /// Sends a key through the event tap and, when it passes through, lets the pretend app type it.
    @discardableResult
    func press(_ key: KeyStroke) -> KeyDecision {
        let decision = monitor.onKey?(key) ?? .passThrough
        if decision == .passThrough, key.modifiers.isDisjoint(with: [.command, .control]),
           let characters = key.characters, characters.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0xF700 }) {
            focus.before += characters
        }
        return decision
    }

    @discardableResult
    func type(_ text: String) -> [KeyDecision] {
        text.map { press(KeyStroke(keyCode: 0, characters: String($0), modifiers: [], isRepeat: false)) }
    }

    func waitUntil(_ description: String, timeout: TimeInterval = 2, file: StaticString = #filePath, line: UInt = #line,
                   _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting until \(description)", file: file, line: line)
                return
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    /// Lets queued main-actor work run, for asserting that something did *not* happen.
    func settle() async {
        try? await Task.sleep(for: .milliseconds(60))
    }
}

// MARK: - Tests

@MainActor
final class EngineCompletionTests: XCTestCase {
    /// Issue 34: the first sentence after Obsidian opened.
    func testASentenceFinishedBeforeTheCaretIsKnownStillGetsItsSuggestion() async {
        let h = EngineHarness(replies: [[" from you."]])
        h.focus.isCaretComing = true
        h.focus.readsWithoutCaret = 8
        h.focus.before = "I am looking forward to hearin"
        h.type("g")
        await h.waitUntil("it shows without another key") { h.presenter.isVisible }
    }

    func testAFieldThatNeverHasACaretIsReadOnce() async {
        let h = EngineHarness(replies: [[" from you."]])
        h.focus.readsWithoutCaret = .max
        h.focus.before = "I am looking forward to hearin"
        h.type("g")
        await h.waitUntil("read") { h.focus.snapshotCount > 0 }
        await h.settle()
        XCTAssertEqual(h.focus.snapshotCount, 1)
        XCTAssertFalse(h.presenter.isVisible)
    }

    func testTheReportHearsWhyNothingWasShown() async {
        let h = EngineHarness(replies: [["me", " is", " Alex."]])
        XCTAssertNil(h.engine.lastTry(in: "com.apple.TextEdit"))

        // The app takes the key, but never shows it where the caret is said to be.
        XCTAssertEqual(h.monitor.onKey?(KeyStroke(keyCode: 0, characters: "x", modifiers: [], isRepeat: false)), .passThrough)
        await h.waitUntil("the engine gave up") { h.engine.lastTry(in: "com.apple.TextEdit") != nil }
        XCTAssertEqual(h.engine.lastTry(in: "com.apple.TextEdit")?.outcome, .typedTextMissing)
        XCTAssertNil(h.engine.lastTry(in: "com.example.other"), "another app's report does not get it")

        h.type("My na")
        await h.waitUntil("a suggestion shows") { !h.presenter.events.isEmpty }
        XCTAssertEqual(h.engine.lastTry(in: "com.apple.TextEdit")?.outcome, .shown)

        // Nothing about a blocked site stays, not even that it was one.
        h.focus.browserHost = "bank.example.com"
        h.preferences.blockedSites = ["bank.example.com"]
        h.type(" x")
        await h.waitUntil("the site was turned down") { h.engine.lastTry(in: "com.apple.TextEdit") == nil }
    }

    func testABlockedSiteIsTurnedDownOnTheFirstLookWithoutItsText() async {
        let h = EngineHarness(replies: [["me", " is", " Alex."]])
        h.focus.browserHost = "bank.example.com"
        h.preferences.blockedSites = ["bank.example.com"]
        h.focus.isBlockedHost = { $0 == "bank.example.com" }
        XCTAssertEqual(h.focus.snapshot()?.textBeforeCaret, "")
        let looks = h.focus.snapshotCount

        h.type("x")
        await h.waitUntil("the field was looked at") { h.focus.snapshotCount > looks }
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(h.focus.snapshotCount, looks + 1, "the typed text never shows up there, so waiting for it is no use")
        XCTAssertTrue(h.presenter.events.isEmpty)
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testTypingStreamingAndAcceptingWordByWord() async {
        let h = EngineHarness(replies: [["me", " is", " Alex."]])

        XCTAssertEqual(h.type("My na"), Array(repeating: .passThrough, count: 5))
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "nothing is visible yet")

        await h.waitUntil("the stream finished") { h.stats.shownWords == [3] }
        XCTAssertEqual(h.backend.requests.count, 1)
        let request = h.backend.requests[0]
        XCTAssertEqual(request.prefix, "My na")
        XCTAssertEqual(request.suffix, "")
        XCTAssertEqual(request.maxWords, 6)
        XCTAssertEqual(request.appName, "TextEdit")
        // "me" alone only finishes the typed word, by too little: it shows once the next word is in.
        XCTAssertEqual(h.presenter.events, [.show("me is"), .update("me is Alex.")])
        XCTAssertEqual(h.stats.typedWords, [1], "\"My\" was typed by the user")

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("the rest follows the caret") { h.presenter.events.last == .update(" is Alex.") }
        XCTAssertEqual(h.inserter.inserted, ["me"])
        XCTAssertEqual(h.focus.before, "My name")

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("the second word is in") { h.presenter.events.last == .update(" Alex.") }
        XCTAssertEqual(h.focus.before, "My name is")
        XCTAssertEqual(h.backend.requests.count, 1, "accepting part of a suggestion does not ask the model again")

        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("the suggestion is used up") { h.presenter.events.last == .hide }
        XCTAssertEqual(h.inserter.inserted, ["me", " is", " Alex."])
        XCTAssertEqual(h.focus.before, "My name is Alex.")
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 1), .init(words: 1, keystrokesSaved: 2),
                                          .init(words: 1, keystrokesSaved: 5)])
        XCTAssertEqual(h.stats.shownWords, [3], "shown once")
        XCTAssertEqual(h.stats.apps, ["TextEdit"])

        await h.settle()
        XCTAssertEqual(h.backend.requests.count, 1, "the suggestion ended a sentence: the next one waits for a key")
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "nothing left to accept")
        h.type(" ")
        await h.waitUntil("the next key asks again") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].prefix, "My name is Alex. ")
    }

    func testTypingTheSuggestedCharactersShortensItWithoutANewRequest() async {
        let h = EngineHarness(replies: [["me is Alex."]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }

        XCTAssertEqual(h.type("me"), [.passThrough, .passThrough])
        await h.waitUntil("updated") { h.presenter.events.last == .update(" is Alex.") }
        await h.settle()
        XCTAssertEqual(h.backend.requests.count, 1)
        XCTAssertTrue(h.presenter.isVisible)

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("inserted") { h.inserter.inserted == [" is"] }
        XCTAssertEqual(h.focus.before, "My name is")
    }

    func testTypingSomethingElseHidesAndAsksAgain() async {
        let h = EngineHarness(replies: [["me is Alex."], ["ver mind."]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }

        XCTAssertEqual(h.type("x"), [.passThrough])
        XCTAssertEqual(h.presenter.events.last, .hide)
        await h.waitUntil("asked again") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].prefix, "My nax")
    }

    func testArrowKeysAndDeleteHideAndAskAgain() async {
        let h = EngineHarness(replies: [["me is Alex."], []])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }

        XCTAssertEqual(h.press(EngineHarness.leftArrow), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)
        await h.waitUntil("asked again") { h.backend.requests.count == 2 }
    }

    func testEscapeAndShortcutsOnlyHide() async {
        let h = EngineHarness(replies: [["me is Alex."], ["me is Alex."]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)

        h.type(" ")
        await h.waitUntil("shown again") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.commandC), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)

        await h.settle()
        XCTAssertEqual(h.backend.requests.count, 2, "neither Escape nor ⌘C asks the model")
    }

    func testCaretMovesHideTheSuggestion() async {
        let h = EngineHarness(replies: [["me is Alex."]])
        h.type("My na")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.monitor.onCaretMayHaveMoved?()
        XCTAssertFalse(h.presenter.isVisible)
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough)
    }

    func testSecureFieldsAreNeverRead() async {
        let h = EngineHarness(replies: [["secret"]])
        h.focus.isSecure = true
        h.type("hunter2 hunter2 ")
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertTrue(h.presenter.events.isEmpty)
        XCTAssertTrue(h.stats.typedWords.isEmpty)
        XCTAssertTrue(h.vocabulary.words.isEmpty)
    }

    func testBlockedAppsAreNotEvenRead() async {
        let h = EngineHarness(replies: [["ls -la"]])
        h.focus.bundleID = "com.apple.Terminal"
        h.type("cd ")
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertEqual(h.focus.snapshotCount, 0)
    }

    func testNothingHappensWhileTurnedOff() async {
        let h = EngineHarness(replies: [["me"]])
        h.preferences.suggestionsEnabled = false
        h.type("My na")
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertEqual(h.focus.snapshotCount, 0)
    }

    func testAResultForTextThatChangedMeanwhileIsDropped() async {
        let h = EngineHarness(replies: [["me is Alex."]])
        h.backend.delayBeforeEachPiece = .milliseconds(30)
        h.type("My na")
        await h.waitUntil("requested") { h.backend.requests.count == 1 }
        h.focus.before = "My nap"
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
    }

    func testRequestWaitsUntilTheFieldShowsTheKeystroke() async {
        let h = EngineHarness(replies: [["me is"]])
        h.type("My n")
        _ = h.monitor.onKey?(KeyStroke(keyCode: 0, characters: "a", modifiers: [], isRepeat: false))
        try? await Task.sleep(for: .milliseconds(4))
        h.focus.before += "a"
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.backend.requests.map(\.prefix), ["My na"])
    }

    func testTextUnderTheCaretsLineIsOnlyPassedToModelsMeasuredWithIt() async {
        for (reads, context) in [(true, "Window: Re: Lunch\nVisible text:\nJonas wrote:\nLunch on Friday?"), (false, "Window: Re: Lunch")] {
            let h = EngineHarness(replies: [["me"]], context: FakeContextProvider(reply: "Window: Re: Lunch"))
            h.backend.readsTextBelowCaret = reads
            h.focus.after = "\n\nJonas wrote:\n> Lunch on Friday?"
            h.type("My na")
            await h.waitUntil("requested") { h.backend.requests.count == 1 }
            XCTAssertEqual(h.backend.requests[0].context, context)
        }
    }

    func testTextUnderTheCaretsLineStaysOutWhereTabbitIsOff() async {
        let off: [(String, (EngineHarness) -> Void)] = [
            ("a password, code or card field", { $0.focus.isSecure = true }),
            ("a blocked site", { $0.focus.browserHost = "bank.example.com"; $0.preferences.blockedSites = ["bank.example.com"] }),
            ("a blocked app", { $0.preferences.blockedApps.append(BlockedApp(bundleID: $0.focus.bundleID, name: $0.focus.appName)) }),
            ("control: nothing is off", { _ in }),
        ]
        for (name, turnOff) in off {
            let h = EngineHarness(replies: [["me"]])
            h.backend.readsTextBelowCaret = true
            h.focus.after = "\n\nJonas wrote:\n> Lunch on Friday?"
            turnOff(h)
            h.type("My na")
            try? await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(h.backend.requests.isEmpty, !name.hasPrefix("control"), name)
        }
    }

    func testTheModelsThatReadBelowTheCaretAreInTheCatalog() {
        XCTAssertTrue(ModelCatalog.modelsReadingBelowCaret.allSatisfy { ModelCatalog.entry(for: $0) != nil })
        XCTAssertTrue(ModelCatalog.modelsReadingBelowCaret.contains(ModelCatalog.defaultModelID))
    }

    func testContextIsPassedToTheModel() async {
        let provider = FakeContextProvider(reply: "Window: Draft")
        let h = EngineHarness(replies: [["me"]], context: provider)
        h.type("My na")
        await h.waitUntil("requested") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].context, "Window: Draft")

        h.preferences.useScreenContext = false
        h.preferences.useWebPageContext = false
        h.type("x")
        await h.waitUntil("requested again") { h.backend.requests.count == 2 }
        XCTAssertNil(h.backend.requests[1].context)
    }

    func testNothingIsAskedWhenTheModelIsTakenWhileTheContextComesIn() async {
        let provider = FakeContextProvider(reply: "Window: Draft")
        provider.delay = .milliseconds(50)
        let h = EngineHarness(replies: [["me"]], context: provider)
        h.type("My na")
        await h.waitUntil("context asked for") { provider.calls == 1 }
        h.backend.isReady = false
        await h.waitUntil("gave up") { h.engine.lastTry(in: "com.apple.TextEdit")?.outcome == .modelNotReady }
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testContextThatComesInLateReachesAShortReplyWithoutAPause() async {
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let h = EngineHarness(replies: [], context: provider, contextPause: 0.5)
        h.type("Hi")
        await h.waitUntil("requested") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].context, "Window: Chat")

        // The on-screen message the user answers comes in while they type.
        provider.reply = "Window: Chat\nVisible text:\nLunch at noon?"
        provider.isComplete = true
        h.type(" t")
        await h.waitUntil("requested while typing") { h.backend.requests.count == 2 }
        await h.settle()
        h.type("h")
        await h.waitUntil("requested while still typing") { h.backend.requests.count == 3 }
        XCTAssertEqual(h.backend.requests[1].context, "Window: Chat", "asked for again, not waited for")
        XCTAssertEqual(h.backend.requests[2].context, "Window: Chat\nVisible text:\nLunch at noon?",
                       "the first complete context joins a short reply at once")
        XCTAssertEqual(provider.calls, 2)
    }

    func testTypingThroughASuggestionIsNoPause() async {
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let h = EngineHarness(replies: [[], ["me is Alex."], []], context: provider, contextPause: 0.5)
        // Further into a long text, context that comes in late waits for a pause.
        h.focus.before = String(repeating: "I saw the name. ", count: 13)
        h.type("My n")
        await h.waitUntil("first request") { h.backend.requests.count == 1 }
        provider.reply = "Window: Chat\nVisible text:\nLunch at noon?"
        provider.isComplete = true
        h.type("a")
        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.backend.requests[1].context, "Window: Chat")

        for character in "me is Ale" {  // a key every 0.1 s, and no request while they match the suggestion
            try? await Task.sleep(for: .milliseconds(100))
            h.type(String(character))
        }
        try? await Task.sleep(for: .milliseconds(100))
        h.type("z")
        await h.waitUntil("a request for the key that did not match") { h.backend.requests.count == 3 }
        XCTAssertEqual(h.backend.requests[2].context, "Window: Chat", "keys typed through the suggestion are typing")

        try? await Task.sleep(for: .milliseconds(600))
        h.type(" ")
        await h.waitUntil("a request after a pause") { h.backend.requests.count == 4 }
        XCTAssertEqual(h.backend.requests[3].context, "Window: Chat\nVisible text:\nLunch at noon?")
    }

    func testLearnedWordsReachThePrompt() async {
        let h = EngineHarness(replies: [[], []])
        h.type("Ask Kaan ")
        await h.waitUntil("first request") { h.backend.requests.count == 1 }
        h.type("or Kaan ")
        await h.waitUntil("second request") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].vocabulary, ["Kaan"])
    }

    func testTypoFixIsOfferedAndAppliedWithTab() async {
        let h = EngineHarness(replies: [[]], guesses: ["teh": ["the"]])
        h.type("I saw teh ")
        await h.waitUntil("typo shown") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.typo(TypoFix(original: "teh ", corrected: "the "))])
        XCTAssertEqual(h.stats.typosOffered, 1)
        XCTAssertTrue(h.backend.requests.isEmpty, "a typo fix comes before a completion")

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("fixed") { h.focus.before == "I saw the " }
        XCTAssertEqual(h.inserter.deletedCounts, [4])
        XCTAssertEqual(h.inserter.inserted, ["the "])
        XCTAssertEqual(h.stats.typosAccepted, 1)
        await h.waitUntil("completion requested after the fix") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].prefix, "I saw the ")
    }

    func testDismissedTypoIsNotOfferedAgain() async {
        let h = EngineHarness(replies: [[], []], guesses: ["teh": ["the"]])
        h.type("I saw teh ")
        await h.waitUntil("typo shown") { h.presenter.isVisible }
        h.press(EngineHarness.escape)

        h.type("and teh ")
        await h.waitUntil("completion requested") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.stats.typosOffered, 1)
    }

    /// A suggestion after a misspelled word starts with a space: typing it does not skip the check of that word.
    func testATypoIsFoundWhenTheSpaceGoesThroughASuggestion() async {
        let h = EngineHarness(replies: [[" name is"]], guesses: ["teh": ["the"]])
        h.type("I saw teh")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.type(" ")
        await h.waitUntil("the fix takes its place") { h.presenter.events.last == .typo(TypoFix(original: "teh ", corrected: "the ")) }
        XCTAssertEqual(h.backend.requests.count, 1)
        XCTAssertTrue(h.presenter.isVisible)
    }

    /// The suggestion can start inside the typed word, or repeat it: typed by hand, it is checked all the same.
    func testATypoIsFoundWhenItsLastLettersGoThroughASuggestion() async {
        let h = EngineHarness(replies: [["h name is"]], knownWords: ["i", "saw", "teh", "name", "is"], guesses: ["teh": ["the"]])
        h.type("I saw te")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.spellChecker.knownWords.remove("teh")
        h.type("h ")
        await h.waitUntil("the fix takes its place") { h.presenter.events.last == .typo(TypoFix(original: "teh ", corrected: "the ")) }
    }

    func testAnAcceptedWordIsNotCheckedForTypos() async {
        let h = EngineHarness(replies: [[" teh, name is"]], guesses: ["teh": ["the"]])
        h.type("I saw")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.press(EngineHarness.tab)
        await h.waitUntil("accepted") { h.focus.before.hasPrefix("I saw teh") }
        await h.settle()
        XCTAssertEqual(h.stats.typosOffered, 0)
    }

    func testASuggestionStaysWhenTheWordBeforeItIsRight() async {
        let h = EngineHarness(replies: [[" name is"]])
        h.type("I saw the")
        await h.waitUntil("shown") { h.presenter.isVisible }
        h.type(" ")
        await h.waitUntil("updated") { h.presenter.events.last == .update("name is") }
        XCTAssertEqual(h.stats.typosOffered, 0)
    }

    func testATypoFixPassedOverOnceIsOfferedOnceMore() async {
        let h = EngineHarness(replies: [[], []], guesses: ["teh": ["the"]])
        h.type("I saw teh ")
        await h.waitUntil("typo shown") { h.presenter.isVisible }
        h.type("and teh ")
        await h.waitUntil("shown again") { h.stats.typosOffered == 2 }
        h.type("or teh ")
        await h.waitUntil("completion requested") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.stats.typosOffered, 2)
        XCTAssertEqual(h.vocabulary.words, [], "a typo is not learned like a name")
    }

    func testTyposAreNotFixedWhenTurnedOff() async {
        let h = EngineHarness(replies: [[]], guesses: ["teh": ["the"]])
        h.preferences.fixTypos = false
        h.type("I saw teh ")
        await h.waitUntil("completion requested") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.stats.typosOffered, 0)
    }

    func testStopDetachesFromTheKeyboard() {
        let h = EngineHarness(replies: [])
        h.engine.stop()
        XCTAssertNil(h.monitor.onKey)
        XCTAssertNil(h.monitor.onCaretMayHaveMoved)
        XCTAssertNil(h.monitor.onClick)
    }
}

@MainActor
final class EngineWriterNameTests: XCTestCase {
    func testRequestsCarryTheNameFromPreferences() async {
        let h = EngineHarness(replies: [["me", " is"], [" Alex."]])
        h.preferences.userName = "  Maya Rossi "
        h.type("My na")
        await h.waitUntil("the model was asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].writerName, "Maya Rossi")

        h.preferences.userName = ""
        await h.settle()
        h.type("x")
        await h.waitUntil("asked again") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].writerName, "", "a cleared name leaves the prompt")
    }
}
