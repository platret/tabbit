import SwiftUI
import XCTest
@testable import Tabbit

@MainActor
final class SwissSpellingTests: XCTestCase {
    func testReplacesEveryEszett() {
        XCTAssertEqual(SwissSpelling.applied(to: "Straße"), "Strasse")
        XCTAssertEqual(SwissSpelling.applied(to: "Fuß."), "Fuss.")
        XCTAssertEqual(SwissSpelling.applied(to: "GROẞ"), "GROSS")
        XCTAssertEqual(SwissSpelling.applied(to: " die Straße und der Fußweg sind groß"), " die Strasse und der Fussweg sind gross")
        XCTAssertEqual(SwissSpelling.applied(to: "ßß"), "ssss")
    }

    func testLeavesOtherTextAlone() {
        XCTAssertEqual(SwissSpelling.applied(to: "Grüezi mitenand, wie gaht's? 👋"), "Grüezi mitenand, wie gaht's? 👋")
        XCTAssertEqual(SwissSpelling.applied(to: ""), "")
    }

    func testAGrowingSuggestionKeepsItsStart() {
        let short = SwissSpelling.applied(to: " die Stra")
        let longer = SwissSpelling.applied(to: " die Straße ist")
        XCTAssertTrue(longer.hasPrefix(short))
    }

    func testOnByDefaultOnlyInSwitzerland() {
        XCTAssertTrue(SwissSpelling.isDefault(regionCode: "CH"))
        XCTAssertFalse(SwissSpelling.isDefault(regionCode: "DE"))
        XCTAssertFalse(SwissSpelling.isDefault(regionCode: "US"))
        XCTAssertFalse(SwissSpelling.isDefault(regionCode: "AT"))
        XCTAssertFalse(SwissSpelling.isDefault(regionCode: nil))
        XCTAssertTrue(Preferences.swissSpellingDefault(regionCode: "CH"))
        XCTAssertFalse(Preferences.swissSpellingDefault(regionCode: "FR"))
    }

    func testEszettVariants() {
        XCTAssertTrue(SwissSpelling.isEszettVariant("Strasse", of: "Straße"))
        XCTAssertTrue(SwissSpelling.isEszettVariant("Straße", of: "strasse"))
        XCTAssertFalse(SwissSpelling.isEszettVariant("Strasse", of: "Strasse"))
        XCTAssertFalse(SwissSpelling.isEszettVariant("Strase", of: "Straße"))
        XCTAssertEqual(SwissSpelling.eszettVariants(of: "strasse"), ["straße"])
        XCTAssertEqual(SwissSpelling.eszettVariants(of: "schlossstrasse"), ["schloßstrasse", "schlosßtrasse", "schlossstraße"])
        XCTAssertEqual(SwissSpelling.eszettVariants(of: "haus"), [])
    }

    func testThePreferenceFollowsTheRegionAndIsKept() {
        let suite = "SwissSpellingTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let fresh = Preferences(defaults: defaults)
        XCTAssertEqual(fresh.swissSpelling, Preferences.swissSpellingDefault(), "a new user starts with the region's default")

        fresh.swissSpelling = false
        XCTAssertFalse(Preferences(defaults: defaults).swissSpelling)
        fresh.swissSpelling = true
        XCTAssertTrue(Preferences(defaults: defaults).swissSpelling)
        XCTAssertEqual(defaults.object(forKey: Preferences.Keys.swissSpelling) as? Bool, true)
    }
}

final class LanguagePromptTests: XCTestCase {
    private func request(prefix: String = "Hallo zusammen", suffix: String = "", phrases: [String] = [],
                         language: WritingLanguage?, swiss: Bool) -> CompletionRequest {
        var request = CompletionRequest(prefix: prefix, suffix: suffix, context: nil, vocabulary: [], phrases: phrases,
                                        maxWords: 6, appName: "Mail", writerName: "")
        request.language = language
        request.swissSpelling = swiss
        return request
    }

