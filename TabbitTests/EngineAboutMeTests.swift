import ApplicationServices
import XCTest
@testable import Tabbit

/// Settings › About me through the whole engine: form fields get the user's own details, free text gets them after
/// a cue or a typed start, and no model is involved. The model is not ready unless a test says so.
@MainActor
final class EngineAboutMeTests: XCTestCase {
    private let email = "alex.muster@example.com"
    private let phone = "+41 79 123 45 67"

    private func makeHarness(ready: Bool = false, replies: [[String]] = [], details: Bool = true,
                             guesses: [String: [String]] = [:], grace: TimeInterval = 0,
                             undoLifetime: TimeInterval = 5) -> EngineHarness {
        let h = EngineHarness(replies: replies, guesses: guesses, undoLifetime: undoLifetime, focusTabGrace: grace)
        h.backend.isReady = ready
        if details {
            h.preferences.userName = "Alex Muster"
            h.preferences.setAboutMe(email, for: .email)
            h.preferences.setAboutMe(phone, for: .phone)
            h.preferences.setAboutMe("alexmuster.ch", for: .website)
            h.preferences.setAboutMe("Bahnhofstrasse 12", for: .street)
            h.preferences.setAboutMe("8001", for: .postalCode)
            h.preferences.setAboutMe("Zürich", for: .city)
            h.preferences.setAboutMe("Muster Design", for: .company)
        }
        return h
    }

    /// Puts the pretend caret into another (empty) field, the way Tab would.
    private func enter(_ h: EngineHarness, _ hints: FieldHints, before: String = "") {
        h.focus.before = before
        h.focus.after = ""
        h.focus.hints = hints
    }

    private func shows(_ h: EngineHarness) -> [String] {
        h.presenter.events.compactMap { if case .show(let text) = $0 { text } else { nil } }
    }

    private func clickIntoTheField(_ h: EngineHarness) {
        h.monitor.onCaretMayHaveMoved?()
        h.monitor.onClick?()
    }

    // MARK: Form fields

