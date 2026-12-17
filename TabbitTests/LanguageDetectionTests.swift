import ApplicationServices
import XCTest
@testable import Tabbit

enum LanguageSamples {
    static let german = "Ich wollte dir nur kurz sagen, dass ich morgen leider nicht kommen kann, weil ich noch arbeiten muss."
    static let french = "Je voulais te dire que je ne pourrai pas venir demain parce que je dois encore travailler."
    static let english = "I just wanted to let you know that I can't make it tomorrow because I still have to work."
    static let italian = "Volevo solo dirti che domani non posso venire perché devo ancora lavorare in ufficio."
    static let spanish = "Solo quería decirte que mañana no puedo ir porque todavía tengo que trabajar en la oficina."
}

extension LanguageDetector {
    /// A detector whose recognizer answers `detect` whenever it is asked; with too few letters it still finds nothing,
    /// as the real one.
    convenience init(answering detect: @escaping (String) -> WritingLanguage?) {
        self.init(find: { text in
            let language = detect(text)
            guard LanguageDetection.hasEnoughLetters(text) else { return .tooFewLetters }
            return language.map(LanguageDetection.Finding.language) ?? .unsure
        })
    }
}

final class LanguageDetectionTests: XCTestCase {
    func testTellsLongSentencesApart() {
        XCTAssertEqual(LanguageDetection.detect(LanguageSamples.german), .german)
        XCTAssertEqual(LanguageDetection.detect(LanguageSamples.french), .french)
        XCTAssertEqual(LanguageDetection.detect(LanguageSamples.english), .english)
        XCTAssertEqual(LanguageDetection.detect(LanguageSamples.italian), .italian)
        XCTAssertEqual(LanguageDetection.detect(LanguageSamples.spanish), .spanish)
    }

    func testTooFewLettersSayNothing() {
        XCTAssertNil(LanguageDetection.detect("Hallo"))
        XCTAssertNil(LanguageDetection.detect("Merci"))
        XCTAssertNil(LanguageDetection.detect("Hallo, wie gehts? 123 456 789 000"), "digits and marks are not letters")
        XCTAssertNil(LanguageDetection.detect(""))
    }

    func testAnUnsureGuessSaysNothing() {
        // 26 letters of words every one of these languages uses: the recognizer cannot be sure.
        let sample = "Pizza Pasta Hotel Taxi Bar Kino"
        XCTAssertGreaterThanOrEqual(sample.filter(\.isLetter).count, LanguageDetection.minimumLetters)
        XCTAssertNil(LanguageDetection.detect(sample))
    }

    func testOnlyTheEndOfTheTextCounts() {
        let longEnglish = String(repeating: LanguageSamples.english + " ", count: 10)
        XCTAssertGreaterThan(longEnglish.count, LanguageDetection.sampleLength)
        // Up to 500 characters of German at the end, after a lot of English: the German is what is written now.
        let germanTail = String(repeating: LanguageSamples.german + " ", count: 5).suffix(LanguageDetection.sampleLength)
        XCTAssertEqual(LanguageDetection.detect(longEnglish + germanTail), .german)
        XCTAssertEqual(LanguageDetection.detect(String(repeating: LanguageSamples.german + " ", count: 10) + longEnglish), .english)
    }

