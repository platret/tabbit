import XCTest
@testable import Tabbit

/// Writing style, language and text shortcuts working side by side in one engine: each one keeps to its own job.
@MainActor
final class EngineFeatureInteractionTests: XCTestCase {
    private let german = LanguageSamples.german + " Wir treffen uns a"

    func testWebMailInABrowserIsProfessional() async {
        let h = EngineHarness(replies: [[" soon"]])
        h.focus.bundleID = "com.google.Chrome"
        h.focus.appName = "Google Chrome"
        h.focus.browserHost = "mail.google.com"
        h.type("See you")
        await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
        XCTAssertEqual(h.backend.requests.last?.writingStyle, .professional)
    }

    func testOtherSitesInABrowserUseTheDefault() async {
        let h = EngineHarness(replies: [[" soon"]])
        h.preferences.writingStyleDefault = .short
        h.focus.bundleID = "com.google.Chrome"
        h.focus.appName = "Google Chrome"
        h.focus.browserHost = "xmail.google.com"
        h.type("See you")
        await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
        XCTAssertEqual(h.backend.requests.last?.writingStyle, .short)
    }

    func testStyleAndLanguageTravelInTheSameRequest() async {
        let h = EngineHarness(replies: [[" der Straße"]])
        h.preferences.swissSpelling = true
        h.focus.bundleID = "com.apple.mail"
        h.focus.appName = "Mail"
        h.focus.before = german
        h.type("n")
        await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
        let request = h.backend.requests.last
        XCTAssertEqual(request?.writingStyle, .professional)
        XCTAssertEqual(request?.language, .german)
        XCTAssertEqual(request?.swissSpelling, true)
    }

    func testAShortcutIsInsertedExactlyAsTheUserWroteItEvenWithSwissSpelling() async {
        let h = EngineHarness(replies: [])
        h.backend.isReady = false
        h.preferences.swissSpelling = true
        h.preferences.textShortcuts = [TextShortcut(trigger: ";gr", expansion: "Liebe Grüße")]
        h.type("Hallo ;gr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .shortcut(ShortcutExpansion(trigger: ";gr", text: "Liebe Grüße")))

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("expanded") { h.focus.before == "Hallo Liebe Grüße" }
        XCTAssertEqual(h.inserter.inserted, ["Liebe Grüße"], "the user's own text is never respelled")
    }

    func testAShortcutNeverAsksTheModelSoNoStyleOrLanguageIsSent() async {
        let h = EngineHarness(replies: [[" soon"]])
        h.focus.bundleID = "com.apple.mail"
        h.focus.appName = "Mail"
        h.preferences.textShortcuts = [TextShortcut(trigger: ";thx", expansion: "Thanks for the quick reply.")]
        h.type("Hi ;thx")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
    }
}
