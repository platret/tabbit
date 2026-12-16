import XCTest
@testable import Tabbit

/// Text shortcuts through the whole engine, with no model loaded: they must work without one.
@MainActor
final class EngineShortcutTests: XCTestCase {
    private let address = "12 Elm Street"
    private let letterhead = "Alex Muster\nBahnhofstrasse 1\n8001 Zürich"

    private func makeHarness(ready: Bool = false, replies: [[String]] = []) -> EngineHarness {
        let h = EngineHarness(replies: replies)
        h.backend.isReady = ready
        h.preferences.textShortcuts = [
            TextShortcut(trigger: ";addr", expansion: address),
            TextShortcut(trigger: ";home", expansion: letterhead),
            TextShortcut(trigger: ";thx", expansion: "Thanks for the quick reply."),
        ]
        return h
    }

    private func expansion(_ trigger: String, _ text: String) -> FakePresenter.Event {
        .shortcut(ShortcutExpansion(trigger: trigger, text: text))
    }

    func testTypingATriggerShowsItsExpansionWithNoModel() async {
        let h = makeHarness()
        h.type("Hi ;addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, expansion(";addr", address))
        XCTAssertEqual(h.stats.shownWords, [3])
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testTabReplacesTheTriggerWithTheExpansion() async {
        let h = makeHarness()
        h.type("Hi ;addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("expanded") { h.focus.before == "Hi " + self.address }
        XCTAssertEqual(h.inserter.deletedCounts, [5])
        XCTAssertEqual(h.inserter.inserted, [address], "the whole expansion at once, not one word")
        XCTAssertEqual(h.stats.accepted, [.init(words: 3, keystrokesSaved: address.count - 5)])
        XCTAssertFalse(h.presenter.isVisible)
        await h.settle()
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "nothing left to accept")
    }

    func testBacktickDoesTheSame() async {
        let h = makeHarness()
        h.type("Hi ;addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("expanded") { h.focus.before == "Hi " + self.address }
        XCTAssertEqual(h.inserter.deletedCounts, [5])
        XCTAssertEqual(h.inserter.inserted, [address])
    }

    func testArrowsReplaceTheTriggerWithTheWholeExpansion() async {
        let h = makeHarness()
        h.type("Hi ;thx")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("expanded") { h.focus.before == "Hi Thanks for the quick reply." }
        XCTAssertEqual(h.inserter.deletedCounts, [4])
        XCTAssertEqual(h.inserter.inserted, ["Thanks for the quick reply."])

        let word = makeHarness()
        word.type("Hi ;addr")
        await word.waitUntil("the shortcut shows") { word.presenter.isVisible }
        XCTAssertEqual(word.press(EngineHarness.optionRightArrow), .swallow)
        await word.waitUntil("expanded") { word.focus.before == "Hi " + self.address }
        XCTAssertEqual(word.inserter.inserted, [address], "the whole expansion, like Tab")
    }

    func testTheTriggerIsReplacedAsTyped() async {
        let h = makeHarness()
        h.type("(;ADDR")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, expansion(";ADDR", address))
        h.press(EngineHarness.tab)
        await h.waitUntil("expanded") { h.focus.before == "(" + self.address }
    }

    func testEscapeRightAfterBringsTheTriggerBack() async {
        let h = makeHarness()
        h.type("Hi ;addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        h.press(EngineHarness.tab)
        await h.waitUntil("expanded") { h.focus.before == "Hi " + self.address }

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow)
        await h.waitUntil("the trigger is back") { h.focus.before == "Hi ;addr" && h.presenter.isVisible }
        XCTAssertEqual(h.inserter.deletedCounts, [5, address.count])
        XCTAssertEqual(h.inserter.inserted, [address, ";addr"])
        XCTAssertEqual(h.presenter.events.last, expansion(";addr", address), "offered again")
        XCTAssertEqual(h.stats.undone, h.stats.accepted, "the accept is taken back in the statistics")

        h.press(EngineHarness.tab)
        await h.waitUntil("expanded again") { h.focus.before == "Hi " + self.address }
    }

    func testAMultiLineExpansionGoesInWhole() async {
        let h = makeHarness()
        h.focus.before = "Sender:\n"
        h.type(";home")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, expansion(";home", letterhead))
        h.press(EngineHarness.tab)
        await h.waitUntil("expanded") { h.focus.before == "Sender:\n" + self.letterhead }
        XCTAssertEqual(h.inserter.inserted, [letterhead])

        h.press(EngineHarness.escape)
        await h.waitUntil("undone") { h.focus.before == "Sender:\n;home" }
        XCTAssertEqual(h.inserter.deletedCounts, [5, letterhead.count])
    }

    func testPlaceholdersAreFilledIn() async {
        let h = makeHarness()
        h.preferences.textShortcuts = [TextShortcut(trigger: ";today", expansion: "Date: {date}")]
        h.type(";today")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        guard case .shortcut(let shown) = h.presenter.events.last else { return XCTFail("expected a shortcut") }
        XCTAssertEqual(shown.text, TextShortcutExpander.expand("Date: {date}"))
        XCTAssertFalse(shown.text.contains("{date}"))
    }

    func testTypingOnHidesItAndTheTriggerStays() async {
        let h = makeHarness()
        h.type("Hi ;addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(KeyStroke(keyCode: 0, characters: "e", modifiers: [], isRepeat: false)), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)
        await h.settle()
        XCTAssertEqual(h.focus.before, "Hi ;addre")
        XCTAssertTrue(h.inserter.inserted.isEmpty)
    }

    func testNeverInSecureFields() async {
        let h = makeHarness()
        h.focus.isSecure = true
        h.type(";addr")
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough)
    }

    func testNeverInBlockedApps() async {
        let h = makeHarness()
        h.preferences.blockedApps.append(BlockedApp(bundleID: h.focus.bundleID, name: h.focus.appName))
        h.type(";addr")
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
    }

    func testNeverOnBlockedSites() async {
        let h = makeHarness()
        h.focus.browserHost = "mail.example.com"
        h.preferences.blockedSites = ["example.com"]
        h.type(";addr")
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)

        h.focus.browserHost = "notes.example.org"
        h.type(" ;addr")
        await h.waitUntil("shows on other sites") { h.presenter.isVisible }
    }

