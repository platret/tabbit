import XCTest
@testable import Tabbit

/// The writer's name on the line after a sign-off, and which apps count as mail. No model anywhere.
final class SignOffNameTests: XCTestCase {
    private let writer = "Alex Muster"

    private func rest(_ prefix: String, after suffix: String = "", name: String? = nil) -> String? {
        SignOffName.rest(of: name ?? writer, prefix: prefix, suffix: suffix)
    }

    // MARK: Sign-offs

    func testTheLineAfterASignOffGetsTheWholeName() {
        let signOffs = [
            "Best,", "Best regards,", "Kind regards,", "Cheers,", "Cheers!", "Thanks,", "Many thanks,",
            "Liebe Grüsse", "Liebe Grüße", "Liebe Gruesse", "Viele Grüsse,", "Freundliche Grüsse", "Beste Grüsse",
            "Mit freundlichen Grüssen", "Mit freundlichen Grüßen", "Liebi Grüess", "LG",
            "Cordialement,", "Bien à vous,", "Bonne journée,", "Bonne journée !", "Merci,",
            "Cordiali saluti,", "Saluti,", "Un saludo,", "Saludos,", "Atentamente,",
            "Best regards.", "Mit freundlichen Grüssen.", "Thanks.",
            "Liebe Grüsse aus Zürich", "Sonnige Grüsse aus Bern,", "Viele Grüsse aus dem Tessin",
            "Es Grüessli us Bern",
        ]
        for signOff in signOffs {
            XCTAssertEqual(rest("Thanks for the update.\n\n\(signOff)\n"), writer, signOff)
        }
    }

    func testCaseSpacesAndCurlyQuotesDoNotMatter() {
        XCTAssertEqual(rest("See you then.\n\n  BEST   REGARDS ,\n"), writer)
        XCTAssertEqual(rest("À demain.\n\nJe t’embrasse,\n"), writer)
        XCTAssertEqual(rest("See you then.\r\n\r\nBest regards,\r\n"), writer, "Windows line breaks")
    }

    func testOtherLinesAreNoSignOff() {
        for line in ["Hi Anna,", "Best regards, Alex", "The best", "Thanks for your help,", "Hallo zusammen,",
                     "Ciao,", "Best regards from Zurich,", "- Best,", "Liebe Grüsse aus", "Best..."] {
            XCTAssertNil(rest("Some text above.\n\n\(line)\n"), line)
        }
    }

    func testAThankYouRightUnderTheGreetingOpensTheReply() {
        let openings = ["Hi Anna,\n\nThanks!\n", "Hi Anna,\n\nMerci !\n", "Hi Anna,\n\nThanks\n", "Hallo Anna\n\nDanke,\n",
                        "Dear Mr. Smith,\nThank you.\n", "Liebe Frau Meier\n\nVielen Dank\n"]
        for opening in openings {
            XCTAssertNil(rest(opening), opening)
        }
        XCTAssertEqual(rest("Hi Anna,\n\nSee you.\n\nThanks\n"), writer, "alone on its line it closes")
        XCTAssertEqual(rest("Hi Anna,\n\nBest,\n"), writer, "a sign-off is one wherever it is")
    }

    func testAThankYouWithAnExclamationMarkClosesAfterABlankLine() {
        XCTAssertEqual(rest("Hi Anna,\n\nCould you send the deck by Friday?\n\nThanks!\n"), writer)
        XCTAssertEqual(rest("Could you send the deck by Friday?\n\nMerci !\n"), writer)
        XCTAssertNil(rest("Hi Anna,\n\nCould you send the deck by Friday?\nThanks!\n"), "the end of a line of text")
    }

    // MARK: Where on the line

    func testATypedStartGetsTheRest() {
        XCTAssertEqual(rest("Talk soon.\n\nBest,\nA"), "lex Muster")
        XCTAssertEqual(rest("Talk soon.\n\nBest,\nal"), "ex Muster", "case ignored")
        XCTAssertEqual(rest("Talk soon.\n\nBest,\nAlex"), " Muster")
        XCTAssertEqual(rest("Talk soon.\n\nBest,\nAlex "), "Muster")
    }

