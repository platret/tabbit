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

    func testTheFirstCompleteAnswerJoinsAtOnceWhileTheTextIsShort() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = makeCache(provider) { clock }
        let field = focus.snapshot()!

        let first = await cache.context(for: field)
        XCTAssertEqual(first, "Window: Chat")
        XCTAssertEqual(provider.calls, 1)

        // The slow source has come in since.
        provider.reply = Self.withMessage
        provider.isComplete = true
        clock.addTimeInterval(0.2)
        let typing = await cache.context(for: field)
        XCTAssertEqual(typing, "Window: Chat", "the request does not wait for the answer it asks for")
        await settle()
        XCTAssertEqual(provider.calls, 2, "a partial answer is asked for again")

        clock.addTimeInterval(0.2)
        let stillTyping = await cache.context(for: field)
        XCTAssertEqual(stillTyping, Self.withMessage, "a short reply gets the message it answers without a pause")
        clock.addTimeInterval(0.2)
        let next = await cache.context(for: field)
        XCTAssertEqual(next, Self.withMessage)
        XCTAssertEqual(provider.calls, 2, "a complete answer is not asked for again")
    }

    func testInALongTextALaterAnswerWaitsForThePause() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = makeCache(provider) { clock }
        focus.before = String(repeating: "x", count: ContextCache.shortTextLimit)
        let field = focus.snapshot()!

        _ = await cache.context(for: field)
        provider.reply = Self.withMessage
        provider.isComplete = true
        for _ in 0..<5 {
            clock.addTimeInterval(0.2)
            let typing = await cache.context(for: field)
            XCTAssertEqual(typing, "Window: Chat", "the whole prompt is read again only at a pause")
            await settle()
        }

        clock.addTimeInterval(1.5)
        let afterPause = await cache.context(for: field)
        XCTAssertEqual(afterPause, Self.withMessage)
        XCTAssertEqual(provider.calls, 2)
    }

    func testKeysThatBringNoRequestAreTypingToo() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = makeCache(provider) { clock }
        focus.before = String(repeating: "x", count: ContextCache.shortTextLimit)
        let field = focus.snapshot()!

        _ = await cache.context(for: field)
        provider.reply = Self.withMessage
        provider.isComplete = true
        clock.addTimeInterval(0.2)
        _ = await cache.context(for: field)
        await settle()

        // Typing through a suggestion: a key every 0.2 s, and no request until a key does not match.
        for _ in 0..<8 {
            clock.addTimeInterval(0.2)
            cache.noteTyping()
        }
        clock.addTimeInterval(0.2)
        let typing = await cache.context(for: field)
        XCTAssertEqual(typing, "Window: Chat", "the user never stopped, although the last request was long ago")

        clock.addTimeInterval(1.5)
        cache.noteTyping()
        clock.addTimeInterval(0.05)
        let afterPause = await cache.context(for: field)
        XCTAssertEqual(afterPause, Self.withMessage, "the request after the key that ended the pause")
    }

    func testTheSameTextFromALaterAskNeedsNoPause() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = makeCache(provider) { clock }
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

    func testARequestAfterAPauseDoesNotWaitForALookup() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = makeCache(provider) { clock }
        let field = focus.snapshot()!

        _ = await cache.context(for: field)
        provider.reply = Self.withMessage
        provider.isComplete = true
        provider.delay = .milliseconds(300)
        clock.addTimeInterval(3)
        let started = ContinuousClock.now
        let afterPause = await cache.context(for: field)

        XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(100), "only the first request in a field waits")
        XCTAssertEqual(afterPause, "Window: Chat")
        await settle()
        XCTAssertEqual(provider.calls, 2, "it asks again in the background")
    }

    func testALateAnswerIsAskedForWhileNoRequestDoes() async {
        var clock = Date(timeIntervalSince1970: 0)
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = makeCache(provider, retryDelay: .milliseconds(20)) { clock }
        let field = focus.snapshot()!

        _ = await cache.context(for: field)
        provider.reply = Self.withMessage
        provider.isComplete = true
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(provider.calls, 2, "asked again once, and the answer was complete")

        clock.addTimeInterval(3)
        let started = ContinuousClock.now
        let afterPause = await cache.context(for: field)
        XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(20))
        XCTAssertEqual(afterPause, Self.withMessage, "the complete answer was in before the user came back")
        XCTAssertEqual(provider.calls, 2)
    }

    func testAPartialAnswerIsAskedForAgainOnlyAFewTimesWithoutRequests() async {
        let provider = FakeContextProvider(reply: "Window: Chat")
        provider.isComplete = false
        let cache = makeCache(provider, retryDelay: .milliseconds(10)) { Date(timeIntervalSince1970: 0) }

        _ = await cache.context(for: focus.snapshot()!)
        try? await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(provider.calls, 4, "three more times, then only when a request comes")
    }

    func testAnAnswerIsRenewedBeforeItRunsOut() async {
        let start = Date(timeIntervalSince1970: 0)
        var clock = start
        let provider = FakeContextProvider(reply: Self.withMessage)
        let cache = makeCache(provider, lifetime: 10) { clock }
        let field = focus.snapshot()!

        for time in stride(from: 0.0, through: 24, by: 0.5) {  // typing without a pause, past several lifetimes
            clock = start + time
            let started = ContinuousClock.now
            let context = await cache.context(for: field)
            XCTAssertEqual(context, Self.withMessage, "at \(time) s")
            if time > 0 { XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(20), "at \(time) s") }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(provider.calls, 4, "asked again at 7.5, 15 and 22.5 s, three quarters into each lifetime")
    }

    func testARenewedAnswerThatDiffersJoinsWhenTheOldOneRunsOut() async {
        let start = Date(timeIntervalSince1970: 0)
        var clock = start
        let provider = FakeContextProvider(reply: "Window: Chat\nVisible text:\nOld message")
        let cache = makeCache(provider, lifetime: 10) { clock }
        let field = focus.snapshot()!

        var seen: [(time: Double, context: String?)] = []
        for time in stride(from: 0.0, through: 14, by: 0.5) {  // typing without a pause
            if time == 7.5 { provider.reply = "Window: Chat\nVisible text:\nNew message" }
            clock = start + time
            let context = await cache.context(for: field)
            seen.append((time, context))
            try? await Task.sleep(for: .milliseconds(5))
        }

        let changes = zip(seen, seen.dropFirst()).filter { $0.context != $1.context }.map { $1.time }
        XCTAssertEqual(changes, [10], "one change, when the answer in the prompt runs out")
        XCTAssertEqual(seen.last?.context, "Window: Chat\nVisible text:\nNew message")
        XCTAssertEqual(provider.calls, 2)
    }

    func testAPartialRenewalNeverPushesOutACompleteAnswer() async {
        let start = Date(timeIntervalSince1970: 0)
        var clock = start
        let provider = FakeContextProvider(reply: Self.withMessage)
        let cache = makeCache(provider, lifetime: 10) { clock }
        let field = focus.snapshot()!

        // The screen is slow when the answer is renewed, and still slow after a pause.
        var script: [(time: Double, isComplete: Bool)] = stride(from: 0.0, through: 7, by: 0.5).map { ($0, true) }
        script += [(7.5, false), (9, false), (9.2, true)]
        script += stride(from: 9.4, through: 12, by: 0.2).map { ($0, true) }
        for (time, isComplete) in script {
            provider.isComplete = isComplete
            provider.reply = isComplete ? Self.withMessage : "Window: Chat"
            clock = start + time
            let context = await cache.context(for: field)
            XCTAssertEqual(context, Self.withMessage, "at \(time) s")
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private static let withMessage = "Window: Chat\nVisible text:\nLunch at noon?"

    /// Partial answers are asked for again only by requests, unless a test says otherwise.
    private func makeCache(_ provider: FakeContextProvider, lifetime: TimeInterval = 20,
                           retryDelay: Duration = .seconds(60), now: @escaping () -> Date) -> ContextCache {
        ContextCache(provider: provider, timeout: .seconds(1), lifetime: lifetime, pause: 1, retryDelay: retryDelay,
                     now: now)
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
