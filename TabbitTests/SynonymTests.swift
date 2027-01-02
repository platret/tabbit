import XCTest
@testable import Tabbit

final class SynonymsTests: XCTestCase {
    private func request(_ selection: String, before: String = "It was a ", after: String = " day. Bye.") -> SynonymRequest? {
        Synonyms.request(selection: selection, before: before, after: after)
    }

    private func parse(_ answer: String, for word: String, in sentence: String = "", swissSpelling: Bool = false) -> [String] {
        Synonyms.parse(answer, for: SynonymRequest(word: word, sentence: sentence), swissSpelling: swissSpelling)
    }

    func testAWordComesWithItsSentence() {
        XCTAssertEqual(request("good", before: "Hi Tom. It was a "), SynonymRequest(word: "good", sentence: "It was a good day.", before: "It was a", after: " day."))
        XCTAssertEqual(request("good ", after: "day\nBye"), SynonymRequest(word: "good", sentence: "It was a good day.", before: "It was a", after: " day."))
    }

    func testOnlyWholeWordsAndShortPhrases() {
        XCTAssertNotNil(request("as soon as"))
        XCTAssertNil(request("as soon as possible"))
        XCTAssertNil(request("oo", before: "g", after: "d"))
        XCTAssertNil(request("goo", after: "d day"))
        XCTAssertNil(request("NASA"))
        XCTAssertNil(request("tabbit.app"))
        XCTAssertNil(request("2026"))
        XCTAssertNil(request("one\ntwo"))
    }

    func testTheExamplesAreInTheLanguageOfTheSentence() {
        let german = Synonyms.prompt(SynonymRequest(word: "Aufgabe", sentence: "Ich habe die Aufgabe leider noch nicht verstanden."))
        XCTAssertTrue(german.contains("wichtiger") && !german.contains("quickly"))
        XCTAssertTrue(german.hasSuffix("Word: Aufgabe\nSynonyms that fit the sentence:"))
        XCTAssertTrue(Synonyms.prompt(SynonymRequest(word: "Treffen", sentence: "Das Treffen war lang.")).contains("wichtiger"))
        XCTAssertTrue(Synonyms.prompt(SynonymRequest(word: "big", sentence: "This is a big problem for the team.")).contains("quickly"))
    }

    func testTheAnswerIsCleaned() {
        XCTAssertEqual(parse(" great, Good, nice., great, a much longer phrase here, fine\n\nSentence: x", for: "good", swissSpelling: false),
                       ["great", "nice", "fine"])
        XCTAssertEqual(parse("a, bb, cc, dd, ee, ff, gg", for: "x", swissSpelling: false).count, Synonyms.maxListed)
        XCTAssertEqual(parse("riesig, groß", for: "Mächtig", swissSpelling: true), ["Riesig", "Gross"])
        XCTAssertEqual(parse("me gusta, me encanta, agrada", for: "gusta", in: "Me gusta este libro."), ["agrada"])
        XCTAssertEqual(parse("", for: "good", swissSpelling: false), [])
    }

    func testAGermanAdjectiveGetsTheEndingOfTheSelectedOne() {
        func forms(_ synonym: String, _ word: String, after: String = " Versand.") -> [String] {
            SynonymFit.otherForms(of: synonym, for: SynonymRequest(word: word, sentence: "", after: after))
        }
        XCTAssertEqual(forms("rasche", "schnellen"), ["raschen", "rascheen"])
        XCTAssertEqual(forms("rasch", "schnellen"), ["raschen"])
        XCTAssertEqual(forms("dunkel", "hellen"), ["dunkelen", "dunklen"])
        XCTAssertEqual(forms("raschen", "schnellen"), [])
        XCTAssertEqual(forms("rasch", "schnell"), [])
        XCTAssertEqual(forms("rasch", "schnelle", after: " und gute Antwort."), [])
        XCTAssertEqual(forms("Tour", "Reise"), [])
    }

    func testTheSentenceDecidesWhetherASynonymFits() {
        let own = SynonymFit.Chances(word: -4, after: -6)
        XCTAssertEqual(SynonymFit.score(own, own: own, listed: -1), -1)
        // A rare word is fine when the rest of the sentence still follows; a wrong form is not.
        XCTAssertGreaterThan(SynonymFit.score(.init(word: -12, after: -6.5), own: own, listed: -1), SynonymFit.limit)
        XCTAssertLessThan(SynonymFit.score(.init(word: -10, after: -12), own: own, listed: -1), SynonymFit.limit)
    }
}

@MainActor
private final class FakeSynonymStrip: SynonymPresenting {
    private(set) var words: [String] = []
    var isVisible: Bool { !words.isEmpty }
    func show(_ words: [String], for field: FieldSnapshot) { self.words = words }
    func hide() { words = [] }
}

@MainActor
final class SynonymControllerTests: XCTestCase {
    private let preferences = Preferences(defaults: UserDefaults(suiteName: "Synonyms-\(UUID().uuidString)")!)
    private let focus = FakeFocus()
    private let strip = FakeSynonymStrip()
    private let backend = FakeBackend(replies: [])
    private lazy var inserter = FakeInserter(focus: focus)
    private var numberGrace: TimeInterval = 0
    private lazy var controller: SynonymController = {
        var timing = CompletionEngine.Timing()
        timing.choiceNumberGrace = numberGrace
        return SynonymController(focus: focus, inserter: inserter, presenter: strip, backend: { [backend] in backend },
                                 preferences: preferences, pause: .milliseconds(5), check: .milliseconds(20), timing: timing)
    }()

    private static func plain(_ number: Int, isRepeat: Bool = false) -> KeyStroke {
        KeyStroke(keyCode: KeyClassifier.choiceKeyCodes[number - 1], characters: String(number), modifiers: [], isRepeat: isRepeat)
    }