    func testSomethingElseOrTheWholeNameGetsNothing() {
        XCTAssertNil(rest("Talk soon.\n\nBest,\nSa"))
        XCTAssertNil(rest("Talk soon.\n\nBest,\n A"), "a space first is no start of the name")
        XCTAssertNil(rest("Talk soon.\n\nBest,\nAlex Muster"))
        XCTAssertNil(rest("Talk soon.\n\nBest,\nalex muster"))
        XCTAssertNil(rest("Talk soon.\n\nBest,\n", name: ""), "no name set")
    }

    func testOnlyTheLineRightAfterTheSignOff() {
        XCTAssertNil(rest("Talk soon.\n\nBest,\n\n"), "a blank line in between")
        XCTAssertNil(rest("Talk soon.\n\nBest,"), "still on the sign-off line")
        XCTAssertNil(rest("Talk soon.\n\nBest, "))
        XCTAssertNil(rest("Talk soon.\n\nBest,\nAlex\n"), "the line after the name")
    }

    func testTextAfterTheCaretOnItsLineGetsNothing() {
        XCTAssertNil(rest("Talk soon.\n\nBest,\n", after: "Sandra"))
        XCTAssertEqual(rest("Talk soon.\n\nBest,\n", after: "  \n\nOn Monday, Sandra wrote:"), writer)
    }

    func testAFirstLineIsNoSignOff() {
        XCTAssertNil(rest("Thanks,\n"), "a reply that opens with thanks")
        XCTAssertNil(rest("\n\nBest,\n"))
        XCTAssertNil(rest("Best,\nA"))
        let long = String(repeating: "Lots of text. ", count: 40) + "\n\nBest,\n"
        XCTAssertGreaterThan(long.count, SignOffName.window)
        XCTAssertEqual(rest(long), writer, "text above the window counts as text above")
    }

    func testASignatureBelowThatHoldsTheNameGetsNothing() {
        let above = "Talk soon.\n\nBest regards,\n"
        XCTAssertNil(rest(above, after: "\n\n-- \nAlex Muster\n+41 79 123 45 67"))
        XCTAssertNil(rest(above, after: "\n--\nalex@example.com"))
        XCTAssertNil(rest(above, after: "\n--\nDr. Alex Muster"), "anywhere under the delimiter")
        XCTAssertNil(rest(above, after: "\nAlex Muster"), "right below")
        XCTAssertNil(rest(above, after: "\n\nAlex Muster | Muster Design\nBahnhofstrasse 12, Zürich"))
        // Gmail puts the signature above the quoted mail.
        XCTAssertNil(rest(above, after: "\n\n-- \nAlex Muster\n\nOn Thu, Dec 17, 2026 at 10:00 AM Sandra Example " +
                          "<sandra@example.com> wrote:\n\nHi Alex,"))
    }

