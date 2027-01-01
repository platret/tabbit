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

    /// The model is not told about Swiss spelling, so a ß can come at any place: here in the word being typed, on its own
    /// between two pieces, and as a capital.
    func testNoEszettShowsWhereverItArrives() async {
        let h = EngineHarness(replies: [["ß", "e", " ist gro", "ß", " und HEI", "ẞ"]])
        h.preferences.swissSpelling = true
        h.focus.before = LanguageSamples.german + " Unsere Str"
        h.type("a")

        await h.waitUntil("the stream finished") { h.presenter.events.last == .update("sse ist gross und HEISS") }
        let shown = h.presenter.events.compactMap { event -> String? in
            switch event {
            case .show(let text), .update(let text): return text
            default: return nil
            }
        }
        XCTAssertEqual(shown.filter { $0.contains("ß") || $0.contains("ẞ") }, [])
    }

    /// Typing "ss" goes on through a suggestion the model wrote with ß, also while the rest still comes in.
    func testTypingAlongASuggestionWrittenWithEszett() async {
        let h = EngineHarness(replies: [[" der Straß", "e", " ist", " groß"]])
        h.preferences.swissSpelling = true
        h.focus.before = german
        h.backend.delayBeforeEachPiece = .milliseconds(80)
        h.type("n")
        await h.waitUntil("the start shows") { h.presenter.events == [.show(" der Strass")] }

        h.type(" der Stras")
        await h.waitUntil("the rest came in") { h.presenter.events.last == .update("se ist gross") }
        h.type("se ist gros")
        await h.waitUntil("one letter is left") { h.presenter.events.last == .update("s") }
        XCTAssertEqual(h.backend.requests.count, 1, "typing along never asks the model again")
        XCTAssertFalse(h.presenter.events.contains(.hide))
    }

    /// French has a narrow no-break space before "?" in some apps. The space bar types an ordinary one.
    func testAnOrdinarySpaceGoesOnThroughANarrowOne() async {
        let h = EngineHarness(replies: [[" l'école\u{202F}?"]])
        h.focus.before = "Salut\u{202F}! Est-ce que tu viens "
        h.type("à")
        await h.waitUntil("shown") { h.presenter.isVisible }

        h.type(" l'école ")
        await h.waitUntil("only the mark is left") { h.presenter.events.last == .update("?") }
        XCTAssertEqual(h.backend.requests.count, 1)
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