    /// The rewrite panel judges a selection as a whole: an English mail that ends in a German disclaimer is English,
    /// so the Translate row still offers German.
    func testASelectionIsJudgedAsAWhole() {
        let body = "Hi Sarah,\n\nThanks for sending over the draft contract yesterday. I went through it this morning and it "
            + "looks good overall. I have two small questions about the payment schedule in section four and the notice period "
            + "in section seven. Could we go over them on a short call on Thursday afternoon? I am free after two o'clock. "
            + "Please also send me the signed copy of the offer once you have it.\n\nBest regards,\nAlex\n\n"
        let disclaimer = "--\nDiese E-Mail kann vertrauliche und rechtlich geschützte Informationen enthalten. Wenn Sie nicht "
            + "der richtige Adressat sind oder diese E-Mail irrtümlich erhalten haben, informieren Sie bitte sofort den Absender "
            + "und löschen Sie diese Nachricht. Das unerlaubte Kopieren sowie die unbefugte Weitergabe dieser E-Mail und der "
            + "darin enthaltenen Informationen sind nicht gestattet. Wir übernehmen keine Haftung für Schäden, die durch Viren "
            + "in dieser Nachricht oder ihren Anhängen entstehen könnten."
        let mail = body + disclaimer
        XCTAssertEqual(LanguageDetection.detect(mail), .german, "the end alone reads as German")
        let language = LanguageDetection.detect(selection: mail)
        XCTAssertEqual(language, .english)
        XCTAssertEqual(RewriteTranslation.offeredLanguages(source: language, last: nil), [.german, .french, .italian, .spanish])
        XCTAssertEqual(LanguageDetection.detect(selection: LanguageSamples.italian), .italian)
        XCTAssertNil(LanguageDetection.detect(selection: "Hallo"), "too few letters, as for typing")
    }

    /// Languages Tabbit does not know are not passed off as their neighbours: no "Continue in Spanish" for
    /// Portuguese, and no Spanish or German dictionary for the typo checker.
    func testOtherLanguagesSayNothing() {
        let portuguese = "Obrigado pela mensagem, eu queria saber se você pode me ajudar amanhã com o projeto."
        let dutch = "Ik wilde je even laten weten dat ik morgen helaas niet kan komen omdat ik nog moet werken."
        let catalan = "Només volia dir-te que demà no puc venir perquè encara he de treballar a l'oficina."
        XCTAssertNil(LanguageDetection.detect(portuguese), "not Spanish")
        XCTAssertNil(LanguageDetection.detect(dutch), "not German")
        XCTAssertNil(LanguageDetection.detect(catalan), "not Spanish")
    }

    /// Why no language: too few letters, or sure of a language Tabbit does not know (the hint goes by the difference).
    func testFindsWhyThereIsNoLanguage() {
        XCTAssertEqual(LanguageDetection.find("Hallo zusammen"), .tooFewLetters)
        XCTAssertEqual(LanguageDetection.find(LanguageSamples.german), .language(.german))
        XCTAssertEqual(LanguageDetection.find("Obrigado pela mensagem, eu queria saber se você pode me ajudar amanhã."),
                       .otherLanguage)
        XCTAssertEqual(LanguageDetection.find("Ik wilde je even laten weten dat ik morgen helaas niet kan komen."),
                       .otherLanguage)
    }

    func testThresholds() {
        XCTAssertEqual(LanguageDetection.sampleLength, 500)
        XCTAssertEqual(LanguageDetection.minimumLetters, 20)
        XCTAssertEqual(LanguageDetection.minimumConfidence, 0.80, accuracy: 0.0001)
    }

    func testEnglishAddsNoPromptLine() {
        XCTAssertNil(WritingLanguage.english.promptLine)
        XCTAssertEqual(WritingLanguage.german.promptLine, "Language: German. Continue in German.")
        XCTAssertEqual(WritingLanguage.french.promptLine, "Language: French. Continue in French.")
        XCTAssertEqual(WritingLanguage.italian.promptLine, "Language: Italian. Continue in Italian.")
        XCTAssertEqual(WritingLanguage.spanish.promptLine, "Language: Spanish. Continue in Spanish.")
        XCTAssertEqual(WritingLanguage.german.spellCheckerLanguage, "de")
        XCTAssertEqual(WritingLanguage.french.spellCheckerLanguage, "fr")
    }
}

@MainActor
final class LanguageDetectorCacheTests: XCTestCase {
    private var calls: [String] = []
    private var answer: WritingLanguage?
    private var detector: LanguageDetector!

    override func setUp() async throws {
        calls = []
        answer = nil
        detector = LanguageDetector(answering: { [unowned self] text in
            calls.append(text)
            return answer
        })
    }

