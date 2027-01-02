import KeyboardShortcuts
import XCTest
@testable import Tabbit

@MainActor
final class SettingsFileTests: XCTestCase {
    private var suites: [String] = []
    private var stored: [String: KeyboardShortcuts.Shortcut] = [:]

    override func tearDown() async throws { suites.forEach { UserDefaults().removePersistentDomain(forName: $0) } }

    private func makePreferences() -> Preferences {
        let suite = "SettingsFileTests-\(UUID().uuidString)"
        suites.append(suite)
        return Preferences(defaults: UserDefaults(suiteName: suite)!)
    }

    private var hotkeys: SettingsFile.Hotkeys {
        .init(get: { self.stored[$0.rawValue] }, set: { self.stored[$1.rawValue] = $0 })
    }

    private func file(_ settings: String, app: String = "Tabbit", format: Int = 1) throws -> SettingsFile {
        try SettingsFile(data: Data(#"{"app":"\#(app)","format":\#(format),"settings":\#(settings)}"#.utf8))
    }

    func testEverythingComesBackOnAnotherMac() throws {
        let old = makePreferences()
        old.suggestionLength = 3
        old.useClipboardContext = true
        old.suggestionStyle = .alwaysBubble
        old.translateLanguage = .french
        old.learnedWords = ["Tabbit"]
        old.learnedPhrases = ["See you on Monday"]
        old.userName = "Maya Rossi"
        old.setAboutMe("maya@example.com", for: .email)
        old.blockedApps = []
        old.blockedSites = ["example.com"]
        old.setWritingStyle(.short, for: BlockedApp(bundleID: "com.apple.Notes", name: "Notes"))
        old.addWritingStyleApp(BlockedApp(bundleID: "com.google.Chrome", name: "Chrome"))
        old.addWritingStyleSite("linkedin.com")
        old.writingInstructions = "I write short."
        old.setAppInstructions("Formal.", bundleID: "com.apple.mail")
        old.acceptWordKey = .grave
        old.acceptAllKey = .tab
        old.textShortcuts = [TextShortcut(trigger: ";addr", expansion: "1 Elm Street\nZürich")]
        old.rewritePresets = Array(RewritePreset.defaults.dropFirst().map { $0 } + RewritePreset.defaults.prefix(1))
        stored = ["toggleGlobally": .init(.t, modifiers: [.command, .option])]
        let data = try SettingsFile.data(from: old, hotkeys: hotkeys)

        let new = makePreferences()
        new.setAboutMe("Old Street 1", for: .street)
        stored = ["rewriteSelection": .init(.backtick, modifiers: [.option])]
        try SettingsFile(data: data).apply(to: new, hotkeys: hotkeys)

        XCTAssertEqual(try SettingsFile.data(from: new, hotkeys: hotkeys), data, "saving again gives the same file")
        XCTAssertEqual(new.suggestionLength, 3)
        XCTAssertEqual(new.userName, "Maya Rossi")
        XCTAssertEqual(new.aboutMe(.email), "maya@example.com")
        XCTAssertEqual(new.aboutMe(.street), "", "the file's details take the place of the old ones")
        XCTAssertEqual(new.blockedApps, [])
        XCTAssertEqual(new.writingStyleApps, old.writingStyleApps)
        XCTAssertEqual(new.acceptWordKey, .grave)
        XCTAssertEqual(new.textShortcuts, old.textShortcuts)
        XCTAssertEqual(new.rewritePresets, old.rewritePresets)
        XCTAssertEqual(stored, ["toggleGlobally": .init(.t, modifiers: [.command, .option])], "a removed shortcut is removed")
    }

    func testAddingKeepsEverythingThisMacHas() throws {
        let old = makePreferences()
        old.suggestionLength = 3
        old.userName = "Maya"
        old.setAboutMe("maya@example.com", for: .email)
        old.setAboutMe("Zürich", for: .city)
        old.learnedWords = ["Kaan", "BZZ"]
        old.textShortcuts = [TextShortcut(trigger: ";addr", expansion: "Old"), TextShortcut(trigger: ";sig", expansion: "Bye")]
        old.addWritingStyleSite("linkedin.com")
        old.blockedSites = ["example.com"]
        let pirate = RewritePreset(id: .custom(UUID()), ownName: "Pirate", ownPrompt: "Write like a pirate.")
        old.rewritePresets = [pirate] + RewritePreset.defaults
        stored = ["toggleGlobally": .init(.t, modifiers: [.command, .option])]
        let file = try SettingsFile(data: SettingsFile.data(from: old, hotkeys: hotkeys))

        let here = makePreferences()
        here.setAboutMe("kai@example.com", for: .email)
        here.learnedWords = ["KAAN"]
        here.textShortcuts = [TextShortcut(trigger: ";ADDR", expansion: "Mine")]
        here.blockedSites = ["bank.com"]
        here.rewritePresets = Array(RewritePreset.defaults.reversed())
        stored = [:]
        file.apply(to: here, mode: .add, hotkeys: hotkeys)

        XCTAssertEqual(here.suggestionLength, 6, "switches and sliders stay")
        XCTAssertEqual(stored, [:], "shortcuts for the whole Mac stay")
        XCTAssertEqual(here.userName, "Maya", "it was empty")
        XCTAssertEqual(here.aboutMe(.email), "kai@example.com")
        XCTAssertEqual(here.aboutMe(.city), "Zürich")
        XCTAssertEqual(here.learnedWords, ["KAAN", "BZZ"])
        XCTAssertEqual(here.textShortcuts.map(\.expansion), ["Mine", "Bye"])
        XCTAssertEqual(here.writingStyleSites.map(\.host), ["linkedin.com"])
        XCTAssertEqual(here.blockedSites, ["bank.com", "example.com"])
        XCTAssertEqual(here.rewritePresets, RewritePreset.defaults.reversed() + [pirate])

        let once = try SettingsFile.data(from: here, hotkeys: hotkeys)
        file.apply(to: here, mode: .add, hotkeys: hotkeys)
        XCTAssertEqual(try SettingsFile.data(from: here, hotkeys: hotkeys), once, "adding twice changes nothing more")
    }

    func testAFullWordListKeepsItsOwnWords() throws {
        let here = makePreferences()
        here.learnedWords = (0..<VocabularyStore.maximumWords).map { "Word\($0)" }
        let words = here.learnedWords
        try file(#"{"learnedWords":["Newcomer"]}"#).apply(to: here, mode: .add, hotkeys: hotkeys)
        XCTAssertEqual(here.learnedWords, words)
    }

    func testWhatBelongsToTheMacIsNotInTheFile() throws {
        let prefs = makePreferences()
        prefs.selectedModelID = "some-model"
        prefs.rewriteModel = ModelChoice(provider: .llama, modelID: "other-model")
        prefs.ollamaAddress = "localhost:9999"
        prefs.pausedUntil = Date()
        let text = String(decoding: try SettingsFile.data(from: prefs, hotkeys: hotkeys), as: UTF8.self)
        for word in ["some-model", "other-model", "9999", "paused", "onboarding", "provider"] { XCTAssertFalse(text.contains(word), word) }
    }

    func testOtherFilesAreRefused() {
        XCTAssertThrowsError(try SettingsFile(data: Data("hello".utf8))) { XCTAssertEqual($0 as? SettingsFile.Problem, .notSettings) }
        XCTAssertThrowsError(try SettingsFile(data: Data("{}".utf8))) { XCTAssertEqual($0 as? SettingsFile.Problem, .notSettings) }
        XCTAssertThrowsError(try file("{}", app: "Other")) { XCTAssertEqual($0 as? SettingsFile.Problem, .notSettings) }
        XCTAssertThrowsError(try file("{}", format: 2)) { XCTAssertEqual($0 as? SettingsFile.Problem, .newerFormat) }
    }

    func testMissingAndSenselessSettingsStayAsTheyAre() throws {
        let prefs = makePreferences()
        prefs.fixTypos = false
        prefs.writingStyleDefault = .casual
        prefs.textShortcuts = [TextShortcut(trigger: ";a", expansion: "b")]
        prefs.setWritingStyle(.short, for: BlockedApp(bundleID: "com.apple.Notes", name: "Notes"))
        try file(#"{"suggestionLength":99,"writingStyleDefault":"pirate","textShortcuts":7,"writingStyleApps":"x","unknown":true}"#)
            .apply(to: prefs, hotkeys: hotkeys)
        XCTAssertEqual(prefs.suggestionLength, 10, "cut to the slider's range")
        XCTAssertFalse(prefs.fixTypos)
        XCTAssertEqual(prefs.writingStyleDefault, .casual)
        XCTAssertEqual(prefs.textShortcuts.count, 1)
        XCTAssertEqual(prefs.writingStyleApps.count, 1)
    }

    /// Two actions on one key, or a letter as the accept key, would break typing.
    func testUnusableKeysAreRefused() throws {
        let prefs = makePreferences()
        let esc = #"{"keyCode":53,"modifiers":0}"#, tab = #"{"keyCode":48,"modifiers":0}"#, letterE = #"{"keyCode":14,"modifiers":0}"#
        for (word, all) in [(tab, tab), (letterE, tab)] {
            try file(#"{"keys":{"acceptWord":\#(word),"acceptAll":\#(all),"undo":\#(esc)}}"#).apply(to: prefs, hotkeys: hotkeys)
            XCTAssertEqual(prefs.acceptWordKey, .tab)
            XCTAssertEqual(prefs.acceptAllKey, .grave)
        }
    }

    func testTheFileNameHasTheDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        XCTAssertEqual(SettingsFile.fileName(on: Date(timeIntervalSince1970: 1_798_800_000), calendar: calendar),
                       "Tabbit settings 2027-01-01.json")
    }
}
