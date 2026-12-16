import XCTest
@testable import Tabbit

/// Filling a form field, and the user's details in free text: cues in five languages and the start of an email,
/// website or phone number. No model anywhere.
final class AboutMeMatcherTests: XCTestCase {
    private let email = "alex.muster@example.com"
    private let phone = "+41 79 123 45 67"
    private let address = "Bahnhofstrasse 12, 8001 Zürich"

    private var facts: AboutMeFacts {
        AboutMeFacts(name: "Alex Muster", details: [
            .email: email, .phone: phone, .website: "alexmuster.ch", .street: "Bahnhofstrasse 12",
            .postalCode: "8001", .city: "Zürich", .company: "Muster Design",
        ])
    }

    /// Dictionary words for the email rule.
    private let knownWords: Set<String> = ["info", "send", "it", "to", "hello", "call", "me"]

    private func match(_ prefix: String, _ facts: AboutMeFacts? = nil) -> AboutMeMatch? {
        let words = knownWords
        return AboutMeMatcher.match(prefix: prefix, facts: facts ?? self.facts, isKnownWord: { words.contains($0.lowercased()) })
    }

    private func assertCues(_ table: [(String, FieldKind, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (prefix, kind, rest) in table {
            XCTAssertEqual(match(prefix), AboutMeMatch(kind: kind, rest: rest), "\"\(prefix)\"", file: file, line: line)
        }
    }

    // MARK: Form fields

    func testAnEmptyFieldGetsTheWholeValue() {
        XCTAssertEqual(AboutMeFill.rest(of: email, before: "", after: ""), email)
    }

    func testACaseInsensitiveStartGetsTheRest() {
        XCTAssertEqual(AboutMeFill.rest(of: email, before: "ALEX.M", after: ""), "uster@example.com")
        XCTAssertEqual(AboutMeFill.rest(of: "Zürich", before: "zü", after: ""), "rich")
        XCTAssertNil(AboutMeFill.rest(of: "Zürich", before: "Zu", after: ""), "accents are kept")
    }

    func testSomethingElseGetsNothing() {
        XCTAssertNil(AboutMeFill.rest(of: email, before: "bob", after: ""))
        XCTAssertNil(AboutMeFill.rest(of: email, before: "alex.muster@example.com.au", after: ""), "longer than the value")
    }

    func testACompleteValueGetsNothing() {
        XCTAssertNil(AboutMeFill.rest(of: email, before: email, after: ""))
        XCTAssertNil(AboutMeFill.rest(of: email, before: email.uppercased(), after: ""))
        XCTAssertNil(AboutMeFill.rest(of: "", before: "", after: ""), "nothing stored")
    }

    func testTextAfterTheCaretGetsNothing() {
        XCTAssertNil(AboutMeFill.rest(of: email, before: "", after: "x"))
        XCTAssertNil(AboutMeFill.rest(of: email, before: "alex", after: ".muster@example.com"))
    }

    func testSmartQuotesCompareAsStraight() {
        XCTAssertEqual(AboutMeFill.rest(of: "O'Brien Ltd", before: "O\u{2019}Br", after: ""), "ien Ltd")
        XCTAssertEqual(AboutMeFill.rest(of: "O\u{2019}Brien Ltd", before: "o'br", after: ""), "ien Ltd")
    }

    // MARK: Cues

    func testEnglishCues() {
        assertCues([
            ("My email is", .email, " " + email),
            ("my email is ", .email, email),
            ("Email:", .email, " " + email),
            ("Email: ", .email, email),
            ("E-mail: al", .email, "ex.muster@example.com"),
            ("reach me at ", .email, email),
            ("Call me on +41 7", .phone, "9 123 45 67"),
            ("Tel.: ", .phone, phone),
            ("my address is ", .address, address),
            ("My name is ", .fullName, "Alex Muster"),
            ("my website is ", .website, "alexmuster.ch"),
            ("Thanks! You can reach me at ", .email, email),
            ("Company: ", .company, "Muster Design"),
            ("Hi Sam,\nmy email is ", .email, email),
        ])
        let noEmail = AboutMeFacts(name: "Alex Muster", details: [.phone: phone])
        XCTAssertEqual(match("reach me at ", noEmail), AboutMeMatch(kind: .phone, rest: phone),
                       "with no email, the phone number")
        XCTAssertEqual(match("reach me at +41", facts), AboutMeMatch(kind: .phone, rest: " 79 123 45 67"),
                       "what is typed decides between them")
    }

    func testGermanCues() {
        assertCues([
            ("Meine E-Mail-Adresse ist ", .email, email),
            ("meine Nummer ist ", .phone, phone),
            ("Natel: ", .phone, phone),
            ("Ich heiße ", .fullName, "Alex Muster"),
            ("Meine Adresse ist ", .address, address),
            ("E-Mail-Adresse: ", .email, email),
            ("Erreichbar unter ", .phone, phone),
            ("PLZ: ", .postalCode, "8001"),
        ])
    }

    func testFrenchCues() {
        assertCues([
            ("Mon adresse e-mail est ", .email, email),
            ("mon numéro est ", .phone, phone),
            ("Tél. : ", .phone, phone),
            ("Je m\u{2019}appelle ", .fullName, "Alex Muster"),
            ("Courriel : ", .email, email),
            ("NPA : ", .postalCode, "8001"),
        ])
    }

    func testItalianCues() {
        assertCues([
            ("La mia email è ", .email, email),
            ("il mio numero è ", .phone, phone),
            ("Mi chiamo ", .fullName, "Alex Muster"),
            ("Indirizzo: ", .address, address),
            ("CAP: ", .postalCode, "8001"),
        ])
    }

    func testSpanishCues() {
        assertCues([
            ("Mi correo es ", .email, email),
            ("mi número es ", .phone, phone),
            ("Me llamo ", .fullName, "Alex Muster"),
            ("Teléfono: ", .phone, phone),
            ("Código postal: ", .postalCode, "8001"),
        ])
    }

    func testCuesNeedAWordStartAndTheEndOfTheLine() {
        XCTAssertNil(match("Hotmail:"))
        XCTAssertNil(match("my email is great"))
        XCTAssertNil(match("my email isn't"))
        XCTAssertNil(match("Email:\nHi"))
        XCTAssertNil(match("my email is " + email), "the value is complete")
        XCTAssertNil(match("my email is " + email + " "))
        XCTAssertNil(match("File name: "), "a label cue after another word is about something else")
        XCTAssertNil(match("Project name:"))
    }

    func testACueWithoutAValueGivesNothing() {
        let noEmail = AboutMeFacts(name: "Alex Muster", details: [.street: "Bahnhofstrasse 12", .city: "Zürich"])
        XCTAssertNil(match("my email is ", noEmail), "never another detail in its place")
        XCTAssertNil(match("Tel.: ", noEmail))
        XCTAssertNil(match("my name is ", AboutMeFacts(details: [.email: email])))
        XCTAssertNil(match("my email is ", AboutMeFacts()), "nothing stored")
    }

    // MARK: Prefixes

    func testEmailPrefix() {
        XCTAssertEqual(match("Send it to alex.m"), AboutMeMatch(kind: .email, rest: "uster@example.com"))
        XCTAssertEqual(match("(alex.muster@"), AboutMeMatch(kind: .email, rest: "example.com"))
        XCTAssertEqual(match("write to alex.muster@ex"), AboutMeMatch(kind: .email, rest: "ample.com"))
        XCTAssertNil(match("ale"), "too short to tell")
        XCTAssertNil(match("Hi alex"), "the user's own name is not the start of the email")
        let info = AboutMeFacts(details: [.email: "info@acme.ch"])
        XCTAssertNil(match("Send info", info), "a dictionary word")
        XCTAssertEqual(match("Send info@", info), AboutMeMatch(kind: .email, rest: "acme.ch"))
        let glued = AboutMeFacts(name: "Alex Muster", details: [.email: "alexmuster@example.com", .website: "alexmuster.ch"])
        XCTAssertEqual(match("alexmu", glued), AboutMeMatch(kind: .email, rest: "ster@example.com"),
                       "no word and not the name")
        XCTAssertNil(match("alexmu"), "not a start of alex.muster@example.com")
        XCTAssertNil(match("alex.muster@example.com"), "complete")
        XCTAssertNil(match("bob.m"))
    }

    func testWebsitePrefix() {
        let www = AboutMeFacts(details: [.website: "www.alexmuster.ch"])
        XCTAssertEqual(match("see www.alexm", www), AboutMeMatch(kind: .website, rest: "uster.ch"))
        XCTAssertEqual(match("see alexmuster.c"), AboutMeMatch(kind: .website, rest: "h"))
        let https = AboutMeFacts(details: [.website: "https://alexmuster.ch", .email: email])
        XCTAssertNil(match("alexm", https), "no dot: it could be the email too")
        XCTAssertEqual(match("https://alexm", https), AboutMeMatch(kind: .website, rest: "uster.ch"))
        XCTAssertEqual(match("alexmuster.", https), AboutMeMatch(kind: .website, rest: "ch"))
    }

    func testPhonePrefix() {
        XCTAssertEqual(match("+41 79 12"), AboutMeMatch(kind: .phone, rest: "3 45 67"))
        XCTAssertEqual(match("+417912"), AboutMeMatch(kind: .phone, rest: "34567"))
        XCTAssertEqual(match("Call +41 79 12"), AboutMeMatch(kind: .phone, rest: "3 45 67"))
        XCTAssertNil(match("079"), "three digits")
        XCTAssertNil(match("+41 79 999"), "another number")
        XCTAssertNil(match("x+41 79 12"), "not at a word start")
    }

    func testTheNameNeedsACue() {
        XCTAssertNil(match("Alex M"))
        XCTAssertNil(match("Best, Alex"))
    }

    func testOnlyTheLastLineCounts() {
        XCTAssertNil(match("my email is \n"))
        XCTAssertNil(match(""))
        XCTAssertEqual(AboutMeMatcher.currentLine(of: "one\ntwo"), "two")
        let long = String(repeating: "x", count: 300)
        XCTAssertEqual(AboutMeMatcher.currentLine(of: long).count, AboutMeMatcher.lineWindow)
    }

    // MARK: Starts that are not the user's

    func testANameEndingASentenceIsNoStartOfTheEmail() {
        XCTAssertNil(match("See you soon, Alex."))
        XCTAssertNil(match("My name is Alex."))
        XCTAssertNil(match("Thanks, Alex,"))
        XCTAssertNil(match("Ask Alex!"))
        XCTAssertEqual(match("alex.m"), AboutMeMatch(kind: .email, rest: "uster@example.com"), "a dot with more after it")
        let desk = AboutMeFacts(details: [.email: "info.desk@acme.ch"])
        XCTAssertNil(match("More info.", desk), "a dictionary word before a full stop")
        XCTAssertEqual(match("info.d", desk), AboutMeMatch(kind: .email, rest: "esk@acme.ch"))
        let info = AboutMeFacts(details: [.email: "info@acme.ch"])
        XCTAssertEqual(match("info@", info), AboutMeMatch(kind: .email, rest: "acme.ch"), "an @ counts at the end")
        let site = AboutMeFacts(name: "Alex Muster", details: [.website: "alex.ch"])
        XCTAssertNil(match("See you, Alex.", site), "nor of the website")
        XCTAssertEqual(match("see alex.c", site), AboutMeMatch(kind: .website, rest: "h"))
    }

    func testCountryAndAreaCodesAreNoStartOfThePhoneNumber() {
        XCTAssertNil(match("Call Sam on +41 79"), "every Swiss mobile number starts so")
        XCTAssertNil(match("+41 79 1"), "five digits")
        XCTAssertEqual(match("+41 79 12"), AboutMeMatch(kind: .phone, rest: "3 45 67"), "six digits and half of them")
        XCTAssertNil(match("079 12"))
        let long = AboutMeFacts(details: [.phone: "+49 1512 3456789"])
        XCTAssertNil(match("+49 1512", long), "six of thirteen digits")
        XCTAssertEqual(match("+49 1512 3", long), AboutMeMatch(kind: .phone, rest: "456789"))
    }

    func testABareSchemeOrWwwIsNoStartOfTheWebsite() {
        let https = AboutMeFacts(details: [.website: "https://alexmuster.ch"])
        XCTAssertNil(match("Look at https://", https))
        XCTAssertNil(match("see http", https))
        XCTAssertNil(match("see https:/", https))
        XCTAssertNil(match("https://al", https), "two letters of the host")
        XCTAssertEqual(match("https://ale", https), AboutMeMatch(kind: .website, rest: "xmuster.ch"))
        let www = AboutMeFacts(details: [.website: "www.alexmuster.ch"])
        XCTAssertNil(match("see www.", www))
        XCTAssertNil(match("see www.al", www))
        XCTAssertEqual(match("see www.ale", www), AboutMeMatch(kind: .website, rest: "xmuster.ch"))
    }

    func testFrenchNomIsTheFamilyNameAndItalianNomeTheFirstName() {
        assertCues([("Nom : ", .lastName, "Muster"), ("Nome: ", .firstName, "Alex"), ("Nombre: ", .fullName, "Alex Muster")])
        XCTAssertNil(match("Abito in "), "a country or a city follows, not the street")
    }
}
