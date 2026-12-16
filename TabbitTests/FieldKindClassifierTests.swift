import ApplicationServices
import XCTest
@testable import Tabbit

/// What a form field asks for, from its own hints. Every people-facing label is checked as a placeholder and as the
/// visible label; every id as the identifier and as the DOM id.
final class FieldKindClassifierTests: XCTestCase {
    private func assertHuman(_ table: [(String, FieldPurpose)], file: StaticString = #filePath, line: UInt = #line) {
        for (text, expected) in table {
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: text)), expected,
                           "placeholder \"\(text)\"", file: file, line: line)
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(label: text)), expected,
                           "label \"\(text)\"", file: file, line: line)
        }
    }

    private func assertHuman(_ table: [(String, FieldKind)], file: StaticString = #filePath, line: UInt = #line) {
        assertHuman(table.map { ($0.0, FieldPurpose.asks($0.1)) }, file: file, line: line)
    }

    private func assertNotAsking(_ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in texts {
            for hints in [FieldHints(placeholder: text), FieldHints(label: text)] {
                if case .asks(let kind) = FieldKindClassifier.classify(hints) {
                    XCTFail("\"\(text)\" was taken as \(kind)", file: file, line: line)
                }
            }
        }
    }

    func testEnglishLabels() {
        assertHuman([
            ("Email", .email), ("E-mail address", .email), ("Phone number", .phone), ("Mobile", .phone),
            ("Street address", .street), ("Address", .street), ("ZIP code", .postalCode), ("Postcode", .postalCode),
            ("City", .city), ("Town", .city), ("Country", .country), ("Company", .company), ("Company name", .company),
            ("Organization", .company), ("Job title", .jobTitle), ("Website", .website), ("First name", .firstName),
            ("Last name", .lastName), ("Surname", .lastName), ("Full name", .fullName), ("Name", .fullName),
            ("Your name", .fullName), ("First and last name", .fullName), ("Full address", .address),
            ("Email address *", .email), ("Please enter your email", .email), ("Name (required)", .fullName),
        ])
    }

    func testGermanLabels() {
        assertHuman([
            ("E-Mail-Adresse", .email), ("Telefonnummer", .phone), ("Handy", .phone), ("Natel", .phone),
            ("Strasse und Hausnummer", .street), ("Straße", .street), ("PLZ", .postalCode),
            ("Postleitzahl", .postalCode), ("Ort", .city), ("Wohnort", .city), ("Land", .country),
            ("Firma", .company), ("Vorname", .firstName), ("Nachname", .lastName), ("Vor- und Nachname", .fullName),
            ("Berufsbezeichnung", .jobTitle), ("Webseite", .website), ("Ihre E-Mail", .email),
        ])
    }

    func testFrenchLabels() {
        assertHuman([
            ("Adresse e-mail", .email), ("Courriel", .email), ("Téléphone", .phone), ("Portable", .phone),
            ("Adresse", .street), ("Rue", .street), ("Code postal", .postalCode), ("NPA", .postalCode),
            ("Ville", .city), ("Localité", .city), ("Pays", .country), ("Entreprise", .company),
            ("Société", .company), ("Prénom", .firstName), ("Nom", .lastName), ("Nom de famille", .lastName),
            ("Nom complet", .fullName), ("Site web", .website), ("Fonction", .jobTitle), ("Votre nom", .lastName),
        ])
    }

    func testItalianLabels() {
        assertHuman([
            ("Indirizzo email", .email), ("Telefono", .phone), ("Cellulare", .phone), ("Indirizzo", .street),
            ("CAP", .postalCode), ("Città", .city), ("Paese", .country), ("Azienda", .company),
            ("Nome", .firstName), ("Cognome", .lastName), ("Nome e cognome", .fullName), ("Sito web", .website),
            ("Professione", .jobTitle),
        ])
    }

    func testSpanishLabels() {
        assertHuman([
            ("Correo electrónico", .email), ("Teléfono", .phone), ("Móvil", .phone), ("Dirección", .street),
            ("Código postal", .postalCode), ("Ciudad", .city), ("País", .country), ("Empresa", .company),
            ("Nombre", .fullName), ("Apellidos", .lastName), ("Nombre completo", .fullName), ("Sitio web", .website),
            ("Cargo", .jobTitle),
        ])
    }

    func testIdPatterns() {
        let table: [(String, FieldKind)] = [
            ("billing_email", .email), ("input-email", .email), ("your-email", .email), ("txtPhone", .phone),
            ("tel", .phone), ("zip", .postalCode), ("postcode", .postalCode), ("postal-code", .postalCode),
            ("given-name", .firstName), ("family-name", .lastName), ("fname", .firstName), ("lname", .lastName),
            ("first_name", .firstName), ("firstName", .firstName), ("organization", .company), ("org", .company),
            ("company", .company), ("jobtitle", .jobTitle), ("address-line1", .street),
            ("billing_address_1", .street), ("street-address", .street), ("address-level2", .city),
            ("country", .country), ("city", .city), ("url", .website), ("your-name", .fullName),
            ("useremail", .email), ("custphone", .phone), ("emailAddr", .email),
        ]
        for (id, kind) in table {
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: id)), .asks(kind), "identifier \(id)")
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(domIdentifier: id)), .asks(kind), "DOM id \(id)")
        }
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(domClasses: ["wpcf7-form-control", "wpcf7-text",
                                                                            "wpcf7-validates-as-email"])), .asks(.email))
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(domClasses: ["form-control", "input-phone"])), .asks(.phone))
    }

    func testShortKeysOnlyMatchWholeWords() {
        for id in ["telescope", "organic", "zipper", "capacity", "porter", "nominee", "jobs2"] {
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: id)), .unknown, id)
        }
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "countrycode")), .unknown,
                       "a glued disqualifier stops the glued key")
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "companyid")), .unknown)
    }

    func testValueShapedPlaceholders() {
        assertHuman([
            ("you@example.com", .asks(.email)), ("+41 79 123 45 67", .asks(.phone)), ("https://", .asks(.website)),
            ("www.example.com", .asks(.website)), ("e.g. you@company.com", .asks(.email)),
            ("079 123 45 67", .asks(.phone)),
            ("8001", .unknown), ("John Smith", .unknown), ("e.g. Zürich", .unknown), ("31.12.1990", .unknown),
            ("1990-12-31", .unknown),
        ])
    }

    func testPeopleFacingHintsWinOverIds() {
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "field_7", placeholder: "Email")), .asks(.email))
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "billing_email", label: "City")), .asks(.city))
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Type here", domIdentifier: "phone")),
                       .asks(.phone), "a people-facing text that says nothing leaves it to the ids")
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Write a message", domIdentifier: "phone")),
                       .unknown, "one that says the field is for writing does not")
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "email", domIdentifier: "phone")), .unknown,
                       "ids that disagree say nothing")
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Email", title: "Email", label: "E-Mail")),
                       .asks(.email), "agreeing texts")
    }

    func testAmbiguousHintsGiveNothing() {
        assertHuman([("PLZ / Ort", .unknown), ("Company address", .unknown), ("Company phone", .unknown),
                     ("Company email", .unknown), ("City or postcode", .unknown)])
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "City", title: "Country")), .unknown)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "city", placeholder: "Search or ask")), .notMine)
    }

    func testEmailOrPhoneIsTheEmail() {
        assertHuman([("Email or phone", .asks(.email)), ("E-Mail oder Telefon", .asks(.email))])
    }

    func testSomeoneElsesFieldsAreNotMine() {
        assertHuman([
            "Recipient", "Recipient's email", "To", "To:", "Cc", "An", "Empfänger", "E-Mail des Empfängers",
            "Destinataire", "Destinatario", "Friend's email", "Referee name", "Emergency contact phone",
            "Notfallkontakt", "Contact person", "Ansprechpartner", "Personne de contact", "Partner's name",
            "Child's first name", "Additional phone", "Invite by email",
        ].map { ($0, FieldPurpose.notMine) })
        for id in ["recipient_email", "recipientEmail", "friend-email", "emergency_phone", "search-box"] {
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: id)), .notMine, id)
        }
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "to", placeholder: "Email")), .asks(.email),
                       "only a people-facing \"To\" is a mail header")
    }

    func testAnotherPersonsNumberedFieldsGiveNothing() {
        assertNotAsking(["Guest 2 first name", "Teilnehmer 3 E-Mail", "Traveller 2 email", "Person 4 phone"])
        assertHuman([("Traveller 1 first name", FieldKind.firstName)])
    }

    func testUsernamesAndPaymentFieldsAreNotNames() {
        assertNotAsking(["Username", "user_name", "Benutzername", "Nom d’utilisateur", "Display name", "Nickname",
                         "Name on card", "Cardholder name", "Karteninhaber", "IBAN"])
        for id in ["user_name", "username", "login-name", "cc-name"] {
            if case .asks(let kind) = FieldKindClassifier.classify(FieldHints(identifier: id)) {
                XCTFail("\(id) was taken as \(kind)")
            }
        }
    }

    func testOtherNamesAreNotTheUsersName() {
        assertHuman([("Project name", .unknown), ("File name", .unknown), ("Event name", .unknown),
                     ("Team name", .unknown), ("Name of your pet", .unknown)])
    }

    func testSearchAndSecureFieldsAreNotMine() {
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(subrole: kAXSearchFieldSubrole, placeholder: "Email")),
                       .notMine)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(subrole: kAXSecureTextFieldSubrole, placeholder: "Email")),
                       .notMine)
        assertHuman(["Search", "Suche", "Rechercher", "Cerca", "Buscar", "Search contacts by email"]
            .map { ($0, FieldPurpose.notMine) })
    }

    func testDisqualifiedHints() {
        assertNotAsking(["Address line 2", "Adresszusatz", "Fax", "Phone extension", "Country code", "Email subject",
                         "Company size", "Place of birth", "Geburtsort", "IP address", "Street number",
                         "Country of birth", "Website of your LinkedIn profile", "Job description"])
        assertHuman([("Hausnummer", FieldPurpose.unknown)])
        for id in ["address_2", "address-line2", "billing_address_2", "phone_ext"] {
            if case .asks(let kind) = FieldKindClassifier.classify(FieldHints(identifier: id)) {
                XCTFail("\(id) was taken as \(kind)")
            }
        }
    }

    func testOrdinaryFieldsAreUnknown() {
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints()), .unknown)
        assertHuman([("Message", .unknown), ("Write a reply…", .unknown), ("Subject", .unknown),
                     ("Type a message", .unknown), ("Comment", .unknown)])
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "composer")), .unknown)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(roleDescription: "email text field")), .unknown,
                       "the role description is not used")
    }

    // MARK: Free text is no form field

    func testDescriptionsQuestionsAndNotesDoNotAsk() {
        assertNotAsking([
            "Tell us about your company", "Company description", "Why do you want this job?",
            "Describe your experience with our mobile app", "Describe what your company does",
            "Why do you want to work at our company?", "Tell us about your job", "Notes from the phone call",
            "Beschreibung Ihrer Firma", "Warum möchten Sie bei uns arbeiten?", "Décrivez votre entreprise",
            "Descrizione dell'azienda", "Descripción de la empresa", "Phone call notes",
        ])
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Tell us about your company",
                                                               domIdentifier: "company")), .unknown,
                       "a writing prompt is not overruled by an id")
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "company_description")), .unknown)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Write a comment",
                                                               domClasses: ["comment-box", "hide-on-mobile"])), .unknown)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(description: "Message Body",
                                                               domClasses: ["editable", "mail-editor"])), .unknown)
    }

    func testASentenceIsNoLabelButAShortQuestionIs() {
        assertNotAsking(["Where can we reach you by phone", "Your company in a few short words",
                         "The city you would most like to visit"])
        assertHuman([("What's your email address?", .email), ("What is your phone number?", .phone),
                     ("Your email (required)", .email), ("E-Mail oder Telefon", .email)])
    }

    func testLayoutClassesSayNothing() {
        for classes in [["grid-cell", "cell-input"], ["composer", "hidden-mobile"], ["ag-cell-inline-editing"],
                        ["editable", "mail-editor"], ["col-md-6", "show-mobile"]] {
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(domClasses: classes)), .unknown, "\(classes)")
        }
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(domClasses: ["wpcf7-form-control", "wpcf7-validates-as-email"])),
                       .asks(.email), "a form control's class still counts")
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(domClasses: ["form-control", "input-phone"])), .asks(.phone))
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(identifier: "mobile-number")), .asks(.phone),
                       "ids are not class names")
    }

    func testTextAreasAreFreeText() {
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Company", isTextArea: true)), .unknown)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Address", isTextArea: true)), .unknown)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(domIdentifier: "email", isTextArea: true)), .unknown)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Search", isTextArea: true)), .notMine)
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Company")), .asks(.company))
    }

    // MARK: Someone else, or ambiguous

    func testGuestsClientsAndColleaguesAreSomeoneElse() {
        assertNotAsking(["Customer name", "Guest email", "Colleague's email", "Attendee email", "Client name",
                         "Participant phone", "Teammate's email", "Kunde E-Mail", "Gast Vorname", "Patient name",
                         "Student email", "Employee email", "Company contact name", "Contact name"])
        assertHuman([("Contact email", .email), ("Contact phone", .phone), ("Company name", .company)])
    }

    func testALoneNameNeedsAWebPageOutsideGermanSites() {
        for hints in [FieldHints(placeholder: "Name"), FieldHints(label: "Name *"), FieldHints(identifier: "name"),
                      FieldHints(placeholder: "Nombre")] {
            XCTAssertEqual(FieldKindClassifier.classify(hints, allowsBareName: false), .unknown, "\(hints)")
            XCTAssertEqual(FieldKindClassifier.classify(hints, allowsBareName: true), .asks(.fullName), "\(hints)")
        }
        for text in ["Your name", "Full name", "Ihr Name", "Vor- und Nachname"] {
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: text), allowsBareName: false),
                           .asks(.fullName), text)
        }
        XCTAssertFalse(FieldKindClassifier.allowsBareName(browserHost: nil), "an app's \"Name\" names a list or a tag")
        XCTAssertTrue(FieldKindClassifier.allowsBareName(browserHost: "shop.example.com"))
        XCTAssertTrue(FieldKindClassifier.allowsBareName(browserHost: "example.co.uk"))
        for host in ["shop.example.de", "www.example.ch", "example.at", "Example.LI"] {
            XCTAssertFalse(FieldKindClassifier.allowsBareName(browserHost: host), "\(host): Name is the surname there")
        }
    }

    /// Polite placeholders in the five languages still ask for the detail (re-check R1).
    func testPolitePlaceholdersStillAsk() {
        assertHuman([
            ("Geben Sie hier Ihre E-Mail-Adresse ein", .email), ("Bitte geben Sie Ihre Telefonnummer ein", .phone),
            ("Veuillez entrer votre adresse e-mail", .email), ("Saisissez votre numéro de téléphone", .phone),
            ("Inserisci qui la tua email", .email), ("Ingrese aquí su correo por favor", .email),
            ("Type your email", .email),
        ])
    }

    /// A mail account's server field is not the user's email (re-check R2).
    func testMailServerFieldsAreNotTheEmail() {
        assertNotAsking(["Incoming Mail Server", "Mail server", "SMTP server", "Serveur de courrier entrant",
                         "Posteingangsserver"])
    }

    /// In an app (no web page), a lone French "Nom" or Italian "Nome" names a list or a tag, like a lone "Name"
    /// (re-check R3). With "votre"/"tuo" it is the user's.
    func testLoneWeakNameKeysNeedAPageOrYour() {
        for text in ["Nom", "Nome"] {
            XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: text), allowsBareName: false), .unknown,
                           text)
        }
        XCTAssertEqual(FieldKindClassifier.classify(FieldHints(placeholder: "Votre nom"), allowsBareName: false),
                       .asks(.lastName))
    }
}