    func testTabIntoAnEmptyEmailFieldShowsTheEmailWithNoModel() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Email"))
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "Tab moves on to the field")
        await h.waitUntil("the email shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(email)])
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertEqual(h.stats.shownWords, [1])
    }

    func testShiftTabWorksToo() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Telefonnummer"))
        XCTAssertEqual(h.press(EngineHarness.shiftTab), .passThrough)
        await h.waitUntil("the phone number shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(phone)])
    }

    func testTabTakesOneWordAndBacktickTakesTheRest() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Full name"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("Alex Muster")])

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("one word in") { h.presenter.events.last == .update(" Muster") }
        XCTAssertEqual(h.focus.before, "Alex")
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("all in") { h.focus.before == "Alex Muster" }
        XCTAssertEqual(h.inserter.inserted, ["Alex", " Muster"])
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 3), .init(words: 1, keystrokesSaved: 6)])
        XCTAssertEqual(h.stats.shownWords, [2], "shown once")

        await h.settle()
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "nothing left: Tab moves on")
        await h.settle()
        XCTAssertEqual(shows(h), ["Alex Muster"], "a complete field gets nothing")
    }

    func testArrowsTakeTheDetailLikeTabAndBacktick() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Full name"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the name shows") { h.presenter.isVisible }

        XCTAssertEqual(h.press(EngineHarness.optionRightArrow), .swallow)
        await h.waitUntil("one word in") { h.presenter.events.last == .update(" Muster") }
        XCTAssertEqual(h.focus.before, "Alex")
        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("all in") { h.focus.before == "Alex Muster" }
        XCTAssertEqual(h.inserter.inserted, ["Alex", " Muster"])
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 3), .init(words: 1, keystrokesSaved: 6)])
    }

    func testRightArrowNeverCutsADetailAtAFullStop() async {
        let h = makeHarness()
        h.preferences.setAboutMe("Bahnhofstr. 12", for: .street)
        enter(h, FieldHints(placeholder: "Street"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the street shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("Bahnhofstr. 12")])

        XCTAssertEqual(h.press(EngineHarness.rightArrow), .swallow)
        await h.waitUntil("all in") { h.focus.before == "Bahnhofstr. 12" }
        XCTAssertEqual(h.inserter.inserted, ["Bahnhofstr. 12"], "one fact, in one piece")
    }

    func testTypingTheStartShowsTheRest() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "E-Mail"))
        h.type("AL")
        await h.waitUntil("the rest shows") { h.presenter.events.last == .show("ex.muster@example.com") }
        h.type("e")
        await h.waitUntil("typing along shortens it") { h.presenter.events.last == .update("x.muster@example.com") }
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testSomethingElseInTheFieldShowsNothingAndNeverAsksTheModel() async {
        let h = makeHarness(ready: true, replies: [["@example.com"]])
        enter(h, FieldHints(placeholder: "Email"))
        h.type("bob")
        await h.settle()
        XCTAssertFalse(h.presenter.isVisible)
        XCTAssertTrue(shows(h).isEmpty)
        XCTAssertTrue(h.backend.requests.isEmpty, "the model's guesses in a form field are junk")
    }

    func testIdentifiedFieldsNeverAskTheModelEvenWithoutThatValue() async {
        let h = makeHarness(ready: true, replies: [["rich"]])
        h.preferences.setAboutMe("", for: .city)
        enter(h, FieldHints(placeholder: "City"))
        h.type("Zu")
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertFalse(h.presenter.isVisible)

        // The same field with no hints is ordinary text: the model is asked as before.
        enter(h, FieldHints())
        h.type("My na")
        await h.waitUntil("the model is asked") { h.backend.requests.count == 1 }
    }

    func testTypoFixesAndPhrasesStayOutOfIdentifiedFields() async {
        let h = makeHarness(guesses: ["teh": ["the"], "adn": ["and"]])
        h.preferences.learnedPhrases = ["Thanks for the quick reply."]
        enter(h, FieldHints(placeholder: "Company"))
        h.type("Muster adn ")
        await h.settle()
        enter(h, FieldHints(placeholder: "Job title"))
        h.type("Thanks for")
        await h.settle()
        XCTAssertEqual(h.stats.typosOffered, 0)
        XCTAssertTrue(h.presenter.events.isEmpty, "\(h.presenter.events)")

        // The same text in an ordinary field gets both, as before.
        enter(h, FieldHints())
        h.type("Thanks for")
        await h.waitUntil("the phrase shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show(" the quick reply."))
        enter(h, FieldHints())
        h.type("I saw teh ")
        await h.waitUntil("the typo fix shows") { h.stats.typosOffered == 1 }
    }

    func testTextShortcutsStillExpandInIdentifiedFields() async {
        let h = makeHarness()
        h.preferences.textShortcuts = [TextShortcut(trigger: ";addr", expansion: "12 Elm Street")]
        enter(h, FieldHints(placeholder: "Street"))
        h.type(";addr")
        await h.waitUntil("the shortcut shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .shortcut(ShortcutExpansion(trigger: ";addr", text: "12 Elm Street")))
        h.press(EngineHarness.tab)
        await h.waitUntil("expanded") { h.focus.before == "12 Elm Street" }
    }

    func testSwitchedOffEverythingIsAsBefore() async {
        let h = makeHarness(ready: true, replies: [[]])
        h.preferences.aboutMeEnabled = false
        enter(h, FieldHints(placeholder: "Email"))
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
        XCTAssertEqual(h.focus.labelReads, 0)

        h.type("al")
        await h.waitUntil("the model is asked as before") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].ownFacts, [])
        XCTAssertEqual(h.backend.requests[0].writerName, "Alex Muster", "the name still reaches the prompt")
        await h.settle()

        enter(h, FieldHints(placeholder: "Email"))
        let reads = h.focus.snapshotCount
        clickIntoTheField(h)
        await h.settle()
        XCTAssertEqual(h.focus.snapshotCount, reads, "a click reads nothing")
        XCTAssertEqual(h.focus.glanceCount, 0, "not even a glance")
        XCTAssertFalse(h.presenter.isVisible)
        XCTAssertEqual(h.focus.labelReads, 0)
    }

    func testAnEmptyValueShowsNothing() async {
        let h = makeHarness()
        h.preferences.setAboutMe("", for: .email)
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
    }

    func testNeverInSecureFields() async {
        let h = makeHarness()
        h.focus.isSecure = true
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
        h.type("alex.m")
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
    }

    func testNeverInBlockedApps() async {
        let h = makeHarness()
        h.preferences.blockedApps.append(BlockedApp(bundleID: h.focus.bundleID, name: h.focus.appName))
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.settle()
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
    }

    func testNeverOnBlockedSites() async {
        let h = makeHarness()
        h.focus.browserHost = "mail.example.com"
        h.preferences.blockedSites = ["example.com"]
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.settle()
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)

        h.focus.browserHost = "shop.example.org"
        h.press(EngineHarness.tab)
        await h.waitUntil("shows on other sites") { h.presenter.isVisible }
    }

    func testNotWhileSuggestionsAreOff() async {
        let h = makeHarness()
        h.preferences.suggestionsEnabled = false
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.settle()
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
    }

    func testNeverInSearchFields() async {
        let h = makeHarness()
        enter(h, FieldHints(subrole: kAXSearchFieldSubrole, placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.settle()
        h.type("alex.m")
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
        enter(h, FieldHints(placeholder: "Search mail"))
        h.type("alex.m")
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
    }

    func testAFieldWhoseTextCannotBeReadGetsNothing() async {
        let h = makeHarness()
        h.focus.isTextReadable = false
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.settle()
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty, "it may hold text the app does not give")
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testSomeoneElsesFieldGetsNothing() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Recipient email"))
        h.press(EngineHarness.tab)
        await h.settle()
        h.type("alex.m")
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
    }

    // MARK: Clicks

    func testAClickIntoAnEmptyFieldShowsTheDetail() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Email"))
        clickIntoTheField(h)
        await h.waitUntil("the email shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show(email)])
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertEqual(h.stats.shownWords, [1])
    }

    func testAClickIntoTextShowsNothing() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Email"), before: "al")
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty, "a click into text is for editing it")

        enter(h, FieldHints(placeholder: "Message"))
        clickIntoTheField(h)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty, "an ordinary field gets nothing on a click")
    }

    func testAClickReadsNothingWithoutDetails() async {
        let h = makeHarness(details: false)
        enter(h, FieldHints(placeholder: "Email"))
        let reads = h.focus.snapshotCount
        clickIntoTheField(h)
        await h.settle()
        XCTAssertEqual(h.focus.snapshotCount, reads)
        XCTAssertEqual(h.focus.glanceCount, 0)
        XCTAssertTrue(h.presenter.events.isEmpty)
    }

    func testAClickIntoTextCostsOneGlanceAndNoFullRead() async {
        let h = makeHarness()
        enter(h, FieldHints(), before: "A long letter that is being edited")
        let reads = h.focus.snapshotCount
        for _ in 0..<5 {
            clickIntoTheField(h)
            await h.settle()
        }
        XCTAssertEqual(h.focus.snapshotCount, reads, "no text, caret or font read for a click into text")
        XCTAssertEqual(h.focus.glanceCount, 5)
        XCTAssertEqual(h.focus.labelReads, 0, "a field with text is not even classified")

        enter(h, FieldHints(placeholder: "Message"))
        clickIntoTheField(h)
        await h.settle()
        XCTAssertEqual(h.focus.snapshotCount, reads, "an empty field that asks for nothing: no full read either")
        XCTAssertTrue(h.presenter.events.isEmpty)

        enter(h, FieldHints(placeholder: "Email"))
        clickIntoTheField(h)
        await h.waitUntil("an empty email field still gets the email") { h.presenter.isVisible }
        XCTAssertGreaterThan(h.focus.snapshotCount, reads, "read in full only now")
        XCTAssertEqual(shows(h), [email])
    }

    // MARK: Labels

    func testTheLabelIsReadWheneverThereIsSomethingToOffer() async {
        let unlabelled = makeHarness()
        unlabelled.focus.label = "Email"
        enter(unlabelled, FieldHints())
        unlabelled.press(EngineHarness.tab)
        await unlabelled.waitUntil("the email shows") { unlabelled.presenter.isVisible }
        XCTAssertEqual(unlabelled.presenter.events, [.show(email)])
        XCTAssertGreaterThan(unlabelled.focus.labelReads, 0)

        let agreeing = makeHarness()
        agreeing.focus.label = "E-Mail"
        enter(agreeing, FieldHints(placeholder: "Email"))
        agreeing.press(EngineHarness.tab)
        await agreeing.waitUntil("the email shows") { agreeing.presenter.isVisible }
        XCTAssertEqual(agreeing.presenter.events, [.show(email)])
        XCTAssertGreaterThan(agreeing.focus.labelReads, 0, "the label may say whose email it is")

        let disagreeing = makeHarness()
        disagreeing.focus.label = "Phone"
        enter(disagreeing, FieldHints(placeholder: "Email"))
        disagreeing.press(EngineHarness.tab)
        await disagreeing.settle()
        XCTAssertTrue(disagreeing.presenter.events.isEmpty, "label and placeholder disagree: nothing")

        let nothingStored = makeHarness()
        nothingStored.preferences.setAboutMe("", for: .city)
        nothingStored.focus.label = "City"
        enter(nothingStored, FieldHints(placeholder: "City"))
        nothingStored.press(EngineHarness.tab)
        await nothingStored.settle()
        XCTAssertEqual(nothingStored.focus.labelReads, 0, "no city stored: nothing the label could change")

        let search = makeHarness()
        search.focus.label = "Email"
        enter(search, FieldHints(placeholder: "Search"))
        search.press(EngineHarness.tab)
        await search.settle()
        XCTAssertEqual(search.focus.labelReads, 0, "a search field is ruled out by its hints")

        let off = makeHarness()
        off.preferences.aboutMeEnabled = false
        off.focus.label = "Email"
        enter(off, FieldHints())
        off.press(EngineHarness.tab)
        off.type("x")
        await off.settle()
        XCTAssertEqual(off.focus.labelReads, 0, "switched off, the label is never read")

        let empty = makeHarness(details: false)
        empty.focus.label = "Email"
        enter(empty, FieldHints())
        empty.press(EngineHarness.tab)
        empty.type("x")
        await empty.settle()
        XCTAssertEqual(empty.focus.labelReads, 0, "nothing to offer, nothing read")
    }

    func testALabelAboutSomeoneElseWinsOverAGenericPlaceholderOrId() async {
        let name = makeHarness()
        name.focus.browserHost = "shop.example.com"
        name.focus.label = "Recipient's name"
        enter(name, FieldHints(placeholder: "Name"))
        name.press(EngineHarness.tab)
        await name.settle()
        name.type("Al")
        await name.settle()
        XCTAssertTrue(shows(name).isEmpty, "\(name.presenter.events)")
        XCTAssertGreaterThan(name.focus.labelReads, 0)

        let mail = makeHarness()
        mail.focus.label = "Recipient email"
        enter(mail, FieldHints(domIdentifier: "email"))
        mail.press(EngineHarness.tab)
        await mail.settle()
        mail.type("alex.m")
        await mail.settle()
        XCTAssertTrue(shows(mail).isEmpty, "\(mail.presenter.events)")

        // The same fields with the user's own label still get their details.
        let own = makeHarness()
        own.focus.label = "Your email"
        enter(own, FieldHints(domIdentifier: "email"))
        own.press(EngineHarness.tab)
        await own.waitUntil("the email shows") { own.presenter.isVisible }
        XCTAssertEqual(shows(own), [email])
    }

    func testALoneNameIsOfferedOnlyInWebFormsOutsideGermanSites() async {
        let app = makeHarness()
        enter(app, FieldHints(placeholder: "Name"))
        app.press(EngineHarness.tab)
        await app.settle()
        clickIntoTheField(app)
        await app.settle()
        XCTAssertTrue(app.presenter.events.isEmpty, "an app's Name field names a list, a tag or a playlist")

        let web = makeHarness()
        web.focus.browserHost = "shop.example.com"
        enter(web, FieldHints(placeholder: "Name"))
        web.press(EngineHarness.tab)
        await web.waitUntil("the name shows") { web.presenter.isVisible }
        XCTAssertEqual(shows(web), ["Alex Muster"])

        let german = makeHarness()
        german.focus.browserHost = "shop.example.de"
        enter(german, FieldHints(placeholder: "Name"))
        german.press(EngineHarness.tab)
        await german.settle()
        XCTAssertTrue(german.presenter.events.isEmpty, "next to Vorname, Name is the surname")
        enter(german, FieldHints(placeholder: "Ihr Name"))
        german.press(EngineHarness.tab)
        await german.waitUntil("\"your name\" is the user's") { german.presenter.isVisible }
        XCTAssertEqual(shows(german), ["Alex Muster"])
    }

    func testWritingPromptsAndTextAreasStillGetTheModel() async {
        let fresh = makeHarness(ready: true, replies: [["me"]], details: false)
        enter(fresh, FieldHints(placeholder: "Why do you want this job?"))
        fresh.type("My na")
        await fresh.waitUntil("the model is asked, About me or not") { fresh.backend.requests.count == 1 }

        let prompt = makeHarness(ready: true, replies: [["me"]])
        enter(prompt, FieldHints(placeholder: "Describe what your company does"))
        prompt.type("My na")
        await prompt.waitUntil("the model is asked") { prompt.backend.requests.count == 1 }

        let area = makeHarness(ready: true, replies: [["me"]])
        enter(area, FieldHints(placeholder: "Company", isTextArea: true))
        area.press(EngineHarness.tab)
        await area.settle()
        XCTAssertTrue(area.presenter.events.isEmpty, "a text area is no form field")
        area.type("My na")
        await area.waitUntil("the model is asked") { area.backend.requests.count == 1 }
    }

    // MARK: Tab, Esc and undo

    func testATabRightAfterTheOfferStillMovesOn() async {
        let h = makeHarness(grace: 10)
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the email shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.tab), .passThrough, "tabbing through the form still works")
        await h.settle()
        XCTAssertTrue(h.inserter.inserted.isEmpty)

        // Backtick is no focus key: it still takes the offer at once.
        await h.waitUntil("offered again in the field it landed in") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("all in") { h.focus.before == self.email }
    }

    func testATabAfterTheGraceAcceptsAWord() async {
        let h = makeHarness(grace: 0.05)
        enter(h, FieldHints(placeholder: "Full name"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(h.press(EngineHarness.tab), .swallow)
        await h.waitUntil("one word in") { h.focus.before == "Alex" }
    }

    func testEscapeLeavesTheFieldAloneForTheSession() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the email shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)

        h.press(EngineHarness.tab)
        await h.settle()
        h.type("al")
        await h.settle()
        XCTAssertEqual(shows(h), [email], "the same field is left alone")

        enter(h, FieldHints(placeholder: "Phone"))
        h.press(EngineHarness.tab)
        await h.waitUntil("another kind still shows") { h.presenter.isVisible }
        XCTAssertEqual(shows(h), [email, phone])
    }

    func testUndoTakesTheDetailBackWithoutShowingItAgain() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the email shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("accepted") { h.focus.before == self.email }
        await h.settle()

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow, "Esc right after an accept undoes it")
        await h.waitUntil("the field is empty again") { h.focus.before.isEmpty }
        await h.settle()
        XCTAssertFalse(h.presenter.isVisible)
        XCTAssertEqual(shows(h), [email], "not offered again")
        XCTAssertEqual(h.stats.undone.count, 1)

        h.press(EngineHarness.tab)
        await h.settle()
        XCTAssertEqual(shows(h), [email], "and left alone for the session")
    }

    // MARK: Free text

    func testFreeTextCueShowsTheEmailWithNoModel() async {
        let h = makeHarness()
        h.type("Reach me at ")
        await h.waitUntil("the email shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show(email))
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("all in") { h.focus.before == "Reach me at " + self.email }
    }

    func testACueWithoutASpaceGetsOne() async {
        let h = makeHarness()
        h.type("Tel.:")
        await h.waitUntil("the phone number shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show(" " + phone))
    }

    func testAHalfTypedEmailIsFinishedDespiteTheAddressRule() async {
        let h = makeHarness(ready: true, replies: [["ample.org"]])
        h.type("write to alex.muster@ex")
        await h.waitUntil("the rest shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show("ample.com"))
        XCTAssertTrue(h.backend.requests.isEmpty)
    }

    func testFreeTextOffersStayOutOfSomeoneElsesField() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "To"))
        h.type("alex.m")
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
        h.type(" my email is ")
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty)
    }

    func testANameEndingASentenceDoesNotPullUpTheEmail() async {
        let h = makeHarness()
        h.type("See you soon, Alex.")
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty, "\(h.presenter.events)")

        let named = makeHarness()
        named.type("My name is ")
        await named.waitUntil("the name shows after the cue") { named.presenter.isVisible }
        named.type("Alex.")
        await named.settle()
        XCTAssertFalse(named.presenter.events.contains { event in
            switch event {
            case .show(let text), .update(let text): text.contains("@")
            default: false
            }
        }, "\(named.presenter.events)")
        XCTAssertFalse(named.presenter.isVisible)
    }

    func testTheCountryAndAreaCodeDoNotPullUpThePhoneNumber() async {
        let h = makeHarness()
        h.type("Call Sam on +41 79")
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty, "every Swiss mobile number starts so")
        h.type(" 12")
        await h.waitUntil("the rest of the user's own number shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show("3 45 67"))
    }

    func testABareLinkStartDoesNotPullUpTheWebsite() async {
        let h = makeHarness()
        h.preferences.setAboutMe("https://alexmuster.ch", for: .website)
        h.type("Look at https://")
        await h.settle()
        XCTAssertTrue(shows(h).isEmpty, "\(h.presenter.events)")
    }

    func testAnAcceptedDetailIsNeverLearnedAsPartOfAPhrase() async {
        let h = makeHarness(undoLifetime: 0)
        h.preferences.learnPhrases = true
        for round in 1...3 {
            let shown = shows(h).count
            h.type(round == 1 ? "Company:" : " Company:")
            await h.waitUntil("offered \(round)") { self.shows(h).count == shown + 1 }
            XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
            await h.waitUntil("accepted \(round)") { h.focus.before.hasSuffix("Company: Muster Design") }
            h.type(".")
        }
        h.type(" Ok. ")
        await h.settle()
        XCTAssertEqual(h.preferences.learnedPhrases, [])
        XCTAssertEqual(h.phrases.phrases, [])

        h.preferences.aboutMeEnabled = false
        let shownBefore = shows(h).count
        h.type(" Company: Mus")
        await h.settle()
        XCTAssertEqual(shows(h).count, shownBefore, "switched off, nothing learned brings the detail back")
        XCTAssertFalse(h.presenter.isVisible)
    }

    func testTheNameIsOnlyOfferedAfterACue() async {
        let h = makeHarness()
        h.type("Best, Alex M")
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
        h.focus.before = ""
        h.type("Hi, my name is ")
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show("Alex Muster"))
    }

    func testDetailsAreShownAsStoredWithSwissSpelling() async {
        let h = makeHarness()
        h.preferences.swissSpelling = true
        h.preferences.setAboutMe("Hauptstraße 5", for: .street)
        enter(h, FieldHints(placeholder: "Street"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the street shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("Hauptstraße 5")])
    }

    // MARK: Sign-off

    private let letter = "Thanks for the quick reply. I'll send the slides tomorrow.\n\nBest regards,"

    private func mailHarness(ready: Bool = false, replies: [[String]] = []) -> EngineHarness {
        let h = makeHarness(ready: ready, replies: replies)
        h.focus.bundleID = "com.apple.mail"
        h.focus.appName = "Mail"
        return h
    }

    /// The text so far, then Return: the caret at the start of the next line.
    private func startLine(_ h: EngineHarness, after text: String? = nil) {
        h.focus.before = text ?? letter
        h.press(EngineHarness.returnKey)
        h.focus.before += "\n"
    }

    func testTheLineAfterASignOffInMailGetsTheNameWithNoModel() async {
        let h = mailHarness(ready: true, replies: [["Thanks again"]])
        startLine(h)
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("Alex Muster")])
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertEqual(h.stats.shownWords, [2])

        XCTAssertEqual(h.press(EngineHarness.tab), .swallow, "Tab takes the first name")
        await h.waitUntil("one word in") { h.presenter.events.last == .update(" Muster") }
        XCTAssertEqual(h.focus.before, letter + "\nAlex")
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("all in") { h.focus.before == self.letter + "\nAlex Muster" }
        XCTAssertEqual(h.inserter.inserted, ["Alex", " Muster"])
        XCTAssertEqual(h.stats.accepted, [.init(words: 1, keystrokesSaved: 3), .init(words: 1, keystrokesSaved: 6)])

        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty, "what follows the name (a title, a phone number) would be a guess")
        XCTAssertEqual(h.presenter.events.last, .hide)
    }

    func testTypingThroughTheNameAsksNothingAfterIt() async {
        let h = mailHarness(ready: true, replies: [[" | Product Manager"]])
        h.focus.before = letter + "\n"
        h.type("A")
        await h.waitUntil("the rest shows") { h.presenter.events.last == .show("lex Muster") }
        h.type("lex Muster")
        await h.waitUntil("used up") { h.presenter.events.last == .hide }
        await h.settle()
        XCTAssertTrue(h.backend.requests.isEmpty)
        XCTAssertEqual(shows(h), ["lex Muster"])
    }

    /// With the engine's real timing: an app (Chromium web mail) that shows the line break of Return only on its
    /// third read still gets the name on the new line.
    func testAReturnTheAppAppliesLateIsWaitedForAfterASignOff() async {
        let h = EngineHarness(replies: [], timing: CompletionEngine.Timing())
        h.preferences.userName = "Alex Muster"
        h.backend.isReady = false
        h.focus.bundleID = "com.google.Chrome"
        h.focus.appName = "Google Chrome"
        h.focus.browserHost = "mail.google.com"
        h.focus.before = letter
        h.press(EngineHarness.returnKey)
        h.focus.applyLate("\n", afterReads: 2)
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("Alex Muster")])
        XCTAssertEqual(h.focus.before, letter + "\n")
    }

    func testOtherReturnsAreNotWaitedFor() async {
        let text = makeHarness()
        text.focus.before = letter
        text.press(EngineHarness.returnKey)
        text.focus.applyLate("\n", afterReads: 99)
        await text.settle()
        XCTAssertEqual(text.focus.snapshotCount, 1, "TextEdit is no mail app")

        let greeting = mailHarness()
        greeting.focus.before = "Hi Anna,"
        greeting.press(EngineHarness.returnKey)
        greeting.focus.applyLate("\n", afterReads: 99)
        await greeting.settle()
        XCTAssertEqual(greeting.focus.snapshotCount, 1, "no sign-off above")

        let nameless = mailHarness()
        nameless.preferences.userName = ""
        nameless.focus.before = letter
        nameless.press(EngineHarness.returnKey)
        nameless.focus.applyLate("\n", afterReads: 99)
        await nameless.settle()
        XCTAssertEqual(nameless.focus.snapshotCount, 1, "no name to offer")
    }

    func testAReturnAfterASignOffThatNeverLandsShowsNothing() async {
        let h = mailHarness(ready: true, replies: [[" Alex"]])
        h.focus.before = letter
        h.press(EngineHarness.returnKey)
        h.focus.applyLate("\n", afterReads: 99)
        await h.settle()
        XCTAssertTrue(h.presenter.events.isEmpty)
        XCTAssertTrue(h.backend.requests.isEmpty, "the stale read is not sent to the model")
    }

    func testATypedStartOfTheNameGetsTheRest() async {
        let h = mailHarness()
        h.focus.before = letter + "\n"
        h.type("Al")
        await h.waitUntil("the rest shows") { h.presenter.events.last == .show("ex Muster") }
        h.type("e")
        await h.waitUntil("typing along shortens it") { h.presenter.events.last == .update("x Muster") }

        let other = mailHarness()
        other.focus.before = letter + "\n"
        other.type("Sa")
        await other.settle()
        XCTAssertTrue(shows(other).isEmpty, "someone else signs")
    }

    func testWebMailToo() async {
        let h = makeHarness()
        h.focus.bundleID = "com.google.Chrome"
        h.focus.appName = "Google Chrome"
        h.focus.browserHost = "mail.google.com"
        startLine(h, after: "Merci pour ton message.\n\nBonne journée,")
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events, [.show("Alex Muster")])
    }

    func testOnlyInMailAndOnlyAfterASignOff() async {
        let text = makeHarness(ready: true, replies: [["Alex"]])
        startLine(text)
        await text.settle()
        XCTAssertTrue(text.presenter.events.isEmpty, "TextEdit is no mail app")
        XCTAssertTrue(text.backend.requests.isEmpty, "a line start is still not asked")

        let page = makeHarness()
        page.focus.bundleID = "com.google.Chrome"
        page.focus.browserHost = "docs.google.com"
        startLine(page)
        await page.settle()
        XCTAssertTrue(page.presenter.events.isEmpty)

        let greeting = mailHarness(ready: true, replies: [["I hope"]])
        startLine(greeting, after: "Hi Anna,")
        await greeting.settle()
        XCTAssertTrue(greeting.presenter.events.isEmpty)
        XCTAssertTrue(greeting.backend.requests.isEmpty, "other line starts stay as they were")
    }

    func testTheSignOffNeedsANameAndAboutMe() async {
        let off = mailHarness()
        off.preferences.aboutMeEnabled = false
        startLine(off)
        await off.settle()
        XCTAssertTrue(off.presenter.events.isEmpty, "switched off")

        let nameless = mailHarness()
        nameless.preferences.userName = ""
        startLine(nameless)
        await nameless.settle()
        XCTAssertTrue(nameless.presenter.events.isEmpty, "no name set")
    }

    func testTheSignOffNameNeverInSecureFieldsOrBlockedAppsAndSites() async {
        let secure = mailHarness()
        secure.focus.isSecure = true
        startLine(secure)
        await secure.settle()
        XCTAssertTrue(secure.presenter.events.isEmpty)

        let app = mailHarness()
        app.preferences.blockedApps.append(BlockedApp(bundleID: "com.apple.mail", name: "Mail"))
        startLine(app)
        await app.settle()
        XCTAssertTrue(app.presenter.events.isEmpty)

        let site = makeHarness()
        site.focus.bundleID = "com.google.Chrome"
        site.focus.browserHost = "mail.google.com"
        site.preferences.blockedSites = ["google.com"]
        startLine(site)
        await site.settle()
        XCTAssertTrue(site.presenter.events.isEmpty)
    }

    func testEscapeLeavesTheSignOffNameOutOfThatFieldForTheSession() async {
        let h = mailHarness()
        startLine(h)
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)
        XCTAssertFalse(h.presenter.isVisible)

        h.type("A")
        await h.settle()
        startLine(h, after: "One more thing.\n\nCheers,")
        await h.settle()
        XCTAssertEqual(shows(h), ["Alex Muster"], "not offered again in that field")
    }

    func testDecliningTheNameInOneMailLeavesOtherMailsAlone() async {
        let h = mailHarness()
        startLine(h)
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)

        h.focus.elementID = 4343
        startLine(h, after: "Another mail.\n\nCheers,")
        await h.waitUntil("the name shows in the other mail") { self.shows(h).count == 2 }

        h.monitor.onCaretMayHaveMoved?()
        h.focus.elementID = 4242
        startLine(h, after: "Back to the first.\n\nBest,")
        await h.settle()
        XCTAssertEqual(shows(h), ["Alex Muster", "Alex Muster"], "still not in the first")
    }

    func testUndoTakesTheSignOffNameBackWithoutShowingItAgain() async {
        let h = mailHarness()
        startLine(h)
        await h.waitUntil("the name shows") { h.presenter.isVisible }
        XCTAssertEqual(h.press(EngineHarness.grave), .swallow)
        await h.waitUntil("accepted") { h.focus.before == self.letter + "\nAlex Muster" }
        await h.settle()

        XCTAssertEqual(h.press(EngineHarness.escape), .swallow, "Esc right after an accept undoes it")
        await h.waitUntil("the line is empty again") { h.focus.before == self.letter + "\n" }
        await h.settle()
        XCTAssertFalse(h.presenter.isVisible)
        XCTAssertEqual(shows(h), ["Alex Muster"], "not offered again")
        XCTAssertEqual(h.stats.undone.count, 1)

        h.type("A")
        await h.settle()
        XCTAssertEqual(shows(h), ["Alex Muster"], "and left alone for the session")
    }

    // MARK: The model

    func testModelRequestsCarryTheDetailsButNeverTheName() async {
        let h = makeHarness(ready: true, replies: [["me"]])
        h.type("My na")
        await h.waitUntil("the model is asked") { h.backend.requests.count == 1 }
        let request = h.backend.requests[0]
        XCTAssertEqual(request.ownFacts, [email, phone, "alexmuster.ch", "Bahnhofstrasse 12", "8001", "Zürich",
                                          "Muster Design"])
        XCTAssertFalse(request.ownFacts.contains { $0.contains("Alex Muster") })
        XCTAssertEqual(request.writerName, "Alex Muster", "the name reaches the prompt exactly as before")
    }

    func testAModelWordThatIsTheUsersOwnStreetCountsAsAWord() async {
        let h = makeHarness(ready: true, replies: [["asse 12"]])
        h.type("I live on Bahnhofstr")
        await h.waitUntil("the model is asked") { h.backend.requests.count == 1 }
        await h.waitUntil("the rest of the street shows") { h.presenter.isVisible }
        XCTAssertEqual(h.presenter.events.last, .show("asse 12"))
    }
}

extension EngineAboutMeTests {
    /// The overlay hid itself (the caret's place was lost) while the offer stays active: Esc then is not a "no" to it.
    func testEscapeWhileTheOfferIsHiddenDoesNotDeclineIt() async {
        let h = makeHarness()
        enter(h, FieldHints(placeholder: "Email"))
        h.press(EngineHarness.tab)
        await h.waitUntil("the email shows") { h.presenter.isVisible }
        h.presenter.hide()
        XCTAssertEqual(h.press(EngineHarness.escape), .passThrough)

        h.press(EngineHarness.tab)
        await h.settle()
        XCTAssertEqual(shows(h), [email, email], "never seen, so never turned down")
    }
}
