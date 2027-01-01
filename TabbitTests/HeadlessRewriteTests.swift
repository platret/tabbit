import AppKit
import KeyboardShortcuts
import XCTest
@testable import Tabbit

@MainActor
private final class FakeProgress: RewriteProgressPresenting {
    enum Event: Equatable { case begin, succeed, end(String) }
    private(set) var events: [Event] = []
    func begin(at selectionEnd: CGRect) { events.append(.begin) }
    func succeed() { events.append(.succeed) }
    func end(message: String, near anchor: CGRect) { events.append(.end(message)) }
    func hide() {}
}

/// Rewriting without the panel: what goes into the text, and everything that must keep it out.
@MainActor
final class HeadlessRewriterTests: XCTestCase {
    private let focus = FakeFocus()
    private let progress = FakeProgress()
    private let pasteboard = NSPasteboard(name: .init("HeadlessRewrite-\(UUID().uuidString)"))
    private lazy var inserter = FakeInserter(focus: focus)
    private var problem: String?
    /// What a pretend app copies on ⌘C.
    private var copyable: String?
    private var copied: [String] = []
    private var requests: [String] = []
    private var results: [String] = ["Could you send the Q3 numbers?"]
    private var failure: Error?
    private var duration: Duration = .milliseconds(60)

    private lazy var runner = HeadlessRewriter(
        focus: focus,
        reader: RewriteTargetReader(
            focus: focus,
            copier: RewriteSelectionCopier(pasteboard: pasteboard, timeout: .milliseconds(30), refusal: { _ in .never },
                                           sendCopyCommand: { [unowned self] in
                                               guard let copyable else { return }
                                               pasteboard.clearContents()
                                               pasteboard.setString(copyable, forType: .string)
                                           }),
            problem: { [unowned self] in problem }),
        inserter: inserter,
        progress: progress,
        rewrite: { [unowned self] text, _ in
            requests.append(text)
            let result = results.count > 1 ? results.removeFirst() : results[0]
            // Like a cancelled model stream: ends early, without an error.
            try? await Task.sleep(for: duration)
            if let failure { throw failure }
            return result
        },
        copy: { [unowned self] in copied.append($0) }
    )

    private static let shorter = RewriteInstruction(tone: .shorter, custom: nil)!
    private static let escape = KeyStroke(keyCode: 53, characters: "\u{1B}", modifiers: [], isRepeat: false)
    private static let letter = KeyStroke(keyCode: 0, characters: "a", modifiers: [], isRepeat: false)
    private static let stopped = FakeProgress.Event.end(HeadlessRewriter.stoppedMessage)
    private static let wasCopied = FakeProgress.Event.end(HeadlessRewriter.copiedMessage)

