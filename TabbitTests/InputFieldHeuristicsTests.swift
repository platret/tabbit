import ApplicationServices
import XCTest
@testable import Tabbit

final class InputFieldHeuristicsTests: XCTestCase {
    // MARK: Secure fields

    func testSecureSubroleIsSecure() {
        XCTAssertTrue(SecureFieldDetector.isSecure(.init(subrole: kAXSecureTextFieldSubrole)))
    }

    func testPasswordHintsInManyLanguagesAndShapes() {
        let hints = [
            "Password", "Enter your password", "new-password", "currentPassword", "user_password_field",
            "Passwort", "Kennwort eingeben", "Mot de passe", "Contraseña", "contrasena", "Wachtwoord", "Senha",
            "Passcode", "one-time-code", "One Time Code", "otp", "otp-input", "Verification code",
            "verificationCode", "cc-number", "Card number", "cardNumber", "CVC", "cvv", "Security code",
            "cc-csc", "2FA code", "secure text field", "Code de vérification", "Bestätigungscode", "PIN",
            "novasenha", "minhaSenhaAtual", "onetimecode", "oneTimeCode",
            "Passphrase", "Recovery phrase", "Einmalcode", "TAN-Nummer", "mtan", "mTAN-Code", "SMS-TAN", "Codice di verifica",
            "Sicherheitscode", "Kartennummer", "Kreditkartennummer", "Kartenprüfnummer", "Code de sécurité",
            "Numéro de carte", "Codice di sicurezza", "Numero della carta", "Código de seguridad", "Número de tarjeta",
            "Número do cartão", "Kaartnummer",
        ]
        for hint in hints {
            XCTAssertTrue(SecureFieldDetector.containsSensitiveHint(hint), hint)
        }
    }

    func testOrdinaryFieldsAreNotSecure() {
        let ordinary = [
            "Message", "Search", "Subject", "To:", "Write a reply…", "composer", "hotpink", "footprint",
            "spinner", "Type a message", "Notes", "address-line1", "username", "email",
            "Message Hansen, Hanna", "Wir müssen handeln", "Message Simone Time",
            "Message Tan", "Kundennummer", "Karte auswählen", "Carte de visite", "Code postal", "Numéro de téléphone",
            "Parola chiave", "Kreditkarte oder Rechnung?",
        ]
        for text in ordinary {
            XCTAssertFalse(SecureFieldDetector.containsSensitiveHint(text), text)
        }
        let signals = SecureFieldDetector.Signals(
            subrole: nil, roleDescription: "text field", identifier: "composer", placeholder: "Message #general",
            title: nil, description: "Message", domIdentifier: "msg-input", domClasses: ["ql-editor", "textbox"])
        XCTAssertFalse(SecureFieldDetector.isSecure(signals))
    }

    func testTheLabelDoesNotChangeTheSecureCheck() {
        // The label is read later and only for About me; the secure check keeps the texts it always had.
        XCTAssertFalse(SecureFieldDetector.isSecure(.init(label: "Password")))
        XCTAssertTrue(SecureFieldDetector.isSecure(.init(placeholder: "Password", label: "Email")))
        let hints = FieldHints(identifier: "composer", placeholder: "Message", label: "Card number")
        XCTAssertEqual(hints.texts, ["composer", "Message"])
        XCTAssertFalse(SecureFieldDetector.isSecure(hints))
    }

    func testDOMSignalsAreChecked() {
        XCTAssertTrue(SecureFieldDetector.isSecure(.init(domIdentifier: "login-pass", domClasses: ["input", "otp-box"])))
        XCTAssertTrue(SecureFieldDetector.isSecure(.init(domIdentifier: "ccNumber")))
    }

    func testNormalizedWordsSplitsCamelCaseAndSeparators() {
        XCTAssertEqual(SecureFieldDetector.normalizedWords("oneTimeCode"), ["one", "time", "code"])
        XCTAssertEqual(SecureFieldDetector.normalizedWords("cc-number_Field"), ["cc", "number", "field"])
        XCTAssertEqual(SecureFieldDetector.normalizedWords("Contraseña"), ["contrasena"])
    }

    // MARK: Editability

    func testTextRolesAreEditable() {
        for role in [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole] {
            XCTAssertTrue(isEditable(role: role), role)
        }
        XCTAssertTrue(isEditable(role: kAXTextFieldRole, subrole: kAXSearchFieldSubrole))
    }

    func testContentEditableIsEditable() {
        XCTAssertTrue(isEditable(role: kAXGroupRole, editableAncestor: true))
        XCTAssertTrue(isEditable(role: "AXWebArea", editableAncestor: true))
        XCTAssertFalse(isEditable(role: "AXWebArea", hasRange: true, settable: true))
    }

