import XCTest
@testable import Tabbit

@MainActor
final class PreferencesTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "PreferencesTests-\(UUID().uuidString)")!
    }

    func testDefaultsAndBlocklist() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.suggestionLength, 4)
        XCTAssertTrue(prefs.isBlocked(bundleID: "com.apple.Terminal"))
        prefs.blockedSites = ["google.com"]
        XCTAssertTrue(prefs.isBlocked(host: "mail.google.com"))
        XCTAssertFalse(prefs.isBlocked(host: "notgoogle.com"))
        prefs.pausedUntil = Date().addingTimeInterval(60)
        XCTAssertFalse(prefs.isActive)
    }

    func testASavedSuggestionLengthOutlivesTheNewDefault() {
        let defaults = makeDefaults()
        defaults.set(6, forKey: "suggestionLength")
        XCTAssertEqual(Preferences(defaults: defaults).suggestionLength, 6, "a length the user chose under the old default stays")
    }

    func testPhraseLearningIsOffByDefaultAndPersists() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        XCTAssertFalse(prefs.learnPhrases, "people who never chose it are not opted in")
        XCTAssertEqual(prefs.learnedPhrases, [])
        XCTAssertTrue(prefs.learnVocabulary)

        prefs.learnPhrases = true
        prefs.learnedPhrases = ["Thanks for the quick reply.", "Sounds good to me"]
        let reloaded = Preferences(defaults: defaults)
        XCTAssertTrue(reloaded.learnPhrases)
        XCTAssertEqual(reloaded.learnedPhrases, ["Thanks for the quick reply.", "Sounds good to me"])
        XCTAssertEqual(defaults.object(forKey: "learnPhrases") as? Bool, true, "stored under a stable key")
        XCTAssertNotNil(defaults.data(forKey: "learnedPhrases"))
    }

    func testKeyboardKeysPersistAndReset() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.acceptWordKey, .tab)
        XCTAssertEqual(prefs.acceptAllKey, .grave)
        XCTAssertEqual(prefs.undoKey, .escape)
        XCTAssertEqual(KeyCombo.escape, KeyCombo(keyCode: 53, modifiers: 0))

        let f5 = KeyCombo(keyCode: 96, modifiers: 0)
        prefs.undoKey = f5
        XCTAssertEqual(Preferences(defaults: defaults).undoKey, f5, "the undo key is stored")

        prefs.acceptWordKey = .grave
        prefs.resetKeyboard()
        XCTAssertEqual(prefs.acceptWordKey, .tab)
        XCTAssertEqual(prefs.undoKey, .escape, "Restore Defaults covers the undo key")
        XCTAssertEqual(Preferences(defaults: defaults).undoKey, .escape)
    }

    func testTabbitKeysStayDistinct() {
        let keys = AcceptKeys(word: .tab, all: .grave)
        XCTAssertEqual(keys.undo, .escape)
        XCTAssertEqual(keys.assigning(.tab, to: .undo), AcceptKeys(word: .escape, all: .grave, undo: .tab),
                       "taking the accept key swaps it with the undo key")
        XCTAssertEqual(keys.assigning(.escape, to: .all), AcceptKeys(word: .tab, all: .escape, undo: .grave))
        let f5 = KeyCombo(keyCode: 96, modifiers: 0)
        XCTAssertEqual(keys.assigning(f5, to: .undo), AcceptKeys(word: .tab, all: .grave, undo: f5))
        XCTAssertEqual(keys[.undo], .escape)
    }

    func testTranslateLanguageIsRemembered() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        XCTAssertNil(prefs.translateLanguage, "nothing until the first translation")

        prefs.translateLanguage = .italian
        XCTAssertEqual(Preferences(defaults: defaults).translateLanguage, .italian)
        XCTAssertEqual(defaults.string(forKey: "translateLanguage"), "it")

        prefs.resetKeyboard()
        XCTAssertEqual(prefs.translateLanguage, .italian, "Restore Defaults on the Keyboard page leaves it alone")

        let unknown = makeDefaults()
        unknown.set("xx", forKey: "translateLanguage")
        XCTAssertNil(Preferences(defaults: unknown).translateLanguage)
    }

    func testArrowAcceptsAreOnByDefaultPersistAndReset() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        XCTAssertTrue(prefs.acceptWithArrowKeys)

        prefs.acceptWithArrowKeys = false
        XCTAssertFalse(Preferences(defaults: defaults).acceptWithArrowKeys)
        XCTAssertEqual(defaults.object(forKey: "acceptWithArrowKeys") as? Bool, false)

        prefs.resetKeyboard()
        XCTAssertTrue(prefs.acceptWithArrowKeys, "Restore Defaults turns the arrow accepts back on")
        XCTAssertTrue(Preferences(defaults: defaults).acceptWithArrowKeys)
    }
}

@MainActor
final class PreferencesUserNameTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "PreferencesUserNameTests-\(UUID().uuidString)")!
    }

    func testUserNameDefaultsToEmpty() {
        let prefs = Preferences(defaults: makeDefaults())
        XCTAssertEqual(prefs.userName, "")
        XCTAssertEqual(prefs.firstName, "")
    }

    func testUserNameIsTrimmedCappedAndPersisted() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.userName = "  Maya \n Rossi  "
        XCTAssertEqual(prefs.userName, "Maya Rossi", "trimmed, inner whitespace collapsed")
        XCTAssertEqual(prefs.firstName, "Maya")
        XCTAssertEqual(defaults.string(forKey: "userName"), "Maya Rossi")
        XCTAssertEqual(Preferences(defaults: defaults).userName, "Maya Rossi", "survives a relaunch")

        prefs.userName = String(repeating: "a", count: 60)
        XCTAssertEqual(prefs.userName.count, UserName.maxLength)

        prefs.userName = "   "
        XCTAssertEqual(prefs.userName, "", "clearing is allowed")
        XCTAssertEqual(Preferences(defaults: defaults).userName, "")
    }

    func testAStoredNameIsNormalizedOnLoad() {
        let defaults = makeDefaults()
        defaults.set("  Sam\n", forKey: "userName")
        XCTAssertEqual(Preferences(defaults: defaults).userName, "Sam")
    }

    func testResettingTheKeyboardKeepsTheName() {
        let prefs = Preferences(defaults: makeDefaults())
        prefs.userName = "Maya"
        prefs.acceptWordKey = .grave
        prefs.resetKeyboard()
        XCTAssertEqual(prefs.userName, "Maya")
    }
}