    /// The quoted mail under a reply greets the user, as Apple Mail, Gmail and Outlook lay it out. It is no signature.
    func testAQuotedMessageBelowIsNoSignature() {
        let above = "Sounds good, see you on Monday.\n\nBest regards,\n"
        let sandra = "Sandra Example <sandra@example.com>"
        let quotes = [
            // Apple Mail: the attribution, then the quoted mail without ">".
            "\n\nOn 17 Dec 2026, at 10:00, \(sandra) wrote:\n\nHi Alex,\n\nCould you send the slides?",
            "\n\nAm 17.12.2026 um 10:00 schrieb \(sandra):\n\nHallo Alex\n\nKannst du sie schicken?",
            "\n\nLe 17 déc. 2026 à 10:00, \(sandra) a écrit :\n\nAlex, tu peux les envoyer ?",
            "\n\nIl giorno 17 dic 2026, alle ore 10:00, \(sandra) ha scritto:\n\nAlex, puoi mandarle?",
            "\n\nEl 17 dic 2026, a las 10:00, \(sandra) escribió:\n\nAlex, ¿puedes enviarlas?",
            // Gmail, in plain text and with the attribution wrapped.
            "\n\nOn Thu, Dec 17, 2026 at 10:00 AM \(sandra) wrote:\n> Hi Alex,\n>\n> Could you?",
            "\n\nOn Thu, Dec 17, 2026 at 10:00 AM Sandra Example <\nsandra@example.com> wrote:\n\nAlex, could you?",
            "\n\nOn Monday, Sandra wrote:\n> Hi Alex,",
            // Outlook: a header block, after a line of underscores on the web.
            "\n\nFrom: Sandra Example <sandra@example.com>\nSent: Thursday, 17 December 2026 10:00\nTo: Alex Muster",
            "\n\n________________________________\nVon: Sandra Example <sandra@example.com>\nAn: Alex Muster",
            "\n\n-----Original Message-----\nAlex Muster wrote earlier",
            "\n\nBegin forwarded message:\n\nAlex, see below",
        ]
        for quote in quotes {
            XCTAssertEqual(rest(above, after: quote), writer, quote)
        }
    }

    func testAFirstNameThatIsAlsoAWord() {
        let above = "Sounds good.\n\nBest,\n"
        let mark = "Mark Weber"
        XCTAssertEqual(rest(above, after: "\n\nOn Monday, Sandra wrote:\n\nMark the date: Friday.", name: mark), mark)
        XCTAssertEqual(rest(above, after: "\n\nWe will mark the slides as final.", name: mark), mark,
                       "not the first word")
        XCTAssertNil(rest(above, after: "\n\nMark Weber\nWeber Design", name: mark))
    }

    func testTheNameIsOfferedAsStored() {
        XCTAssertEqual(rest("Talk soon.\n\nBest,\n", name: "Alex"), "Alex")
        XCTAssertEqual(rest("Talk soon.\n\nLiebe Grüsse\nZoë", name: "Zoë Brunner"), " Brunner")
        XCTAssertNil(rest("Talk soon.\n\nLiebe Grüsse\nZoe", name: "Zoë Brunner"), "accents are kept, as in About me")
    }

    // MARK: Mail apps

    func testMailAppsAndWebMail() {
        XCTAssertTrue(AppCatalog.isMail(bundleID: "com.apple.mail", host: nil))
        XCTAssertTrue(AppCatalog.isMail(bundleID: "com.microsoft.Outlook", host: nil))
        XCTAssertTrue(AppCatalog.isMail(bundleID: "com.google.Chrome", host: "mail.google.com"))
        XCTAssertTrue(AppCatalog.isMail(bundleID: "com.apple.Safari", host: "Outlook.Office.com"))
        XCTAssertTrue(AppCatalog.isMail(bundleID: "com.apple.Safari", host: "eu.mail.yahoo.com"), "a subdomain")
        XCTAssertTrue(AppCatalog.isMail(bundleID: "com.readdle.SparkDesktop", host: nil))
        XCTAssertTrue(AppCatalog.isMail(bundleID: "com.apple.Safari", host: "mail.infomaniak.com"))

        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.apple.TextEdit", host: nil))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.microsoft.teams2", host: nil))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.google.Chrome", host: nil))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.google.Chrome", host: "docs.google.com"))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.google.Chrome", host: "notmail.google.com.example.org"))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.apple.Safari", host: "www.icloud.com"),
                       "all of iCloud, not only its mail")
    }

    func testEveryBuiltInWebMailStyleSiteAndMailAppIsMail() {
        for host in WritingStyleDefaults.sites.keys {
            XCTAssertTrue(AppCatalog.isMail(bundleID: "com.apple.Safari", host: host), host)
        }
        for bundleID in ["com.apple.mail", "com.microsoft.Outlook"] {
            XCTAssertNotNil(WritingStyleDefaults.apps[bundleID])
            XCTAssertTrue(AppCatalog.isMail(bundleID: bundleID, host: nil), bundleID)
        }
    }
}