    override func setUp() async throws {
        focus.before = "Hi Tom, "
        focus.selected = "hey can u send the q3 numbers "
        focus.after = "Bye"
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    private func wait(until condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func start() async {
        runner.run(Self.shorter)
        await wait { progress.events.contains(.begin) }
    }

    /// Long enough for a rewrite that was not really stopped to show up.
    private func outlast() async { try? await Task.sleep(for: .milliseconds(150)) }

    func testReplacesTheSelectionAndKeepsItsSpaces() async {
        await start()
        await wait { !runner.isRunning }
        XCTAssertEqual(requests, ["hey can u send the q3 numbers "])
        XCTAssertEqual(inserter.replacements, ["Could you send the Q3 numbers? "])
        XCTAssertEqual(progress.events, [.begin, .succeed])
        XCTAssertEqual(copied, [])
    }

    func testARewriteTheUserAsksForStillWorksOnABlockedSite() async {
        focus.browserHost = "bank.example.com"
        focus.isBlockedHost = { _ in true }
        XCTAssertEqual(focus.snapshot()?.selectedText, "", "suggestions don't get to see it")
        await start()
        await wait { !runner.isRunning }
        XCTAssertEqual(requests, ["hey can u send the q3 numbers "])
        XCTAssertEqual(progress.events, [.begin, .succeed])
    }

    func testEscStopsAndIsTakenOnlyWhileItRuns() async {
        XCTAssertEqual(runner.handle(Self.escape), .passThrough)
        await start()
        XCTAssertEqual(runner.handle(Self.escape), .swallow)
        XCTAssertEqual(runner.handle(Self.escape), .passThrough)
        await outlast()
        XCTAssertEqual(inserter.replacements, [])
        XCTAssertEqual(copied, [])
        XCTAssertEqual(progress.events, [.begin, Self.stopped])
    }

    func testTypingStopsAndStillTypes() async {
        await start()
        XCTAssertEqual(runner.handle(Self.letter), .passThrough)
        await outlast()
        XCTAssertEqual(inserter.replacements, [])
        XCTAssertEqual(progress.events, [.begin, Self.stopped])
    }

    func testAClickStops() async {
        await start()
        runner.caretMayHaveMoved()
        runner.clicked()
        await outlast()
        XCTAssertEqual(inserter.replacements, [])
        XCTAssertEqual(progress.events, [.begin, Self.stopped])
    }

    func testScrollingGoesOnWhereTheSelectionCanBeRead() async {
        await start()
        runner.caretMayHaveMoved()
        await wait { !runner.isRunning }
        XCTAssertEqual(progress.events, [.begin, .succeed])
    }

    func testAnotherAppStops() async {
        await start()
        focus.bundleID = "com.apple.mail"
        runner.caretMayHaveMoved()
        await outlast()
        XCTAssertEqual(inserter.replacements, [])
        XCTAssertEqual(copied, [])
        XCTAssertEqual(progress.events, [.begin, Self.stopped])
    }

    /// Nothing could tell later that the caret moved.
    func testAnyMoveStopsWhereTheSelectionIsHidden() async {
        focus.selected = ""
        copyable = "hey can u"
        await start()
        XCTAssertEqual(requests, ["hey can u"])
        runner.caretMayHaveMoved()
        await outlast()
        XCTAssertEqual(progress.events, [.begin, Self.stopped])
    }

    func testAnotherSelectionIsNeverReplaced() async {
        await start()
        focus.selected = "Bye"
        await wait { !runner.isRunning }
        XCTAssertEqual(inserter.replacements, [])
        XCTAssertEqual(copied, ["Could you send the Q3 numbers? "])
        XCTAssertEqual(progress.events, [.begin, Self.wasCopied])
    }

    func testTheSameWordsElsewhereAreNotReplaced() async {
        await start()
        focus.before = "Hi Tom, hey can u send the q3 numbers and "
        await wait { !runner.isRunning }
        XCTAssertEqual(inserter.replacements, [])
        XCTAssertEqual(progress.events, [.begin, Self.wasCopied])
    }

    func testTextOutsideAFieldIsCopied() async {
        focus.isFocused = false
        copyable = "hey can u"
        await start()
        await wait { !runner.isRunning }
        XCTAssertEqual(copied, ["Could you send the Q3 numbers?"])
        XCTAssertEqual(progress.events, [.begin, Self.wasCopied])
    }

    func testASecondPressStartsOver() async {
        results = ["first", "second"]
        await start()
        runner.run(Self.shorter)
        await wait { requests.count == 2 && !runner.isRunning }
        XCTAssertEqual(inserter.replacements, ["second "])
    }

    func testRefusals() async {
        focus.isSecure = true
        runner.run(Self.shorter)
        await wait { !runner.isRunning }
        focus.isSecure = false
        problem = "No model"
        runner.run(Self.shorter)
        await wait { !runner.isRunning }
        problem = nil
        focus.selected = ""
        runner.run(Self.shorter)
        await wait { !runner.isRunning }
        XCTAssertEqual(progress.events, [.end("Rewriting is off in password fields"), .end("No model"), .end("Select some text first")])
        XCTAssertEqual(requests, [])
    }

    func testAFailureSaysWhyAndLeavesTheTextAlone() async {
        failure = TabbitIntentError.emptyResult(translating: false)
        await start()
        await wait { !runner.isRunning }
        XCTAssertEqual(inserter.replacements, [])
        XCTAssertEqual(progress.events, [.begin, .end(RewriteInstruction.emptyResultMessage(translating: false))])
    }

    /// The copier gives the user's clipboard back only when it runs to its end.
    func testStoppingWhileTheSelectionIsCopiedGivesTheClipboardBack() async {
        pasteboard.clearContents()
        pasteboard.setString("mine", forType: .string)
        focus.selected = ""
        copyable = "hey can u"
        runner.run(Self.shorter)
        await Task.yield()
        XCTAssertEqual(runner.handle(Self.letter), .passThrough)
        await outlast()
        XCTAssertEqual(pasteboard.string(forType: .string), "mine")
        XCTAssertEqual(requests, [])
    }
}

@MainActor
final class RewritePresetShortcutsTests: XCTestCase {
    private let preferences = Preferences(defaults: UserDefaults(suiteName: "PresetShortcuts-\(UUID().uuidString)")!)
    private var handlers: [RewritePreset.ID: @MainActor () -> Void] = [:]
    private var cleared: [RewritePreset.ID] = []
    private var pressed: [RewritePreset] = []

    private lazy var shortcuts = RewritePresetShortcuts(preferences: preferences, actions: .init(
        listen: { [unowned self] in handlers[$0] = $1 },
        ignore: { [unowned self] in handlers[$0] = nil },
        clear: { [unowned self] in cleared.append($0) }))

    private func settle() async { try? await Task.sleep(for: .milliseconds(50)) }

    func testNamesHaveNoDotAndAreAllDifferent() {
        let ids = RewritePreset.defaults.map(\.id) + [.custom(UUID()), .custom(UUID())]
        let names = ids.map(\.shortcutName.rawValue)
        XCTAssertTrue(names.allSatisfy { !$0.contains(".") })
        XCTAssertEqual(Set(names).count, ids.count)
    }

    func testFollowsTheListAndClearsWhatWasDeleted() async {
        shortcuts.start { [unowned self] in pressed.append($0) }
        XCTAssertEqual(Set(handlers.keys), Set(RewritePreset.defaults.map(\.id)))

        let own = RewritePreset(id: .custom(UUID()), ownName: "Boss", ownPrompt: "Be polite.", isHidden: true)
        preferences.rewritePresets.append(own)
        await settle()
        handlers[own.id]?()
        XCTAssertEqual(pressed, [own], "a hidden preset keeps its shortcut")

        preferences.rewritePresets[preferences.rewritePresets.count - 1].ownPrompt = "Be brief."
        await settle()
        handlers[own.id]?()
        XCTAssertEqual(pressed.last?.prompt, "Be brief.")
        XCTAssertEqual(cleared, [])

        preferences.rewritePresets.removeLast()
        await settle()
        XCTAssertNil(handlers[own.id])
        XCTAssertEqual(cleared, [own.id])
    }

    func testStoppingKeepsTheRecordedShortcuts() async {
        shortcuts.start { _ in }
        shortcuts.stop()
        XCTAssertTrue(handlers.isEmpty)
        XCTAssertEqual(cleared, [])
    }

    func testConflictsNameWhatUsesTheShortcut() {
        let keys = KeyboardShortcuts.Shortcut(.r, modifiers: [.control, .option])
        let casual = RewritePreset.ID.tone(.casual).shortcutName
        let uses = ShortcutConflicts.uses(presets: RewritePreset.defaults)
        func title(except name: KeyboardShortcuts.Name, takenBy owner: KeyboardShortcuts.Name) -> String? {
            ShortcutConflicts.title(using: keys, except: name, in: uses, current: { $0 == owner ? keys : nil })
        }
        XCTAssertEqual(title(except: RewritePreset.ID.tone(.shorter).shortcutName, takenBy: casual), "Casual")
        XCTAssertEqual(title(except: casual, takenBy: .rewriteSelection), "Rewrite selected text")
        XCTAssertNil(title(except: casual, takenBy: casual), "recording the same keys again is fine")
    }
}
