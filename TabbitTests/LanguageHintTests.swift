import ApplicationServices
import XCTest
@testable import Tabbit

/// Contexts as `ContextAssembler` builds them, with a conversation on screen in one language.
private enum HintContexts {
    static func on(_ app: String, _ lines: [String]) -> String {
        ContextAssembler.assemble(appName: app, windowTitle: nil, pageHost: nil, visibleText: VisibleText(above: lines))!
    }

    static let german = on("Messages", [LanguageSamples.german])
    static let french = on("Messages", [LanguageSamples.french])
    static let italian = on("Messages", [LanguageSamples.italian])
}

final class LanguageHintSourceTests: XCTestCase {
    func testOnlyLanguageNeedsExactlyOneOfTabbitsLanguages() {
        XCTAssertEqual(LanguageDetection.onlyLanguage(of: ["de_CH"]), .german)
        XCTAssertEqual(LanguageDetection.onlyLanguage(of: ["de", "de_CH"]), .german, "two spellings of one language")
        XCTAssertEqual(LanguageDetection.onlyLanguage(of: ["fr"]), .french)
        XCTAssertEqual(LanguageDetection.onlyLanguage(of: ["en_GB"]), .english)
        XCTAssertNil(LanguageDetection.onlyLanguage(of: ["en", "de"]), "two languages: no telling which")
        XCTAssertNil(LanguageDetection.onlyLanguage(of: ["pt_BR"]), "a language Tabbit does not know")
        XCTAssertNil(LanguageDetection.onlyLanguage(of: []))
    }

    func testWrittenTextLeavesOutTheLabelsAndNames() {
        let context = ContextAssembler.assemble(
            appName: "Safari", windowTitle: "Termin morgen - Safari", pageHost: "mail.example.com",
            visibleText: VisibleText(above: ["Hallo Alex,", "hast du morgen Zeit?"], below: ["Gesendet von meinem iPhone"])
        )!
        XCTAssertEqual(ContextAssembler.writtenText(of: context), """
            Termin morgen
            Hallo Alex,
            hast du morgen Zeit?
            Gesendet von meinem iPhone
            """)
        let titleOnly = ContextAssembler.assemble(appName: "Mail", windowTitle: "Re: Offerte", pageHost: nil, visibleText: nil)!
        XCTAssertEqual(ContextAssembler.writtenText(of: titleOnly), "Re: Offerte")
        // A visible line that looks like a label is still text.
        let lookalike = ContextAssembler.assemble(appName: "Notes", windowTitle: nil, pageHost: nil,
                                                  visibleText: VisibleText(above: ["Window: the one in the kitchen"]))!
        XCTAssertEqual(ContextAssembler.writtenText(of: lookalike), "Window: the one in the kitchen")
    }
}

@MainActor
final class LanguageHintTests: XCTestCase {
    private func field(_ before: String, app: String = "com.apple.MobileSMS", host: String? = nil, pid: pid_t = 4242,
                       element: AXUIElement? = nil) -> FieldSnapshot {
        FieldSnapshot(appBundleID: app, appName: "Messages", pid: pid, element: element ?? AXUIElementCreateApplication(pid),
                      textBeforeCaret: before, textAfterCaret: "", selectedText: "", caretRect: nil,
                      fieldFrame: nil, fontSize: nil, isSecure: false, browserHost: host, windowTitle: nil)
    }

    private func hint(_ detector: LanguageDetector, _ field: FieldSnapshot, context: String? = nil,
                      spelling: [String] = ["en", "de"]) -> WritingLanguage? {
        detector.hint(for: field, context: context, spellingLanguages: { spelling })
    }

    /// The text before the caret after each key of `message`.
    private func keyByKey(_ message: String) -> [String] {
        (1...message.count).map { String(message.prefix($0)) }
    }

    /// Asks the detector for each text, the language first and then, while there is none, the hint, and returns the
    /// language the prompt header gets each time.
    private func headerLanguages(_ texts: [String], detector: LanguageDetector? = nil, context: String?,
                                 spelling: [String] = ["en", "de"]) -> [WritingLanguage?] {
        let detector = detector ?? LanguageDetector()
        return texts.map { text in
            let language = detector.language(for: field(text))
            return language ?? hint(detector, field(text), context: context, spelling: spelling)
        }
    }