    private func field(_ before: String, pid: pid_t = 4242, element: AXUIElement? = nil) -> FieldSnapshot {
        FieldSnapshot(appBundleID: "com.apple.TextEdit", appName: "TextEdit", pid: pid,
                      element: element ?? AXUIElementCreateApplication(pid),
                      textBeforeCaret: before, textAfterCaret: "", selectedText: "", caretRect: nil,
                      fieldFrame: nil, fontSize: nil, isSecure: false, browserHost: nil, windowTitle: nil)
    }

    func testTheLanguageStaysWhileTypingMore() {
        answer = .german
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .german)
        answer = .english
        let more = LanguageSamples.german + " And now a long run of English words that goes on and on and on."
        XCTAssertEqual(detector.language(for: field(more)), .german, "decided once per field")
        XCTAssertEqual(calls.count, 1)
    }

    func testWorksWithTheRealRecognizer() {
        let detector = LanguageDetector()
        XCTAssertEqual(detector.language(for: field(LanguageSamples.french)), .french)
        XCTAssertEqual(detector.language(for: field(LanguageSamples.french + " " + LanguageSamples.english)), .french)
    }

    func testTooFewLettersLookAgainAsSoonAsThereAreEnough() {
        XCTAssertNil(detector.language(for: field("Hallo")))
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(detector.language(for: field("Hallo zusammen, ich")))
        XCTAssertEqual(calls.count, 1, "16 letters are still too few")
        answer = .german
        // The 20th letter, only 19 characters after the first look.
        XCTAssertEqual(detector.language(for: field("Hallo zusammen, ich komm")), .german)
        XCTAssertEqual(calls.count, 2)
    }

    func testUnsureLooksAgainOnlyAfterTwentyMoreCharacters() {
        let unsure = String(repeating: "x", count: 25)
        XCTAssertNil(detector.language(for: field(unsure)))
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(detector.language(for: field(unsure + String(repeating: "x", count: 19))))
        XCTAssertEqual(calls.count, 1, "19 more characters are not enough")
        answer = .german
        XCTAssertEqual(detector.language(for: field(unsure + String(repeating: "x", count: 20))), .german)
        XCTAssertEqual(calls.count, 2)
    }

    func testTheNextTryCountsFromTheLastOne() {
        XCTAssertNil(detector.language(for: field(String(repeating: "a", count: 10))))
        XCTAssertNil(detector.language(for: field(String(repeating: "a", count: 30))))
        XCTAssertEqual(calls.count, 2)
        XCTAssertNil(detector.language(for: field(String(repeating: "a", count: 45))))
        XCTAssertEqual(calls.count, 2)
        XCTAssertNil(detector.language(for: field(String(repeating: "a", count: 50))))
        XCTAssertEqual(calls.count, 3)
    }

    func testAnotherElementOrAppStartsOver() {
        answer = .german
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .german)
        answer = .french
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german, pid: 777)), .french, "another app")
        XCTAssertEqual(calls.count, 2)

        answer = .english
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german, pid: 777, element: AXUIElementCreateSystemWide())),
                       .english, "another element in the same app")
        XCTAssertEqual(calls.count, 3)
    }

    func testShorterTextStartsOver() {
        answer = .german
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .german)
        answer = .french
        // The message was sent and the field is empty again: the next one may be in another language.
        XCTAssertEqual(detector.language(for: field(String(LanguageSamples.french.prefix(30)))), .french)
        XCTAssertEqual(calls.count, 2)
    }

    func testForgetStartsOver() {
        answer = .german
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .german)
        detector.forget()
        answer = .italian
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .italian)
    }

    func testDeletingAFewCharactersAfterDecidingKeepsTheLanguage() {
        answer = .german
        XCTAssertEqual(detector.language(for: field(String(LanguageSamples.german.prefix(40)))), .german)
        answer = .english
        XCTAssertEqual(detector.language(for: field(LanguageSamples.german)), .german)
        // Shorter than a moment ago, but still longer than when the language was decided.
        XCTAssertEqual(detector.language(for: field(String(LanguageSamples.german.dropLast(3)))), .german)
        XCTAssertEqual(calls.count, 1)
    }
}