    func testNotWhileSuggestionsAreOff() async {
        let h = makeHarness()
        h.preferences.suggestionsEnabled = false
        h.type(";addr")
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
    }

    func testTheModelIsNotAskedForATriggerAndNeverGetsTheShortcuts() async {
        let h = makeHarness(ready: true, replies: [[" there"], [" from the model"]])
        h.type("Hi ;addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty, "a typed trigger is answered without the model")

        h.press(EngineHarness.escape)
        h.type(" and")
        await h.waitUntil("the model is asked") { h.backend.requests.count == 1 }
        let request = h.backend.requests[0]
        let sent = [request.prefix, request.suffix, request.context ?? ""] + request.vocabulary + request.phrases
        for shortcut in h.preferences.textShortcuts {
            XCTAssertFalse(sent.contains { $0.contains(shortcut.expansion) }, shortcut.trigger)
        }
        XCTAssertEqual(request.phrases, [])
        XCTAssertEqual(request.vocabulary, [])
    }

    func testTheModelIsNotAskedRightAfterAnExpansion() async {
        let h = makeHarness(ready: true, replies: [[" from the model"]])
        h.type("Send it to ;addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        h.press(EngineHarness.tab)
        await h.waitUntil("expanded") { h.focus.before == "Send it to " + self.address }
        await h.settle()
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty, "accepting a shortcut does not ask the model")
        XCTAssertFalse(h.presenter.isVisible)

        // The next key the user types asks as usual: the expanded text is now part of the field.
        h.type(" ")
        await h.waitUntil("the model is asked") { h.backend.requests.count == 1 }
    }

    func testAnExpansionIsNeverLearnedAsAPhrase() async {
        let h = makeHarness()
        h.preferences.learnPhrases = true
        for round in 1...3 {
            let shown = h.presenter.events.filter { if case .shortcut = $0 { true } else { false } }.count
            h.type(round == 1 ? ";thx" : " ;thx")
            await h.waitUntil("shown \(round)") {
                h.presenter.events.filter { if case .shortcut = $0 { true } else { false } }.count == shown + 1
            }
            XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
            await h.waitUntil("expanded \(round)") { h.focus.before.hasSuffix("Thanks for the quick reply.") }
        }
        h.type(" Ok see you. ")
        await h.settle()
        XCTAssertEqual(h.preferences.learnedPhrases, [])
        XCTAssertEqual(h.phrases.phrases, [])
    }
}