    func testNothingToGoOnGivesNoHint() {
        let detector = LanguageDetector()
        XCTAssertNil(hint(detector, field("Ha")))
        XCTAssertNil(hint(detector, field("Ha"), spelling: []))
    }

    func testTheAppsLastLanguageComesFirst() {
        let detector = LanguageDetector()
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .german)
        // Another field of the same app, with French on screen and French as the only spelling language.
        XCTAssertEqual(hint(detector, field("Ha", element: AXUIElementCreateSystemWide()), context: HintContexts.french,
                            spelling: ["fr"]), .german)
        XCTAssertNil(hint(detector, field("Ha", app: "com.tinyspeck.slackmacgap", pid: 777)), "another app")
    }

    func testTheNewestLanguageOfTheAppCounts() {
        let detector = LanguageDetector()
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .german)
        XCTAssertEqual(detector.language(for: field(LanguageSamples.french, pid: 777)), .french)
        XCTAssertEqual(hint(detector, field("Je", pid: 888)), .french)

        // English counts too: it keeps a German screen from putting a German line in front of an English message.
        XCTAssertEqual(detector.language(for: field(LanguageSamples.english, pid: 999)), .english)
        XCTAssertEqual(hint(detector, field("Ha", pid: 1000), context: HintContexts.german), .english)
    }

    func testEachSiteOfABrowserKeepsItsOwnLanguage() {
        let detector = LanguageDetector()
        let safari = "com.apple.Safari"
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german, app: safari, host: "mail.example.com")), .german)
        XCTAssertEqual(hint(detector, field("Ha", app: safari, host: "mail.example.com", pid: 777)), .german)
        XCTAssertNil(hint(detector, field("Ha", app: safari, host: "chat.example.org", pid: 888)), "another site")
    }

    func testThenTheScreenThenTheOnlySpellingLanguage() {
        let detector = LanguageDetector()
        XCTAssertEqual(hint(detector, field("Ci"), context: HintContexts.italian, spelling: ["de"]), .italian)
        XCTAssertEqual(hint(detector, field("Ha", pid: 777), spelling: ["de_CH"]), .german)
        // The screen says too little to tell: the spelling language decides.
        let unsure = HintContexts.on("Messages", ["Pizza Pasta Hotel Taxi Bar Kino"])
        XCTAssertEqual(hint(detector, field("Ha", pid: 888), context: unsure, spelling: ["de"]), .german)
    }

    func testDecidedOncePerField() {
        let detector = LanguageDetector()
        var looks = 0
        func look(_ before: String, context: String?) -> WritingLanguage? {
            detector.hint(for: field(before), context: context, spellingLanguages: { looks += 1; return ["de"] })
        }
        XCTAssertEqual(look("Je", context: HintContexts.french), .french)
        // A German message comes in while the user types: the header stays as it was.
        XCTAssertEqual(look("Je v", context: HintContexts.german), .french)
        XCTAssertEqual(look("Je vo", context: nil), .french)
        XCTAssertEqual(looks, 0, "the screen answered; the spelling languages were never needed")
    }

    func testContextThatArrivesLateStillCounts() {
        let detector = LanguageDetector()
        XCTAssertEqual(hint(detector, field("Je"), spelling: ["de"]), .german)
        // The screen text was not ready for the first keystroke. The context line joins the header now anyway.
        XCTAssertEqual(hint(detector, field("Je v"), context: HintContexts.french, spelling: ["de"]), .french)
        XCTAssertEqual(hint(detector, field("Je vo"), context: HintContexts.german, spelling: ["de"]), .french)
    }

    func testAWindowTitleAloneDoesNotSettleTheHint() {
        let detector = LanguageDetector()
        let titleOnly = ContextAssembler.assemble(appName: "Messages", windowTitle: "Anna", pageHost: nil, visibleText: nil)!
        XCTAssertNil(hint(detector, field("Je"), context: titleOnly))
        XCTAssertEqual(hint(detector, field("Je v"), context: HintContexts.french), .french, "the screen text came later")
        XCTAssertEqual(hint(detector, field("Je vo"), context: HintContexts.german), .french, "and then it stays")
    }

    /// The header gets the same language from the first key to the last: from the hint while the detector cannot tell,
    /// then from the detector, which agrees.
    func testAMessageKeepsItsLanguageKeyByKey() {
        let messages = [
            "Hallo zusammen, ich komme morgen etwas später, weil der Zug wieder Verspätung hat",
            "Hi Team, das Meeting von morgen ist verschoben, bitte gebt mir bis Freitag kurz Feedback",
            "Hoi zäme, chunnt öpper hüt znacht no mit go es Bier trinke am See",
        ]
        for message in messages {
            XCTAssertEqual(headerLanguages(keyByKey(message), context: HintContexts.german),
                           Array(repeating: .german, count: message.count), message)
        }
        let spelled = "Kannst du mir bitte noch kurz sagen, wann wir uns morgen treffen wollen"
        XCTAssertEqual(headerLanguages(keyByKey(spelled), context: nil, spelling: ["de_CH"]),
                       Array(repeating: .german, count: spelled.count), "the only spelling language")
        let french = "Je voulais te dire que je ne pourrai pas venir demain soir"
        XCTAssertEqual(headerLanguages(keyByKey(french), context: HintContexts.french),
                       Array(repeating: .french, count: french.count))
    }

    /// The whole prompt header, as `PromptBuilder` writes it, from the first key to the last.
    func testThePromptHeaderStaysPutKeyByKey() {
        let detector = LanguageDetector()
        let message = "Hallo zusammen, ich komme morgen etwas später, weil der Zug wieder Verspätung hat"
        let headers = keyByKey(message).map { text in
            var request = CompletionRequest(prefix: text, suffix: "", context: nil, vocabulary: [], maxWords: 4,
                                            appName: "Messages", writerName: "")
            request.language = detector.language(for: field(text))
            request.languageHint = hint(detector, field(text), context: HintContexts.german)
            request.swissSpelling = true
            return PromptBuilder().header(for: request)
        }
        XCTAssertEqual(Set(headers).count, 1, "one header for the whole message")
        XCTAssertTrue(headers[0].contains("Language: German. Continue in German."))
        XCTAssertTrue(headers[0].contains(WritingLanguage.swissSpellingLine))
    }

    func testABackspaceKeepsTheLanguageKeyByKey() {
        let typed = keyByKey("Hallo zusammen, ich bin gleich dsa")
        let fixed = keyByKey("Hallo zusammen, ich bin gleich da, wartet bitte noch kurz auf mich")
        let texts = typed + [String(typed.last!.dropLast()), String(typed.last!.dropLast(2))] + fixed.dropFirst(32)
        XCTAssertEqual(headerLanguages(texts, context: HintContexts.german), Array(repeating: .german, count: texts.count))
        // Back below the letters it takes to tell: the language the detector found stays.
        let detector = LanguageDetector()
        let back = keyByKey("Hallo zusammen, ich bin gleich da") + ["Hallo zusammen, ich", "Hallo zusammen, ic"]
        XCTAssertEqual(headerLanguages(back, detector: detector, context: HintContexts.french).suffix(3), [.german, .german, .german])
    }

    /// While the detector is unsure, the hint stays; once it is sure, its language takes over.
    func testTheHintStaysUntilTheDetectorIsSure() {
        var answer: WritingLanguage?
        let detector = LanguageDetector(answering: { _ in answer })
        let unsure = "Pizza Pasta Hotel Taxi Bar Kino Wein"
        XCTAssertEqual(headerLanguages(keyByKey(unsure), detector: detector, context: nil, spelling: ["de"]),
                       Array(repeating: .german, count: unsure.count))
        answer = .french
        let sure = unsure + " und Brot dazu, bitte"
        XCTAssertEqual(detector.language(for: field(sure)), .french)
        XCTAssertNil(hint(detector, field(sure), spelling: ["de"]), "the detector's language counts")
        // Back below the letters it takes to tell: the language the detector found is the hint now.
        XCTAssertEqual(headerLanguages(["Pizza Pasta"], detector: detector, context: nil, spelling: ["de"]), [.french])
    }

    func testAFieldFirstSeenWithLettersEnoughGetsNoHint() {
        let detector = LanguageDetector(answering: { _ in nil })
        XCTAssertNil(hint(detector, field("Pizza Pasta Hotel Taxi Bar Kino"), context: HintContexts.german, spelling: ["de"]))
        XCTAssertNil(hint(detector, field("Pizza Pasta"), context: HintContexts.german, spelling: ["de"]), "as before")
    }

    /// Sure the text is in a language Tabbit does not know: the hint ends, in the field and for the app's next message.
    func testAnotherLanguageEndsTheHint() {
        let detector = LanguageDetector()
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german, pid: 777)), .german)
        let portuguese = "Obrigado pela mensagem, eu queria saber se amanhã dá para falar"
        let seen = headerLanguages(keyByKey(portuguese), detector: detector, context: nil)
        XCTAssertEqual(seen.first, .german, "the app's language, until the detector can tell")
        let rest = seen.drop { $0 == .german }
        XCTAssertFalse(rest.isEmpty)
        XCTAssertTrue(rest.allSatisfy { $0 == nil }, "no language line from then on")
        XCTAssertNil(hint(detector, field("Obrigado pela")), "nor once the text gets shorter")
        XCTAssertNil(hint(detector, field("Ol")), "nor in the next message")
    }

    func testABackspaceKeepsTheHint() {
        let detector = LanguageDetector()
        var looks = 0
        func look(_ before: String, context: String) -> WritingLanguage? {
            detector.hint(for: field(before), context: context, spellingLanguages: { looks += 1; return ["de"] })
        }
        XCTAssertEqual(look("Je v", context: HintContexts.french), .french)
        XCTAssertEqual(look("Je vo", context: HintContexts.german), .french)
        // A typo fixed while a German message comes in on screen: still the same message.
        XCTAssertEqual(look("Je v", context: HintContexts.german), .french)
        XCTAssertEqual(look("Je ", context: HintContexts.german), .french)
        XCTAssertEqual(looks, 0)
        // Emptied down to one word: a new start.
        XCTAssertEqual(look("J", context: HintContexts.german), .german)
    }

    func testAClearedFieldIsDecidedAgain() {
        let detector = LanguageDetector()
        XCTAssertEqual(hint(detector, field("Ha"), context: HintContexts.german), .german)
        // The first message turns out French, and is sent; the next one starts in the same field.
        XCTAssertEqual(detector.language(for: field(LanguageSamples.french)), .french)
        XCTAssertNil(hint(detector, field(LanguageSamples.french), context: HintContexts.german))
        XCTAssertEqual(hint(detector, field("Me"), context: HintContexts.german), .french, "the app's language now")
    }

    func testForgetDecidesAgainButKeepsTheAppsLanguage() {
        let detector = LanguageDetector()
        XCTAssertEqual(hint(detector, field("Ho"), context: HintContexts.german), .german)
        XCTAssertEqual(detector.language(for: field(LanguageSamples.spanish, pid: 777)), .spanish)
        detector.forget()
        XCTAssertEqual(hint(detector, field("Ho"), context: HintContexts.german), .spanish)
    }

    func testOnlyAFewAppsAreRemembered() {
        let detector = LanguageDetector(answering: { _ in .german })
        let count = LanguageDetector.rememberedPlaces
        for index in 0...count {
            XCTAssertEqual(detector.language(for: field(LanguageSamples.german, app: "app.\(index)", pid: pid_t(1000 + index))),
                           .german)
        }
        XCTAssertNil(hint(detector, field("Ha", app: "app.0", pid: 5000)), "the oldest app is forgotten")
        XCTAssertEqual(hint(detector, field("Ha", app: "app.1", pid: 5001)), .german)
        XCTAssertEqual(hint(detector, field("Ha", app: "app.\(count)", pid: 5002)), .german)
    }
}

