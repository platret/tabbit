import XCTest
@testable import Tabbit

@MainActor
final class FieldWatchTests: XCTestCase {
    private func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    func testASlowLookMakesTheNextOneWait() async {
        let watch = FieldWatch(pause: .milliseconds(10))
        var looks = 0
        watch.start(isThere: { looks += 1; usleep(30_000); return true }, onGone: {})
        await wait(400)
        XCTAssertEqual(looks, 1, "30 ms of looking, so 600 ms of waiting")
        watch.stop()
    }

    func testStartingOverPutsTheLookOff() async {
        let watch = FieldWatch(pause: .milliseconds(200))
        var looks = 0
        for _ in 0..<10 {
            watch.start(isThere: { looks += 1; return true }, onGone: {})
            await wait(30)
        }
        XCTAssertEqual(looks, 0)
        watch.stop()
    }

    func testGoneIsToldOnce() async {
        let watch = FieldWatch(pause: .milliseconds(5))
        var looks = 0, told = 0
        watch.start(isThere: { looks += 1; return false }, onGone: { told += 1 })
        await wait(200)
        XCTAssertEqual(looks, 2)
        XCTAssertEqual(told, 1)
    }
}

/// Issue 85: a window that closes by itself, without a key, a click or an app switch.
@MainActor
final class EngineClosedWindowTests: XCTestCase {
    private func harness(_ replies: [[String]], guesses: [String: [String]] = [:], check: Duration = .milliseconds(20)) -> EngineHarness {
        EngineHarness(replies: replies, guesses: guesses, fieldCheck: check)
    }

    private func closeWindow(_ h: EngineHarness) async {
        h.focus.isFocused = false
        await h.waitUntil("nothing shows any more") { !h.presenter.isVisible && h.presenter.choices.isEmpty }
    }

    func testTheSuggestionGoesWithItsWindow() async {
        let h = harness([["me is Alex."]])
        h.type("My na")
        await h.waitUntil("it shows") { h.presenter.isVisible }
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(h.presenter.isVisible, "it stays while the window is there")
        await closeWindow(h)
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough)
        XCTAssertEqual(h.inserter.inserted, [])
    }

    func testTheSuggestionGoesAfterTypingAlong() async {
        let h = harness([["me is Alex."]])
        h.type("My na")
        await h.waitUntil("it shows") { h.presenter.isVisible }
        h.type("me")
        await h.waitUntil("it follows") { h.presenter.events.last == .update(" is Alex.") }
        await closeWindow(h)
    }

    func testATypoFixGoesWithItsWindow() async {
        let h = harness([], guesses: ["teh": ["the"]])
        h.type("I saw teh ")
        await h.waitUntil("the fix shows") { h.presenter.isVisible }
        await closeWindow(h)
    }

    func testTheListWithoutASuggestionGoesWithItsWindow() async {
        let h = harness([[]])
        h.preferences.swissSpelling = false
        h.backend.choices = [" Alex", " the"]
        h.type("My name is")
        await h.waitUntil("the list shows") { !h.presenter.choices.isEmpty }
        XCTAssertFalse(h.presenter.isVisible)
        await closeWindow(h)
    }

    func testItStaysWhenOneLookFailsAndDuringAScreenshot() async {
        let h = harness([["me is Alex."]])
        var isHeld = false
        h.engine.isHeld = { isHeld }
        h.type("My na")
        await h.waitUntil("it shows") { h.presenter.isVisible }
        isHeld = true
        h.focus.isFocused = false
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(h.presenter.isVisible)
        h.focus.isFocused = true
        h.focus.failNextReads(1)
        isHeld = false
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(h.presenter.isVisible)
    }

    func testNothingIsLookedAtWhileTypingOrWithoutASuggestion() async {
        let h = harness([["me is Alex and I live here."]], check: .milliseconds(300))
        h.type("My na")
        await h.waitUntil("it shows") { h.presenter.isVisible }
        for letter in "me is Alex and" {
            h.type(String(letter))
            try? await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertTrue(h.presenter.isVisible)
        XCTAssertEqual(h.focus.glanceCount, 0)
        h.press(EngineHarness.escape)
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(h.focus.glanceCount, 0)
    }
}
