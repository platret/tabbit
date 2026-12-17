import AppKit
import XCTest
@testable import Tabbit

@MainActor
final class EngineContextCacheTests: XCTestCase {
    private let focus = FakeFocus()

    func testCachesPerFieldForItsLifetime() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "page text")
        let cache = ContextCache(provider: provider, timeout: .seconds(1), lifetime: 10, now: { clock })
        let field = focus.snapshot()!

        let first = await cache.context(for: field)
        let second = await cache.context(for: field)
        XCTAssertEqual(first, "page text")
        XCTAssertEqual(second, "page text")
        XCTAssertEqual(provider.calls, 1)

        var otherWindow = field
        otherWindow.windowTitle = "Other"
        _ = await cache.context(for: otherWindow)
        XCTAssertEqual(provider.calls, 2, "a different field is looked up again")

        clock.addTimeInterval(11)
        _ = await cache.context(for: otherWindow)
        XCTAssertEqual(provider.calls, 3, "an old entry expires")
    }

    func testSlowLookupsAreTimeBoxedButStillFillTheCache() async {
        let provider = FakeContextProvider(reply: "on-screen text")
        provider.delay = .milliseconds(150)
        let cache = ContextCache(provider: provider, timeout: .milliseconds(20), lifetime: 60)
        let field = focus.snapshot()!

        let started = Date()
        let missed = await cache.context(for: field)
        XCTAssertNil(missed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.12, "the request does not wait for slow context")

        try? await Task.sleep(for: .milliseconds(200))
        let cached = await cache.context(for: field)
        XCTAssertEqual(cached, "on-screen text")
        XCTAssertEqual(provider.calls, 1)
    }

    func testPartialAnswerIsAskedForAgainAndJoinsAtThePause() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = ContextCache(provider: provider, timeout: .seconds(1), lifetime: 20, pause: 1, now: { clock })
        let field = focus.snapshot()!

        let first = await cache.context(for: field)
        XCTAssertEqual(first, "Window: Chat")
        XCTAssertEqual(provider.calls, 1)

        // The slow source has come in since.
        provider.reply = "Window: Chat\nVisible text:\nLunch at noon?"
        provider.isComplete = true
        clock.addTimeInterval(0.2)
        let typing = await cache.context(for: field)
        XCTAssertEqual(typing, "Window: Chat", "the prompt keeps its context while the user types")
        await settle()
        XCTAssertEqual(provider.calls, 2, "a partial answer is asked for again")

        clock.addTimeInterval(0.2)
        let stillTyping = await cache.context(for: field)
        XCTAssertEqual(stillTyping, "Window: Chat")
        XCTAssertEqual(provider.calls, 2, "a complete answer is not asked for again")

        clock.addTimeInterval(1.5)
        let afterPause = await cache.context(for: field)
        XCTAssertEqual(afterPause, "Window: Chat\nVisible text:\nLunch at noon?")
        clock.addTimeInterval(0.2)
        let next = await cache.context(for: field)
        XCTAssertEqual(next, "Window: Chat\nVisible text:\nLunch at noon?")
        XCTAssertEqual(provider.calls, 2)
    }

    func testTheSameTextFromALaterAskNeedsNoPause() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = ContextCache(provider: provider, timeout: .seconds(1), lifetime: 20, pause: 1, now: { clock })
        let field = focus.snapshot()!

        _ = await cache.context(for: field)
        provider.isComplete = true
        clock.addTimeInterval(0.2)
        _ = await cache.context(for: field)
        await settle()
        for _ in 0..<3 {
            clock.addTimeInterval(0.2)
            let context = await cache.context(for: field)
            XCTAssertEqual(context, "Window: Chat")
        }
        XCTAssertEqual(provider.calls, 2, "once the slow source had nothing to add, the answer is complete")
    }

    func testARequestAfterAPauseWaitsForTheLaterAnswer() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = ContextCache(provider: provider, timeout: .seconds(1), lifetime: 20, pause: 1, now: { clock })
        let field = focus.snapshot()!

        _ = await cache.context(for: field)
        provider.reply = "Window: Chat\nVisible text:\nLunch at noon?"
        provider.isComplete = true
        clock.addTimeInterval(3)
        let afterPause = await cache.context(for: field)
        XCTAssertEqual(afterPause, "Window: Chat\nVisible text:\nLunch at noon?",
                       "the first request after a pause asks again and takes the answer at once")
        XCTAssertEqual(provider.calls, 2)
    }

    func testAnswersRunOutWithTheirLifetimeEvenWhileTyping() async {
        let start = Date(timeIntervalSince1970: 0)
        var clock = start
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = ContextCache(provider: provider, timeout: .seconds(1), lifetime: 10, pause: 1, now: { clock })
        let field = focus.snapshot()!

        _ = await cache.context(for: field)
        provider.reply = "Window: Chat\nVisible text:\nOld message"
        provider.isComplete = true
        clock = start + 0.2
        _ = await cache.context(for: field)
        await settle()

        // Typing without a pause: the later answer waits.
        provider.reply = "Window: Chat\nVisible text:\nNew message"
        for time in stride(from: 0.4, through: 9.8, by: 0.2) {
            clock = start + time
            let context = await cache.context(for: field)
            XCTAssertEqual(context, "Window: Chat")
        }
        // The answer in the prompt runs out 10 s after it was asked for; the waiting one takes its place.
        clock = start + 10.1
        let replaced = await cache.context(for: field)
        XCTAssertEqual(replaced, "Window: Chat\nVisible text:\nOld message")
        XCTAssertEqual(provider.calls, 2)

        // That one runs out 10 s after its own lookup, and the provider is asked afresh.
        clock = start + 10.3
        let renewed = await cache.context(for: field)
        XCTAssertEqual(renewed, "Window: Chat\nVisible text:\nNew message")
        XCTAssertEqual(provider.calls, 3)
    }

    /// Lets a lookup that no request waited for finish and store its answer.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(30))
    }
}