/// The hint only ever adds the language lines to the prompt header, the same ones a detected language adds.
final class LanguageHintPromptTests: XCTestCase {
    private func request(prefix: String = "Ha", language: WritingLanguage? = nil, hint: WritingLanguage?,
                         swiss: Bool = false) -> CompletionRequest {
        var request = CompletionRequest(prefix: prefix, suffix: "", context: nil, vocabulary: [], maxWords: 4,
                                        appName: "Messages", writerName: "")
        request.language = language
        request.languageHint = hint
        request.swissSpelling = swiss
        return request
    }

    private func header(_ request: CompletionRequest) -> String {
        PromptBuilder().header(for: request)
    }

    func testTheHintAddsTheLanguageLine() {
        XCTAssertEqual(header(request(hint: .german)).components(separatedBy: "\n"),
                       ["A person is writing the text below in Messages.", "Language: German. Continue in German.", "", "Text:", ""])
        XCTAssertEqual(header(request(hint: .english)), header(request(hint: nil)), "English adds nothing")
        XCTAssertTrue(header(request(hint: .german, swiss: true)).contains(WritingLanguage.swissSpellingLine))
        XCTAssertFalse(header(request(hint: .french, swiss: true)).contains(WritingLanguage.swissSpellingLine))
    }

    func testTheDetectedLanguageWins() {
        XCTAssertEqual(header(request(language: .french, hint: .german)), header(request(language: .french, hint: nil)))
        XCTAssertEqual(header(request(language: .english, hint: .german)), header(request(hint: nil)))
    }
}