    func testSettableValueNeedsASelectionAndATextRole() {
        XCTAssertTrue(isEditable(role: "AXUnknown", hasRange: true, settable: true))
        XCTAssertFalse(isEditable(role: "AXUnknown", hasRange: false, settable: true))
        XCTAssertFalse(isEditable(role: kAXSliderRole, hasRange: true, settable: true))
        XCTAssertFalse(isEditable(role: kAXStaticTextRole, hasRange: true, settable: false))
    }

    func testSettableCheckIsSkippedForKnownTextRoles() {
        var asked = false
        _ = FieldEditability.isEditable(
            role: kAXTextAreaRole, subrole: nil, hasEditableAncestor: false, hasSelectedRange: true,
            isValueSettable: { asked = true; return true })
        XCTAssertFalse(asked)
    }

    private func isEditable(
        role: String?, subrole: String? = nil, editableAncestor: Bool = false, hasRange: Bool = false,
        settable: Bool = false
    ) -> Bool {
        FieldEditability.isEditable(
            role: role, subrole: subrole, hasEditableAncestor: editableAncestor, hasSelectedRange: hasRange,
            isValueSettable: { settable })
    }

    // MARK: Font size

    func testFontSizeFromAttributedString() {
        let font: [String: Any] = ["AXFontName": "Helvetica", "AXFontSize": NSNumber(value: 14)]
        let text = NSAttributedString(string: "a", attributes: [NSAttributedString.Key("AXFont"): font])
        XCTAssertEqual(AXFocusReader.fontSize(in: text), 14)
    }

    func testFontSizeRejectsMissingAndAbsurdValues() {
        XCTAssertNil(AXFocusReader.fontSize(in: nil))
        XCTAssertNil(AXFocusReader.fontSize(in: NSAttributedString(string: "a")))
        let huge: [String: Any] = ["AXFontSize": NSNumber(value: 4000)]
        XCTAssertNil(AXFocusReader.fontSize(in: NSAttributedString(
            string: "a", attributes: [NSAttributedString.Key("AXFont"): huge])))
    }

    // MARK: Apps and hosts

    func testHostOfWebPages() {
        XCTAssertEqual(AppCatalog.host(of: URL(string: "https://Mail.Google.com/mail/u/0/#inbox")!), "mail.google.com")
        XCTAssertEqual(AppCatalog.host(of: URL(string: "http://localhost:3000/x")!), "localhost")
        XCTAssertNil(AppCatalog.host(of: URL(string: "file:///Users/me/a.html")!))
        XCTAssertNil(AppCatalog.host(of: URL(string: "about:blank")!))
    }

    func testBrowserFamilies() throws {
        XCTAssertTrue(AppCatalog.isBrowser("com.apple.Safari"))
        XCTAssertTrue(AppCatalog.isBrowser("company.thebrowser.Browser"))
        XCTAssertFalse(AppCatalog.isBrowser("com.apple.TextEdit"))
        XCTAssertEqual(AppCatalog.family(bundleID: "com.google.Chrome", bundleURL: nil), .chromiumBrowser)
        XCTAssertEqual(AppCatalog.family(bundleID: "com.apple.Safari", bundleURL: nil), .native)
    }

    func testElectronIsDetectedFromItsFramework() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("InputTests-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        XCTAssertEqual(AppCatalog.family(bundleID: "com.example.chat", bundleURL: app), .native)
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"),
            withIntermediateDirectories: true)
        XCTAssertEqual(AppCatalog.family(bundleID: "com.example.chat", bundleURL: app), .electron)
    }

    /// The new Microsoft Teams hosts Edge WebView2 and Spotify-style apps the Chromium Embedded Framework:
    /// both draw their fields with Chromium, so they are handled like Electron.
    func testOtherEmbeddedChromiumIsDetectedFromItsFramework() throws {
        for framework in ["MSWebView2.framework", "Chromium Embedded Framework.framework"] {
            let app = FileManager.default.temporaryDirectory.appendingPathComponent("InputTests-\(UUID().uuidString).app")
            defer { try? FileManager.default.removeItem(at: app) }
            XCTAssertEqual(AppCatalog.family(bundleID: "com.example.webview", bundleURL: app), .native)
            try FileManager.default.createDirectory(
                at: app.appendingPathComponent("Contents/Frameworks/\(framework)"), withIntermediateDirectories: true)
            XCTAssertEqual(AppCatalog.family(bundleID: "com.example.webview", bundleURL: app), .electron, framework)
        }
    }
}