    private func lines(_ request: CompletionRequest) -> [String] {
        PromptBuilder().header(for: request).components(separatedBy: "\n")
    }

    func testGermanAndFrenchLines() {
        XCTAssertEqual(lines(request(language: .german, swiss: false)),
                       ["A person is writing the text below in Mail.", "Language: German. Continue in German.", "", "Text:", ""])
        XCTAssertEqual(lines(request(language: .french, swiss: false)),
                       ["A person is writing the text below in Mail.", "Language: French. Continue in French.", "", "Text:", ""])
    }

    func testEnglishOrUnknownChangesNothing() {
        let plain = PromptBuilder().header(for: CompletionRequest(prefix: "Hi", suffix: "", context: nil, vocabulary: [],
                                                                   maxWords: 6, appName: "Mail", writerName: ""))
        XCTAssertEqual(PromptBuilder().header(for: request(prefix: "Hi", language: .english, swiss: true)), plain)
        XCTAssertEqual(PromptBuilder().header(for: request(prefix: "Hi", language: nil, swiss: true)), plain)
    }

    func testSwissLineOnlyWithGermanAndSwissSpelling() {
        XCTAssertTrue(lines(request(language: .german, swiss: true)).contains(WritingLanguage.swissSpellingLine))
        XCTAssertEqual(WritingLanguage.swissSpellingLine, "Use Swiss spelling: write ss, never ß.")
        XCTAssertFalse(lines(request(language: .german, swiss: false)).contains(WritingLanguage.swissSpellingLine))
        XCTAssertFalse(lines(request(language: .french, swiss: true)).contains(WritingLanguage.swissSpellingLine))
        XCTAssertFalse(lines(request(language: nil, swiss: true)).contains(WritingLanguage.swissSpellingLine))
    }

    func testOrderLanguageThenSwissThenCurrentLine() {
        let header = lines(request(suffix: "und dann", phrases: ["Liebe Grüsse"], language: .german, swiss: true))
        XCTAssertEqual(header, [
            "A person is writing the text below in Mail.",
            "Language: German. Continue in German.",
            "Use Swiss spelling: write ss, never ß.",
            "The current line continues after the cursor with: \"und dann\"",
            "", "Text:", "",
        ])
    }

    func testTheHeaderStaysTheSameWhileTyping() {
        let builder = PromptBuilder()
        let first = builder.completionPrompt(for: request(prefix: "Hallo zusammen, ich", language: .german, swiss: true))
        let second = builder.completionPrompt(for: request(prefix: "Hallo zusammen, ich wollte", language: .german, swiss: true))
        XCTAssertEqual(first.header, second.header)
        XCTAssertTrue(first.text.hasPrefix(first.header))
    }
}

/// Records the language each question is asked in.
@MainActor
private final class LanguageRecordingSpellChecker: SpellChecking {
    var knownWords: Set<String>
    var guessesByWord: [String: [String]]
    var guessedLanguage = "en"
    var preferredLanguages = ["en", "de", "fr", "it", "es"]
    private(set) var languages: [String?] = []

    init(known: Set<String> = [], guesses: [String: [String]] = [:]) {
        knownWords = known
        guessesByWord = guesses
    }

    func isKnownWord(_ word: String, language: String?) -> Bool {
        languages.append(language)
        return knownWords.contains(word.lowercased())
    }

    func guesses(for word: String, language: String?) -> [String] {
        languages.append(language)
        return guessesByWord[word.lowercased()] ?? []
    }

    func language(of text: String) -> String? { guessedLanguage }

    func hasLearnedWord(_ word: String) -> Bool { false }

    func learnWord(_ word: String) {}
}

@MainActor
final class LanguageTypoTests: XCTestCase {
    private let checker = FakeSpellChecker(
        known: ["die", "straße", "groß", "grosse", "fuß"],
        guesses: ["strase": ["Straße", "Strasse"], "grose": ["große"], "strasse": ["Straße"], "strassse": ["Strasse"],
                  "fusss": ["Fuß"]]
    )

