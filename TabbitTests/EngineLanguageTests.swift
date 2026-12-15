import AppKit
import XCTest
@testable import Tabbit

@MainActor
final class EngineLanguageTests: XCTestCase {
    private let german = LanguageSamples.german + " Wir treffen uns a"

    func testSwissSpellingTakesTheEszettOutOfGermanSuggestions() async {
        let h = EngineHarness(replies: [[" der", " Straße"]])
        h.preferences.swissSpelling = true
        h.focus.before = german
        h.type("n")

        await h.waitUntil("the stream finished") { h.stats.shownWords == [2] }
        XCTAssertEqual(h.presenter.events, [.show(" der"), .update(" der Strasse")])
        let request = h.backend.requests.last
        XCTAssertEqual(request?.language, .german)
        XCTAssertEqual(request?.swissSpelling, true)

        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("accepted") { h.focus.before.hasSuffix(" an der Strasse") }
        XCTAssertFalse(h.focus.before.contains("ß"))
    }

    func testWithoutSwissSpellingTheEszettStays() async {
        let h = EngineHarness(replies: [[" der Straße"]])
        h.preferences.swissSpelling = false
        h.focus.before = german
        h.type("n")

        await h.waitUntil("shown") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(" der Straße")])
        XCTAssertEqual(h.backend.requests.last?.language, .german)
        XCTAssertEqual(h.backend.requests.last?.swissSpelling, false)
    }

    func testLearnedPhrasesAreSpelledTheSwissWayToo() async {
        let h = EngineHarness(replies: [])
        h.preferences.swissSpelling = true
        h.preferences.learnedPhrases = ["Liebe Grüße aus Zürich"]
        h.type("Liebe Gr")
        await h.waitUntil("the phrase shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("üsse aus Zürich")])
    }

    func testFrenchAndShortTextReachTheModel() async {
        let h = EngineHarness(replies: [[" demain."], [" there."]])
        h.preferences.swissSpelling = true
        h.focus.before = LanguageSamples.french + " On se voit"
        h.type(" ")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].language, .french)

        h.focus.before = ""
        h.type("Hi")
        await h.waitUntil("asked again") { h.backend.requests.count == 2 }
        XCTAssertNil(h.backend.requests[1].language, "the field was cleared, and two letters say nothing yet")
    }

    func testTheLanguageStaysForTheFieldWhileTyping() async {
        let h = EngineHarness(replies: [[" der"], [" ist"]])
        h.preferences.swissSpelling = false
        h.focus.before = german
        h.type("n")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        await h.waitUntil("shown") { h.presenter.isVisible }
        // Longer text in the same field that on its own reads as English (say, pasted in).
        h.focus.before = String(repeating: LanguageSamples.english + " ", count: 3)
        h.type("I")
        XCTAssertEqual(LanguageDetection.detect(h.focus.before), .english)
        await h.waitUntil("asked again") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests[1].language, .german, "the header stays the same in one field")
    }

    func testSwissSpellingKeepsSsWordsFromBeingFixed() async {
        let h = EngineHarness(replies: [[], []], knownWords: ["die", "straße"], guesses: ["strasse": ["Straße"]])
        h.preferences.swissSpelling = true
        h.focus.before = LanguageSamples.german + " Wir nehmen die"
        h.type(" strasse ")
        await h.waitUntil("asked the model") { h.backend.requests.count == 1 }
        XCTAssertFalse(h.presenter.events.contains { if case .typo = $0 { return true } else { return false } })

        let off = EngineHarness(replies: [], knownWords: ["die", "straße"], guesses: ["strasse": ["Straße"]])
        off.preferences.swissSpelling = false
        off.focus.before = LanguageSamples.german + " Wir nehmen die"
        off.type(" strasse ")
        await off.waitUntil("the fix shows") { off.presenter.isVisible }
        XCTAssertEqual(off.presenter.events.last, .typo(TypoFix(original: "strasse ", corrected: "Straße ")))
    }
}