    private static func control(_ keyCode: UInt16) -> KeyStroke {
        KeyStroke(keyCode: keyCode, characters: nil, modifiers: [.control], isRepeat: false)
    }

    private func select(_ word: String) async {
        focus.before = "It was a "
        focus.selected = word
        focus.after = " day."
        backend.synonyms = " great, nice, fine"
        controller.selectionMayHaveChanged()
        try? await Task.sleep(for: .milliseconds(80))
    }

    func testControlAndANumberSwapsTheWord() async {
        await select("good")
        XCTAssertEqual(strip.words, ["great", "nice", "fine"])
        XCTAssertEqual(controller.handle(Self.control(19)), .swallow)
        XCTAssertFalse(strip.isVisible)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(inserter.replacements, ["nice"])
    }

    func testAPlainNumberSwapsTheWordOnceWhileHeld() async {
        await select("good")
        XCTAssertEqual(controller.handle(Self.plain(2)), .swallow)
        XCTAssertEqual(controller.handle(Self.plain(2, isRepeat: true)), .swallow)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(inserter.replacements, ["nice"])
        XCTAssertEqual(controller.handle(Self.plain(2, isRepeat: true)), .swallow)
        XCTAssertEqual(controller.handle(Self.escape), .swallow, "it can still be taken back")
        XCTAssertEqual(controller.handle(Self.plain(2)), .passThrough, "nothing is listed any more")
    }

    func testAPlainNumberTypesWhenNotListedHeldOrTooSoon() async {
        await select("good")
        XCTAssertEqual(controller.handle(Self.plain(4)), .passThrough)
        XCTAssertFalse(strip.isVisible)
        await select("good")
        XCTAssertEqual(controller.handle(Self.plain(1, isRepeat: true)), .passThrough)
        XCTAssertEqual(inserter.replacements, [])
    }

    func testAPlainNumberRightAfterTheListAppearedTypes() async {
        numberGrace = 60
        await select("good")
        XCTAssertEqual(controller.handle(Self.plain(1)), .passThrough)
        XCTAssertFalse(strip.isVisible)
        await select("good")
        XCTAssertEqual(controller.handle(Self.control(18)), .swallow)
    }

    func testAnyOtherKeyHidesTheListAndStillTypes() async {
        await select("good")
        XCTAssertEqual(controller.handle(KeyStroke(keyCode: 0, characters: "a", modifiers: [], isRepeat: false)), .passThrough)
        XCTAssertFalse(strip.isVisible)
        XCTAssertEqual(controller.handle(Self.control(18)), .passThrough, "nothing is listed any more")
    }

    private static let escape = KeyStroke(keyCode: 53, characters: "\u{1B}", modifiers: [], isRepeat: false)

    private func swap() async {
        await select("good")
        _ = controller.handle(Self.control(18))
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(focus.before, "It was a great")
    }

    func testTheUndoKeyBringsTheWordBackOnce() async {
        await swap()
        XCTAssertEqual(controller.handle(Self.escape), .swallow)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(focus.before, "It was a good")
        XCTAssertEqual(focus.after, " day.")
        XCTAssertEqual(controller.handle(Self.escape), .passThrough)
    }

    func testTypingOrAClickMakesTheSwapFinal() async {
        await swap()
        XCTAssertEqual(controller.handle(KeyStroke(keyCode: 0, characters: "a", modifiers: [], isRepeat: false)), .passThrough)
        XCTAssertEqual(controller.handle(Self.escape), .passThrough)
        await swap()
        controller.hide()
        XCTAssertEqual(controller.handle(Self.escape), .passThrough)
        XCTAssertEqual(inserter.deletedCounts, [])
    }

    func testUndoLeavesTheTextAloneWhenTheCaretIsElsewhere() async {
        await swap()
        focus.before = "It was"
        XCTAssertEqual(controller.handle(Self.escape), .swallow)
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(inserter.deletedCounts, [])
        XCTAssertEqual(focus.before, "It was")
    }

    func testANumberWithoutAWordIsNotTaken() async {
        await select("good")
        XCTAssertEqual(controller.handle(Self.control(23)), .passThrough)
    }

    func testAWordThatIsNoLongerSelectedIsLeftAlone() async {
        await select("good")
        _ = controller.handle(Self.control(18))
        focus.selected = "day"
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(inserter.replacements, [])
    }

    func testTheListGoesWithItsWindow() async {
        await select("good")
        XCTAssertTrue(strip.isVisible, "it stays while the word is selected")
        focus.isFocused = false
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(strip.isVisible)
        XCTAssertEqual(controller.handle(Self.control(18)), .passThrough, "nothing is listed any more")
    }

    func testTheListStaysWhenOneLookFails() async {
        await select("good")
        focus.failNextReads(1)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(strip.isVisible)
    }

    func testTheListStaysDuringAScreenshot() async {
        var isHeld = true
        controller.isHeld = { isHeld }
        await select("good")
        focus.isFocused = false
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(strip.isVisible)
        isHeld = false
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(strip.isVisible)
    }

    func testNothingIsLookedAtOnceTheListIsGone() async {
        await select("good")
        controller.hide()
        let reads = focus.snapshotCount
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(focus.snapshotCount, reads)
    }

    func testNothingIsAskedWhereItMustNotBe() async {
        focus.isSecure = true
        await select("good")
        focus.isSecure = false
        preferences.showSynonyms = false
        await select("good")
        preferences.showSynonyms = true
        preferences.blockedApps = [BlockedApp(bundleID: focus.bundleID, name: focus.appName)]
        await select("good")
        XCTAssertTrue(backend.synonymRequests.isEmpty)
    }
}