    private func fix(_ prefix: String, swiss: Bool, language: WritingLanguage? = .german) -> TypoMatch? {
        TypoDetector(spellChecker: checker).fix(prefix: prefix, suffix: "", vocabulary: [], declined: [],
                                                language: language, swissSpelling: swiss)
    }

    func testSwissSpellingLeavesSsWordsAlone() {
        XCTAssertNil(fix("die strasse ", swiss: true), "the dictionary knows straße, so strasse is right")
        XCTAssertEqual(fix("die strasse ", swiss: false)?.fix, TypoFix(original: "strasse ", corrected: "Straße "),
                       "without Swiss spelling the old fix stays")
    }

    func testSwissSpellingNeverOffersEszett() {
        XCTAssertEqual(fix("die strase ", swiss: true)?.fix, TypoFix(original: "strase ", corrected: "Strasse "),
                       "the guess with ß is skipped for the next one")
        XCTAssertEqual(fix("die strase ", swiss: false)?.fix, TypoFix(original: "strase ", corrected: "Straße "))
        XCTAssertNil(fix("die grose ", swiss: true), "the only guess has a ß")
        XCTAssertEqual(fix("die grose ", swiss: false)?.fix.corrected, "große ")
        XCTAssertNil(fix("ein fusss ", swiss: true))
    }

    func testSwissSpellingStillFixesRealTypos() {
        XCTAssertEqual(fix("die strassse ", swiss: true)?.fix, TypoFix(original: "strassse ", corrected: "Strasse "))
    }

    func testAnEszettOnlyChangeIsNotAFix() {
        let checker = FakeSpellChecker(known: [], guesses: ["strasse": ["Straße"], "straße": ["Strasse"]])
        let detector = TypoDetector(spellChecker: checker)
        XCTAssertNil(detector.fix(prefix: "die strasse ", suffix: "", vocabulary: [], declined: [], swissSpelling: true))
        XCTAssertNil(detector.fix(prefix: "die straße ", suffix: "", vocabulary: [], declined: [], swissSpelling: true))
        XCTAssertEqual(detector.fix(prefix: "die straße ", suffix: "", vocabulary: [], declined: [], swissSpelling: false)?.fix.corrected,
                       "Strasse ")
    }

    func testTheDetectedLanguageIsUsed() {
        let checker = LanguageRecordingSpellChecker(known: [], guesses: ["teh": ["the"]])
        let detector = TypoDetector(spellChecker: checker)
        _ = detector.fix(prefix: "on teh ", suffix: "", vocabulary: [], declined: [], language: .french)
        XCTAssertFalse(checker.languages.isEmpty)
        XCTAssertTrue(checker.languages.allSatisfy { $0 == "fr" })

        let fallback = LanguageRecordingSpellChecker(known: [], guesses: ["teh": ["the"]])
        fallback.guessedLanguage = "en_GB"
        _ = TypoDetector(spellChecker: fallback).fix(prefix: "on teh ", suffix: "", vocabulary: [], declined: [])
        XCTAssertTrue(fallback.languages.allSatisfy { $0 == "en_GB" }, "with no language known, the spell checker tells")
    }

    /// The user's own variant of the detected language: British spelling is never "fixed" to American.
    func testTheDetectedLanguageUsesTheUsersOwnSpelling() {
        // en_GB knows "colour"; the bare "en" dictionary would call it a typo for "color".
        let checker = BritishSpellChecker()
        let detector = TypoDetector(spellChecker: checker)
        XCTAssertNil(detector.fix(prefix: "I like the colour ", suffix: "", vocabulary: [], declined: [], language: .english))
        XCTAssertEqual(checker.languages, ["en_GB"])
        XCTAssertEqual(detector.fix(prefix: "I like teh ", suffix: "", vocabulary: [], declined: [], language: .english)?.fix,
                       TypoFix(original: "teh ", corrected: "the "), "real typos are still fixed")
    }

