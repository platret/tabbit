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
