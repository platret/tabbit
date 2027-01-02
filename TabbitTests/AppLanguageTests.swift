import SwiftUI
import XCTest
@testable import Tabbit

final class AppLanguageTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "AppLanguage-\(UUID().uuidString)")!
    }

    @MainActor
    func testTheAppIsEnglishUntilAnotherLanguageIsPicked() {
        let defaults = makeDefaults()
        defaults.set(["de-CH", "fr"], forKey: "AppleLanguages")
        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.appLanguage, .english, "whatever language the Mac uses")

        preferences.appLanguage = .german
        XCTAssertEqual(Preferences(defaults: defaults).appLanguage, .german, "the choice is kept")

        defaults.set("xx", forKey: AppTexts.languageKey)
        XCTAssertEqual(Preferences(defaults: defaults).appLanguage, .english, "an unknown language falls back")
    }

    @MainActor
    func testPreferencesOfATestNeverChangeTheLanguageOfTheApp() {
        let before = AppTexts.shared.language
        Preferences(defaults: makeDefaults()).appLanguage = before == .german ? .french : .german
        XCTAssertEqual(AppTexts.shared.language, before)
    }

    @MainActor
    func testTheTourPicksTheLanguageAndStartsThePracticeOver() {
        let preferences = Preferences(defaults: makeDefaults())
        let model = OnboardingModel.forApp(preferences: preferences)
        XCTAssertEqual(model.appLanguage, .english)
        model.appLanguage = .italian
        XCTAssertEqual(preferences.appLanguage, .italian)
        XCTAssertEqual(model.script.committed, model.script.openingText)
    }

    func testATextComesInThePickedLanguageAndChangesRightAway() {
        let texts = AppTexts(language: .english)
        XCTAssertEqual(texts.text("Cancel"), "Cancel")
        texts.language = .german
        XCTAssertEqual(texts.text("Cancel"), "Abbrechen")
        texts.language = .french
        XCTAssertEqual(texts.text("Cancel"), "Annuler")
        texts.language = .english
        XCTAssertEqual(texts.text("Cancel"), "Cancel")
    }

    func testAMissingTranslationStaysEnglishWithItsValues() {
        XCTAssertEqual(AppTexts(language: .spanish).text("Nobody translated \(3) of these \("words")"), "Nobody translated 3 of these words")
    }

    func testValuesGoWhereTheSentenceWantsThem() {
        let text: AppText = "Change \("recieve") to \("receive")"
        XCTAssertEqual(text.key, "Change %@ to %@")
        XCTAssertEqual(text.filled("%@ durch %@ ersetzen"), "recieve durch receive ersetzen")
        XCTAssertEqual(text.filled("%2$@ statt %1$@"), "receive statt recieve")
        let percent: AppText = "\("50 %@ off") today"
        XCTAssertEqual(percent.filled("heute %@"), "heute 50 %@ off", "a value is never filled in again")
    }

    func testTheNameOfTheAppIsPartOfTheSentence() {
        let text: AppText = "Quit \(Brand.name)"
        XCTAssertEqual(text.key, "Quit Tabbit")
        XCTAssertEqual(text.values, [])
    }

    func testEveryLanguageHasTheSameTextsWithTheSameValues() {
        let keys = Set(AppTexts.translations(for: .german).keys)
        XCTAssertGreaterThan(keys.count, 800)
        for language in AppLanguage.allCases where language != .english {
            let table = AppTexts.translations(for: language)
            XCTAssertEqual(Set(table.keys).symmetricDifference(keys), [], language.rawValue)
            for (key, translation) in table {
                XCTAssertFalse(translation.isEmpty, "\(language.rawValue): \(key)")
                let values = translation.matches(of: /%(?:\d\$)?@/).count
                XCTAssertEqual(values, key.components(separatedBy: "%@").count - 1, "\(language.rawValue): \(key)")
            }
        }
        XCTAssertEqual(AppTexts.translations(for: .english), [:])
    }

    @MainActor
    func testAnOpenWindowTakesItsNameAlongToTheNewLanguage() async {
        let before = AppTexts.shared.language
        defer { AppTexts.shared.language = before }
        AppTexts.shared.language = .english
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        HostedWindow.keepTitle("\(Brand.name) Settings", on: window)
        XCTAssertEqual(window.title, "Tabbit Settings")
        for (language, title) in [(AppLanguage.german, "Tabbit-Einstellungen"), (.french, "Réglages de Tabbit"), (.english, "Tabbit Settings")] {
            AppTexts.shared.language = language
            for _ in 0..<50 where window.title != title { await Task.yield() }
            XCTAssertEqual(window.title, title)
        }
    }

    /// Swiss spelling everywhere, the one line about it aside.
    func testGermanIsWrittenWithoutSharpS() {
        for (key, translation) in AppTexts.translations(for: .german) where !key.contains("ß") {
            XCTAssertFalse(translation.contains("ß"), translation)
        }
    }

    /// The practice line has one row, so a translation must not be wider than it.
    func testThePracticeLineFitsInEveryLanguage() throws {
        for language in AppLanguage.allCases {
            let texts = AppTexts(language: language)
            let line = texts.text("Thanks for the notes! I’ll send the") + texts.text(" final draft by Friday.")
            let width = (line as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 19)]).width
            XCTAssertLessThanOrEqual(width, PlaygroundScript.lineWidth, language.rawValue)
            let wrong = texts.text("recieve"), right = texts.text("receive")
            XCTAssertNotEqual(wrong, right, language.rawValue)
        }
    }
}

/// Every settings page in a language, with TEST_RUNNER_TABBIT_PAGES_RENDER=/some/folder. Add
/// TEST_RUNNER_TABBIT_RENDER_LANGUAGE=de for German; it works for the pictures of the tour too.
@MainActor
final class AppLanguageRenderTests: XCTestCase {
    /// The language asked for, for the length of one test.
    static func useAskedLanguage(in test: XCTestCase) {
        guard let language = ProcessInfo.processInfo.environment["TABBIT_RENDER_LANGUAGE"].flatMap(AppLanguage.init) else { return }
        let before = AppTexts.shared.language
        AppTexts.shared.language = language
        test.addTeardownBlock { AppTexts.shared.language = before }
    }

    func testWritesEverySettingsPageWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_PAGES_RENDER"] else {
            throw XCTSkip("set TABBIT_PAGES_RENDER=/some/folder to write pictures of the settings pages")
        }
        Self.useAskedLanguage(in: self)
        let navigator = SettingsNavigator()
        let size = CGSize(width: 920, height: 1900)
        for page in SettingsPage.allCases where page != .statistics {
            navigator.go(to: page)
            let view = SettingsRootView(navigator: navigator).frame(width: size.width, height: size.height)
            let data = try XCTUnwrap(SettingsShortcutsRenderTests.png(of: view, size: size, appearance: .aqua))
            try data.write(to: URL(fileURLWithPath: folder)
                .appendingPathComponent("\(AppTexts.shared.language.rawValue)-\(page.rawValue).png"))
        }
    }
}
