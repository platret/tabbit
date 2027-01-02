import XCTest
@testable import Tabbit

@MainActor
final class BritishSpellingTests: XCTestCase {
    private func british(_ text: String, after prefix: String = "", keeping: [String] = []) -> String {
        BritishSpelling.applied(to: text, after: prefix, keeping: keeping)
    }

    func testAmericanWordsAreRespelled() {
        XCTAssertEqual(british(" the color of the neighborhood center."), " the colour of the neighbourhood centre.")
        XCTAssertEqual(british("Realizing we traveled 5 kilometers"), "Realising we travelled 5 kilometres")
        XCTAssertEqual(british("analyze, apologize, organizations, canceled, gray, cozy, mom's"),
                       "analyse, apologise, organisations, cancelled, grey, cosy, mum's")
    }

    func testOtherWordsStay() {
        for text in ["size, prize, seize, resized, oversized, citizen, horizon, quizzed", "humorous, laborious, honorary, vigorous",
                     "colour, realise, centre", "check the program, the parking meter and the driving license", "Pfizer, Belize",
                     "Lincoln Center, World Health Organization", "COLOR", "traveler's".replacingOccurrences(of: "traveler", with: "traveller"),
                     "background-color, theater.com, color_id, color(red)", "doctor, actor, error, water, over, enter, travels"] {
            XCTAssertEqual(british(text), text)
        }
    }

    func testAStartedWordKeepsWhatIsTyped() {
        XCTAssertEqual(british("or of", after: "the col"), "our of")
        XCTAssertEqual(british("r of", after: "the colo"), "ur of")
        XCTAssertEqual(british("ful", after: "color"), "ful")
        XCTAssertEqual(british("ze it", after: "I reali"), "se it")
        XCTAssertEqual(british("ter", after: "the cen"), "tre")
        XCTAssertEqual(british("er", after: "the cent"), "re")
    }

    func testTheUsersOwnSpellingStays() {
        XCTAssertEqual(british(" color or flavor", after: "Pick a color. Another"), " color or flavour")
        XCTAssertEqual(british(" color", keeping: ["Color"]), " color")
    }

    func testDefaults() {
        for region in ["GB", "IE", "AU", "NZ"] { XCTAssertTrue(BritishSpelling.isDefault(regionCode: region)) }
        for region in ["US", "CA", "CH", nil] { XCTAssertFalse(BritishSpelling.isDefault(regionCode: region)) }
    }

    func testOnlyEnglish() {
        XCTAssertTrue(BritishSpelling.mayBeEnglish(.english, prefix: ""))
        XCTAssertTrue(BritishSpelling.mayBeEnglish(nil, prefix: ""))
        XCTAssertFalse(BritishSpelling.mayBeEnglish(.spanish, prefix: ""))
        XCTAssertFalse(BritishSpelling.mayBeEnglish(nil, prefix: "Hola, buenos días, por"))
    }

    // MARK: In the engine

    private func shown(british: Bool, app: String? = nil, before: String = "I really like the") async -> String? {
        let h = EngineHarness(replies: [[" color", " of it"]])
        h.preferences.britishSpelling = british
        if let app { h.focus.bundleID = app }
        h.focus.before = String(before.dropLast())
        h.type(String(before.suffix(1)))
        await h.waitUntil("the stream finished") { !h.stats.shownWords.isEmpty }
        return h.presenter.events.compactMap { event -> String? in
            switch event {
            case .show(let text), .update(let text): return text
            default: return nil
            }
        }.last
    }

    func testSuggestionsAreRespelledOutsideCodeEditors() async {
        let on = await shown(british: true)
        XCTAssertEqual(on, " colour of it")
        let off = await shown(british: false)
        XCTAssertEqual(off, " color of it")
        let code = await shown(british: true, app: "com.apple.dt.Xcode")
        XCTAssertEqual(code, " color of it")
    }

    /// A word list without a suggestion: no suggestion is active then, so the app has to come from the field.
    func testWordListsWithoutASuggestionAreRespelledOutsideCodeEditors() async {
        for (app, words) in [("com.apple.TextEdit", ["colour", "shape"]), ("com.apple.dt.Xcode", ["color", "shape"])] {
            let h = EngineHarness(replies: [[]])
            h.preferences.showWordChoices = true
            h.preferences.britishSpelling = true
            h.focus.bundleID = app
            h.backend.choices = [" color", " shape"]
            h.focus.before = "I really like th"
            h.type("e")
            await h.waitUntil("the words are listed in \(app)") { h.presenter.choices == words }
        }
    }

    func testTypoFixes() {
        let checker = FakeSpellChecker(known: [], guesses: ["colour": ["color"], "coloor": ["color"]])
        let detector = TypoDetector(spellChecker: checker)
        func fix(_ word: String, british: Bool) -> String? {
            detector.fix(prefix: "the \(word) ", suffix: "", vocabulary: [], declined: [], britishSpelling: british)?.fix.corrected
        }
        XCTAssertNil(fix("colour", british: true))
        XCTAssertEqual(fix("colour", british: false), "color ")
        XCTAssertEqual(fix("coloor", british: true), "colour ")
    }

    func testOnlyTranslationsIntoEnglishAreRespelled() {
        let english = RewriteInstruction(translation: .english, custom: nil)
        XCTAssertEqual(english.respelled("My favorite color", original: "", swiss: true, british: true), "My favourite colour")
        XCTAssertEqual(english.respelled("My favorite color", original: "", swiss: true, british: false), "My favorite color")
        XCTAssertEqual(RewriteInstruction(translation: .german, custom: nil).respelled("Straße, color", original: "", swiss: true, british: true), "Strasse, color")
        XCTAssertEqual(RewriteInstruction(translation: .spanish, custom: nil).respelled("color", original: "", swiss: true, british: true), "color")
    }
}