@MainActor
final class EngineHotkeyControllerTests: XCTestCase {
    private var preferences: Preferences!
    private var focus: FakeFocus!
    private var hotkeys: HotkeyController!
    private var toggles = 0

    override func setUp() async throws {
        preferences = Preferences(defaults: UserDefaults(suiteName: "EngineHotkeyControllerTests-\(UUID().uuidString)")!)
        focus = FakeFocus()
        hotkeys = HotkeyController(preferences: preferences, focus: focus)
        toggles = 0
        hotkeys.onToggle = { [unowned self] in toggles += 1 }
    }

    func testToggleGloballyTurnsSuggestionsOffAndBackOn() {
        hotkeys.toggleGlobally()
        XCTAssertFalse(preferences.suggestionsEnabled)
        hotkeys.toggleGlobally()
        XCTAssertTrue(preferences.suggestionsEnabled)
        XCTAssertEqual(toggles, 2)
    }

    func testToggleGloballyEndsAPause() {
        preferences.pausedUntil = Date().addingTimeInterval(600)
        hotkeys.toggleGlobally()
        XCTAssertTrue(preferences.isActive)
        XCTAssertNil(preferences.pausedUntil)
    }

    func testToggleCurrentAppAddsAndRemovesTheFrontmostApp() {
        focus.bundleID = "com.tinyspeck.slackmacgap"
        focus.appName = "Slack"
        hotkeys.toggleCurrentApp()
        XCTAssertTrue(preferences.isBlocked(bundleID: "com.tinyspeck.slackmacgap"))
        XCTAssertEqual(preferences.blockedApps.last, BlockedApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack"))
        hotkeys.toggleCurrentApp()
        XCTAssertFalse(preferences.isBlocked(bundleID: "com.tinyspeck.slackmacgap"))
        XCTAssertTrue(preferences.isBlocked(bundleID: "com.apple.Terminal"), "other entries stay")
        XCTAssertEqual(toggles, 2)
    }

    func testNeverBlocksTabbitItself() {
        focus.bundleID = Brand.bundleID
        hotkeys.toggleCurrentApp()
        XCTAssertFalse(preferences.isBlocked(bundleID: Brand.bundleID))
        XCTAssertEqual(toggles, 0)
    }
}