/// In the engine: the hint reaches the prompt, never the content rules or the word checks (they read `language`).
@MainActor
final class EngineLanguageHintTests: XCTestCase {
    private let germanLine = "Language: German. Continue in German."

    func testTheAppsLastLanguageHintsTheNextMessage() async {
        let h = EngineHarness(replies: [[" der"], []])
        h.preferences.swissSpelling = false
        h.focus.before = LanguageSamples.german + " Wir treffen uns a"
        h.type("n")
        await h.waitUntil("asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests[0].language, .german)

        // The message was sent; the next one starts in the same field.
        h.focus.before = ""
        h.type("Ha")
        await h.waitUntil("asked again") { h.backend.requests.last?.prefix == "Ha" }
        let request = h.backend.requests.last!
        XCTAssertNil(request.language, "two letters say nothing yet")
        XCTAssertEqual(request.languageHint, .german)
        XCTAssertTrue(PromptBuilder().header(for: request).contains(germanLine))
    }

    func testTheScreenHintsAShortText() async {
        let h = EngineHarness(replies: [[]], context: FakeContextProvider(reply: HintContexts.french))
        h.type("Je")
        await h.waitUntil("asked") { h.backend.requests.last?.prefix == "Je" }
        let request = h.backend.requests.last!
        XCTAssertNil(request.language)
        XCTAssertEqual(request.languageHint, .french)
        XCTAssertTrue(PromptBuilder().header(for: request).contains("Language: French. Continue in French."))
    }

    func testTheOnlySpellingLanguageHintsAShortText() async {
        let h = EngineHarness(replies: [[]])
        h.spellChecker.preferredLanguages = ["de_CH"]
        h.preferences.swissSpelling = true
        h.type("Ha")
        await h.waitUntil("asked") { h.backend.requests.last?.prefix == "Ha" }
        let request = h.backend.requests.last!
        XCTAssertNil(request.language)
        XCTAssertEqual(request.languageHint, .german)
        let header = PromptBuilder().header(for: request)
        XCTAssertTrue(header.contains(germanLine))
        XCTAssertTrue(header.contains(WritingLanguage.swissSpellingLine))
    }

    /// Typed key by key into the engine: every request's header has the language line, from the first letter on.
    func testEveryRequestOfAMessageHasTheLanguageLine() async {
        let h = EngineHarness(replies: [], context: FakeContextProvider(reply: HintContexts.german))
        h.preferences.fixTypos = false
        let message = "Hallo zusammen, ich komme morgen etwas später, weil der Zug wieder Verspätung hat"
        var asked = 0
        for character in message {
            h.type(String(character))
            let prefix = h.focus.before
            guard RequestGate.modelRejection(prefix: prefix) == nil else { continue }
            await h.waitUntil("asked for \(prefix)") { h.backend.requests.last?.prefix == prefix }
            guard let request = h.backend.requests.last, request.prefix == prefix else { return }
            XCTAssertTrue(PromptBuilder().header(for: request).contains(germanLine), prefix)
            asked += 1
        }
        XCTAssertGreaterThan(asked, message.count / 2)
    }

    func testNoHintWithoutAnythingToGoOn() async {
        let h = EngineHarness(replies: [[]])
        h.spellChecker.preferredLanguages = ["en", "de"]
        h.type("Ha")
        await h.waitUntil("asked") { h.backend.requests.last?.prefix == "Ha" }
        XCTAssertNil(h.backend.requests.last?.languageHint)
        XCTAssertFalse(PromptBuilder().header(for: h.backend.requests.last!).contains("Language:"))
    }
}