    func testTheSpellingLanguageForADetectedLanguage() {
        let preferred = ["en_GB", "de_CH", "pt_BR"]
        XCTAssertEqual(TypoDetector.spellingLanguage(for: .english, preferred: preferred), "en_GB")
        XCTAssertEqual(TypoDetector.spellingLanguage(for: .german, preferred: preferred), "de_CH")
        XCTAssertEqual(TypoDetector.spellingLanguage(for: .english, preferred: ["en", "en_GB"]), "en", "the first one wins")
        XCTAssertNil(TypoDetector.spellingLanguage(for: .spanish, preferred: preferred), "not one of the user's languages")
        XCTAssertNil(TypoDetector.spellingLanguage(for: nil, preferred: preferred))
    }

    /// A detected language the user does not spell in is ignored: the spell checker picks from the user's own.
    func testADetectedLanguageOutsideTheUsersLanguagesIsIgnored() {
        let checker = LanguageRecordingSpellChecker(known: [], guesses: ["obrigado": ["abrigado"]])
        checker.preferredLanguages = ["en", "pt_BR"]
        checker.guessedLanguage = "pt_BR"
        _ = TypoDetector(spellChecker: checker).fix(prefix: "muito obrigado ", suffix: "", vocabulary: [], declined: [],
                                                    language: .spanish)
        XCTAssertFalse(checker.languages.isEmpty)
        XCTAssertTrue(checker.languages.allSatisfy { $0 == "pt_BR" }, "\(checker.languages)")
    }
}

/// A British speller: "colour" is a word in en_GB only, and the bare "en" dictionary guesses "color" for it.
@MainActor
private final class BritishSpellChecker: SpellChecking {
    private(set) var languages: [String?] = []
    let preferredLanguages = ["en_GB", "de"]

    func isKnownWord(_ word: String, language: String?) -> Bool {
        languages.append(language)
        let british: Set<String> = ["colour", "favourite", "organise"]
        return language == "en_GB" && british.contains(word.lowercased())
    }

    func guesses(for word: String, language: String?) -> [String] {
        ["colour": ["color"], "teh": ["the"]][word.lowercased()] ?? []
    }

    func language(of text: String) -> String? { "en_GB" }

    func hasLearnedWord(_ word: String) -> Bool { false }

    func learnWord(_ word: String) {}
}

/// Writes the Languages settings section (light and dark, switch on and off) when TABBIT_LANGUAGE_RENDER names a
/// folder (pass it to xcodebuild as TEST_RUNNER_TABBIT_LANGUAGE_RENDER).
@MainActor
final class LanguageSettingsRenderTests: XCTestCase {
    func testWritesTheLanguagesSectionWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_LANGUAGE_RENDER"] else {
            throw XCTSkip("set TABBIT_LANGUAGE_RENDER=/some/folder to write the Languages section PNGs")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for isOn in [true, false] {
            let preferences = Preferences(defaults: UserDefaults(suiteName: "LanguageSettingsRenderTests-\(UUID().uuidString)")!)
            preferences.swissSpelling = isOn
            let view = VStack(alignment: .leading) {
                LanguagesSection(preferences: preferences)
                Spacer(minLength: 0)
            }
            .padding(Theme.pagePadding)
            .background(Theme.canvas)
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let data = try XCTUnwrap(Self.png(of: view, size: CGSize(width: 620, height: 180), appearance: appearance))
                try data.write(to: url.appendingPathComponent("languages-\(isOn ? "on" : "off")-\(suffix).png"))
            }
        }
    }

    /// Draws through a hosting view, so the switch (an AppKit control that `ImageRenderer` leaves out) shows too.
    private static func png<V: View>(of view: V, size: CGSize, appearance: NSAppearance.Name) -> Data? {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: appearance)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
