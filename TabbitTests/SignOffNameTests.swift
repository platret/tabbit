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
                     "Ciao,", "Best regards from Zurich,", "- Best,"] {
            XCTAssertNil(rest("Some text above.\n\n\(line)\n"), line)
        }
    }

    func testAThankYouWithAnExclamationMarkOpensRatherThanCloses() {
        XCTAssertNil(rest("Hi Anna,\n\nThanks!\n"))
        XCTAssertNil(rest("Hi Anna,\n\nMerci !\n"))
        XCTAssertEqual(rest("Hi Anna,\n\nSee you.\n\nThanks\n"), writer, "alone on its line it closes")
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
        XCTAssertNil(rest(above, after: "\nAlex Muster"), "right below")
        // A quoted message further down may well greet the user.
        XCTAssertEqual(rest(above, after: "\n\nOn Monday, Sandra wrote:\n>\n> Hi Alex,"), writer)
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

        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.apple.TextEdit", host: nil))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.microsoft.teams2", host: nil))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.google.Chrome", host: nil))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.google.Chrome", host: "docs.google.com"))
        XCTAssertFalse(AppCatalog.isMail(bundleID: "com.google.Chrome", host: "notmail.google.com.example.org"))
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
