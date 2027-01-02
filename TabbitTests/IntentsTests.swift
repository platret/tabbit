import AppIntents
import XCTest
@testable import Tabbit

/// A backend that replays scripted pieces and records the rewrite prompts it was given.
private final class IntentScriptedBackend: CompletionBackend {
    struct Call: Equatable {
        var system: String
        var user: String
        var maxTokens: Int
    }

    let kind: ProviderKind = .llama
    var isReady = true
    var pieces: [String] = []
    /// Ends the answer with this error after the pieces.
    var failure: Error?
    var onGenerate: () -> Void = {}
    private(set) var calls: [Call] = []

    func prepare() async throws {}

    func complete(_ request: CompletionRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func generate(system: String, user: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        calls.append(Call(system: system, user: user, maxTokens: maxTokens))
        onGenerate()
        let pieces = pieces, failure = failure
        return AsyncThrowingStream { continuation in
            for piece in pieces { continuation.yield(piece) }
            continuation.finish(throwing: failure)
        }
    }

    func cancelAll() {}
    func unload() {}
}

@MainActor
final class IntentsTests: XCTestCase {
    private let mail = IntentAppCandidate(bundleID: "com.apple.mail", name: "Mail")
    private let messages = IntentAppCandidate(bundleID: "com.apple.MobileSMS", name: "Messages")
    private let notes = IntentAppCandidate(bundleID: "com.apple.Notes", name: "Notes")
    private let slack = IntentAppCandidate(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
    private let cafe = IntentAppCandidate(bundleID: "com.example.cafe", name: "Café Orders")

    private var changes = 0
    private var openedPages: [SettingsPage?] = []

    private func makeServices(
        running: [IntentAppCandidate]? = nil,
        backend: CompletionBackend? = nil,
        stats: StatsStore? = nil,
        userName: String = "",
        swissSpelling: Bool = false,
        now: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> IntentServices {
        let defaults = UserDefaults(suiteName: "IntentsTests-\(UUID().uuidString)")!
        let running = running ?? [mail, messages, notes, slack, cafe]
        let preferences = Preferences(defaults: defaults)
        preferences.userName = userName
        preferences.swissSpelling = swissSpelling
        return IntentServices(
            preferences: preferences,
            stats: stats ?? StatsStore(fileURL: nil, now: { now }),
            backend: {
                guard let backend else { throw TabbitIntentError.noModel(nil) }
                return backend
            },
            runningApps: { running },
            appName: { $0 == "com.example.notrunning" ? "Not Running" : nil },
            showSettings: { [unowned self] in openedPages.append($0) },
            didChangeSettings: { [unowned self] in changes += 1 },
            now: { now }
        )
    }

    // MARK: - Tones

    func testEveryRewriteToneHasAShortcutsToneWithTheSameTitle() {
        for tone in RewriteTone.allCases {
            let option = IntentRewriteTone(tone)
            XCTAssertEqual(option.rewriteTone, tone)
            let title = IntentRewriteTone.caseDisplayRepresentations[option].map { String(localized: $0.title) }
            XCTAssertEqual(title, tone.title, "Shortcuts title of \(tone) is out of step with RewriteTone")
        }
        XCTAssertEqual(IntentRewriteTone.allCases.count, RewriteTone.allCases.count + 1)
        XCTAssertNil(IntentRewriteTone.customInstruction.rewriteTone)
        XCTAssertEqual(Set(IntentRewriteTone.caseDisplayRepresentations.keys), Set(IntentRewriteTone.allCases))
    }

    func testToneBuildsTheSameInstructionAsThePanel() throws {
        XCTAssertEqual(try IntentRewriteTone.shorter.instruction(custom: nil),
                       RewriteInstruction(tone: .shorter, custom: nil))
        XCTAssertEqual(try IntentRewriteTone.friendly.instruction(custom: "  in German "),
                       RewriteInstruction(tone: .friendly, custom: "in German"))
        let custom = try IntentRewriteTone.customInstruction.instruction(custom: "Make it rhyme")
        XCTAssertNil(custom.tone)
        XCTAssertEqual(custom.custom, "Make it rhyme")
        XCTAssertThrowsError(try IntentRewriteTone.customInstruction.instruction(custom: "   ")) {
            XCTAssertEqual($0 as? TabbitIntentError, .emptyInstruction)
        }
        XCTAssertThrowsError(try IntentRewriteTone.customInstruction.instruction(custom: nil))
    }

    func testSettingsPageOptionsOpenExistingPages() {
        for option in IntentSettingsPage.allCases {
            XCTAssertEqual(option.page.rawValue, option.rawValue)
            XCTAssertNotNil(IntentSettingsPage.caseDisplayRepresentations[option])
        }
    }

    // MARK: - App matching

    func testAppMatchingByBundleIDAndName() {
        let apps = [mail, messages, notes, slack, cafe]
        XCTAssertEqual(IntentAppMatcher.match("com.apple.mail", in: apps), .found(mail))
        XCTAssertEqual(IntentAppMatcher.match("COM.APPLE.MAIL", in: apps), .found(mail))
        XCTAssertEqual(IntentAppMatcher.match("  mail ", in: apps), .found(mail))
        XCTAssertEqual(IntentAppMatcher.match("Mail.app", in: apps), .found(mail))
        XCTAssertEqual(IntentAppMatcher.match("cafe orders", in: apps), .found(cafe))
    }

    func testAppMatchingPrefersExactNamesThenUniquePrefixesThenContains() {
        let mailbox = IntentAppCandidate(bundleID: "com.example.mailbox", name: "Mailbox")
        let apps = [mailbox, mail, messages, notes, slack, cafe]
        XCTAssertEqual(IntentAppMatcher.match("Mail", in: apps), .found(mail), "an exact name beats a longer prefix match")
        XCTAssertEqual(IntentAppMatcher.match("sla", in: apps), .found(slack))
        XCTAssertEqual(IntentAppMatcher.match("orders", in: apps), .found(cafe))
        XCTAssertEqual(IntentAppMatcher.match("Ma", in: apps), .ambiguous(["Mail", "Mailbox"]))
        XCTAssertEqual(IntentAppMatcher.match("es", in: apps), .ambiguous(["Messages", "Notes"]))
    }

    func testAppMatchingFallsBackToBundleIDsAndRejectsTheRest() {
        let apps = [mail, slack]
        XCTAssertEqual(IntentAppMatcher.match("com.example.notrunning", in: apps),
                       .found(IntentAppCandidate(bundleID: "com.example.notrunning", name: "com.example.notrunning")))
        XCTAssertEqual(IntentAppMatcher.match("Photoshop", in: apps), .notFound)
        XCTAssertEqual(IntentAppMatcher.match("", in: apps), .notFound)
        XCTAssertEqual(IntentAppMatcher.match("Mail", in: [mail, mail]), .found(mail), "duplicates are not ambiguous")

        XCTAssertTrue(IntentAppMatcher.looksLikeBundleID("net.kovidgoyal.kitty"))
        XCTAssertTrue(IntentAppMatcher.looksLikeBundleID("dev.warp.Warp-Stable"))
        XCTAssertFalse(IntentAppMatcher.looksLikeBundleID("Mail"))
        XCTAssertFalse(IntentAppMatcher.looksLikeBundleID("com..apple"))
        XCTAssertFalse(IntentAppMatcher.looksLikeBundleID("my app.test"))
        XCTAssertFalse(IntentAppMatcher.looksLikeBundleID(".com"))
    }

    // MARK: - On and off

    func testPauseResumeAndToggle() {
        let services = makeServices()
        XCTAssertTrue(services.isActive)

        services.pause()
        XCTAssertFalse(services.preferences.suggestionsEnabled)
        XCTAssertFalse(services.isActive)

        services.resume()
        XCTAssertTrue(services.isActive)

        XCTAssertFalse(services.toggle())
        XCTAssertTrue(services.toggle())
        XCTAssertEqual(changes, 4)
    }

    func testToggleEndsATimedPause() {
        let services = makeServices()
        services.preferences.pausedUntil = Date().addingTimeInterval(600)
        XCTAssertFalse(services.isActive)
        XCTAssertTrue(services.toggle())
        XCTAssertNil(services.preferences.pausedUntil)
    }

    func testPauseForMinutesClampsAndReenables() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let services = makeServices(now: now)
        services.preferences.suggestionsEnabled = false

        let until = services.pause(minutes: 30)
        XCTAssertEqual(until, now.addingTimeInterval(30 * 60))
        XCTAssertEqual(services.preferences.pausedUntil, until)
        XCTAssertTrue(services.preferences.suggestionsEnabled, "a timed pause comes back on by itself")

        XCTAssertEqual(services.pause(minutes: 0), now.addingTimeInterval(60))
        XCTAssertEqual(services.pause(minutes: 100_000), now.addingTimeInterval(TimeInterval(IntentServices.maxPauseMinutes) * 60))
        XCTAssertTrue(services.pausedMessage(until: until).hasPrefix("Tabbit is paused until "))
    }

    // MARK: - Per-app blocklist

    func testDisableAndEnableForAnApp() throws {
        let services = makeServices()
        XCTAssertFalse(services.preferences.isBlocked(bundleID: slack.bundleID))

        XCTAssertEqual(try services.setSuggestions(enabled: false, forApp: "slack"), slack)
        XCTAssertTrue(services.preferences.isBlocked(bundleID: slack.bundleID))
        XCTAssertEqual(services.preferences.blockedApps.last, BlockedApp(bundleID: slack.bundleID, name: "Slack"))

        // Blocking twice keeps one entry.
        let count = services.preferences.blockedApps.count
        try services.setSuggestions(enabled: false, forApp: "Slack")
        XCTAssertEqual(services.preferences.blockedApps.count, count)

        try services.setSuggestions(enabled: true, forApp: "com.tinyspeck.slackmacgap")
        XCTAssertFalse(services.preferences.isBlocked(bundleID: slack.bundleID))
        XCTAssertEqual(changes, 3)
    }

    func testEnableFindsBlockedAppsThatAreNotRunning() throws {
        let services = makeServices(running: [mail])
        XCTAssertTrue(services.preferences.isBlocked(bundleID: "com.apple.Terminal"))
        XCTAssertEqual(services.appsToEnable().first, "Ghostty")
        XCTAssertTrue(services.appsToEnable().contains("Terminal"))

        let app = try services.setSuggestions(enabled: true, forApp: "Terminal")
        XCTAssertEqual(app.bundleID, "com.apple.Terminal")
        XCTAssertFalse(services.preferences.isBlocked(bundleID: "com.apple.Terminal"))
    }

    func testBundleIDOfAnAppThatIsNotRunningGetsItsInstalledName() throws {
        let services = makeServices(running: [mail])
        let app = try services.setSuggestions(enabled: false, forApp: "com.example.notrunning")
        XCTAssertEqual(app, IntentAppCandidate(bundleID: "com.example.notrunning", name: "Not Running"))
        XCTAssertTrue(services.preferences.isBlocked(bundleID: "com.example.notrunning"))
    }

    func testAppErrorsExplainWhatWentWrong() {
        let tabbit = IntentAppCandidate(bundleID: Brand.bundleID, name: Brand.name)
        let services = makeServices(running: [mail, tabbit])
        XCTAssertThrowsError(try services.resolveApp("Photoshop")) {
            XCTAssertEqual($0 as? TabbitIntentError, .appNotFound("Photoshop"))
        }
        XCTAssertThrowsError(try services.resolveApp(" ")) {
            XCTAssertEqual($0 as? TabbitIntentError, .missingApp)
        }
        XCTAssertThrowsError(try services.resolveApp(Brand.bundleID)) {
            XCTAssertEqual($0 as? TabbitIntentError, .cannotTargetTabbit)
        }
        XCTAssertFalse(services.appsToDisable().contains(Brand.name))
        XCTAssertEqual(TabbitIntentError.ambiguousApp(query: "Ma", matches: ["Mail", "Mailbox"]).message,
                       "“Ma” matches several apps: Mail, Mailbox. Use the full name.")
    }

    func testAppsToDisableSkipsBlockedApps() throws {
        let services = makeServices()
        XCTAssertEqual(services.appsToDisable(), ["Café Orders", "Mail", "Messages", "Notes", "Slack"])
        try services.setSuggestions(enabled: false, forApp: "Mail")
        XCTAssertEqual(services.appsToDisable(), ["Café Orders", "Messages", "Notes", "Slack"])
    }

    // MARK: - Rewrite

    func testRewriteUsesThePanelPromptsAndCleansTheOutput() async throws {
        let backend = IntentScriptedBackend()
        backend.pieces = ["Sure! Here's a more professional version:\n", "\"Hello, ", "thank you.\""]
        let services = makeServices(backend: backend)
        let instruction = RewriteInstruction(tone: .professional, custom: nil)!

        let result = try await services.rewrite("hey thx", instruction: instruction)

        XCTAssertEqual(result, "Hello, thank you.")
        XCTAssertEqual(backend.calls, [IntentScriptedBackend.Call(
            system: RewritePrompts.system(for: instruction, writerName: ""),
            user: RewritePrompts.user(text: "hey thx"),
            maxTokens: RewritePrompts.maxTokens(forOriginal: "hey thx", instruction: instruction)
        )])
    }

    func testSuggestionsWaitOnlyWhileARewriteRuns() async throws {
        let backend = IntentScriptedBackend()
        backend.pieces = ["Hello."]
        let services = makeServices(backend: backend)
        let instruction = RewriteInstruction(tone: .professional, custom: nil)!
        var wasRewriting = false
        backend.onGenerate = { wasRewriting = MainActor.assumeIsolated { services.isRewriting } }

        XCTAssertFalse(services.isRewriting)
        _ = try await services.rewrite("hey thx", instruction: instruction)
        XCTAssertTrue(wasRewriting)
        XCTAssertFalse(services.isRewriting)

        backend.pieces = []
        _ = try? await services.rewrite("hey thx", instruction: instruction)
        XCTAssertFalse(services.isRewriting, "a failed rewrite gives the model back too")
    }

    func testEveryWritingLanguageHasAShortcutsLanguageWithItsOwnName() {
        for language in WritingLanguage.allCases {
            let option = IntentWritingLanguage(language)
            XCTAssertEqual(option.writingLanguage, language)
            let title = IntentWritingLanguage.caseDisplayRepresentations[option].map { String(localized: $0.title) }
            XCTAssertEqual(title, language.nativeName, "Shortcuts title of \(language) is out of step with WritingLanguage")
        }
        XCTAssertEqual(IntentWritingLanguage.allCases.count, 5)
        XCTAssertEqual(IntentWritingLanguage.allCases.map(\.writingLanguage), WritingLanguage.allCases)
        XCTAssertEqual(Set(IntentWritingLanguage.caseDisplayRepresentations.keys), Set(IntentWritingLanguage.allCases))
    }

    func testTranslateUsesThePanelPromptsAndSwissSpelling() async throws {
        let backend = IntentScriptedBackend()
        backend.pieces = ["Hier ist die Übersetzung:\n", "Grüße aus Zürich."]
        let services = makeServices(backend: backend, swissSpelling: true)
        let instruction = RewriteInstruction(translation: .german, custom: nil)

        let result = try await services.rewrite("Greetings from Zurich.", instruction: instruction)

        XCTAssertEqual(result, "Grüsse aus Zürich.")
        XCTAssertEqual(backend.calls, [IntentScriptedBackend.Call(
            system: RewritePrompts.system(for: instruction, writerName: "", swissSpelling: true),
            user: RewritePrompts.user(text: "Greetings from Zurich.", instruction: instruction),
            maxTokens: RewritePrompts.maxTokens(forOriginal: "Greetings from Zurich.", instruction: instruction)
        )])
        XCTAssertTrue(backend.calls[0].system.contains(WritingLanguage.swissSpellingLine))
        XCTAssertTrue(backend.calls[0].user.hasPrefix("Translate this text into German:"))
    }

    func testARewriteFromShortcutsFollowsSwissSpelling() async throws {
        let backend = IntentScriptedBackend()
        backend.pieces = ["Die Straße ist frei."]
        let services = makeServices(backend: backend, swissSpelling: true)
        let result = try await services.rewrite("strasse frei", instruction: RewriteInstruction(tone: .professional, custom: nil)!)
        XCTAssertEqual(result, "Die Strasse ist frei.")
    }

    func testRewriteFromShortcutsKnowsTheWritersName() async throws {
        let backend = IntentScriptedBackend()
        backend.pieces = ["Hello, thank you."]
        let services = makeServices(backend: backend, userName: "Maya Rossi")
        let instruction = RewriteInstruction(tone: .professional, custom: nil)!

        _ = try await services.rewrite("hey thx", instruction: instruction)

        XCTAssertTrue(backend.calls.first?.system.contains("The user's name is Maya Rossi.") ?? false)
    }

    func testRewriteFailsClearly() async {
        let instruction = RewriteInstruction(tone: .shorter, custom: nil)!
        let empty = IntentScriptedBackend()
        empty.pieces = ["   "]

        await assertRewriteThrows(makeServices(backend: nil), "Some text", instruction, .noModel(nil))
        await assertRewriteThrows(makeServices(backend: empty), "  \n ", instruction, .emptyText(translating: false))
        let long = String(repeating: "a", count: RewritePrompts.maxSelectionLength + 1)
        await assertRewriteThrows(makeServices(backend: empty), long, instruction,
                                  .textTooLong(limit: RewritePrompts.maxSelectionLength, translating: false))
        await assertRewriteThrows(makeServices(backend: empty), "Some text", instruction, .emptyResult(translating: false))
        XCTAssertTrue(TabbitIntentError.noModel(nil).message.contains("Settings › Models"))
        XCTAssertEqual(TabbitIntentError.emptyText(translating: false).message, "There is no text to rewrite.")
        XCTAssertTrue(TabbitIntentError.emptyResult(translating: false).message.hasSuffix("pick another tone."))
    }

    /// The Translate action talks about translating and languages, never about rewriting or tones.
    func testTranslateFailsInItsOwnWords() async {
        let instruction = RewriteInstruction(translation: .french, custom: nil)
        let empty = IntentScriptedBackend()
        empty.pieces = ["Voici la traduction :\n"]

        await assertRewriteThrows(makeServices(backend: empty), "  \n ", instruction, .emptyText(translating: true))
        let long = String(repeating: "a", count: RewritePrompts.maxSelectionLength + 1)
        await assertRewriteThrows(makeServices(backend: empty), long, instruction,
                                  .textTooLong(limit: RewritePrompts.maxSelectionLength, translating: true))
        await assertRewriteThrows(makeServices(backend: empty), "Some text", instruction, .emptyResult(translating: true))

        XCTAssertEqual(TabbitIntentError.emptyText(translating: true).message, "There is no text to translate.")
        XCTAssertTrue(TabbitIntentError.textTooLong(limit: 6_000, translating: true).message
            .hasPrefix("That text is too long to translate. Keep it under"))
        XCTAssertEqual(TabbitIntentError.emptyResult(translating: true).message,
                       "The model came back empty. Try again or pick another language.")
        for error in [TabbitIntentError.emptyText(translating: true), .textTooLong(limit: 6_000, translating: true),
                      .emptyResult(translating: true)] {
            XCTAssertFalse(error.message.contains("rewrite"), error.message)
            XCTAssertFalse(error.message.contains("tone"), error.message)
        }
    }

    func testACutOffRewriteFailsTheShortcutInsteadOfPassingOnHalfAText() async {
        for failure in [RewriteLimitError.cutOff, .tooLong] {
            let backend = IntentScriptedBackend()
            backend.pieces = ["Hello, thank"]
            backend.failure = failure
            do {
                let text = try await makeServices(backend: backend).rewrite("hey thx", instruction: RewriteInstruction(tone: .longer, custom: nil)!)
                XCTFail("passed on “\(text)”")
            } catch {
                XCTAssertEqual(error as? RewriteLimitError, failure)
            }
            XCTAssertEqual(String(localized: failure.localizedStringResource), failure.errorDescription, "what Shortcuts shows")
        }
    }

    private func assertRewriteThrows(
        _ services: IntentServices,
        _ text: String,
        _ instruction: RewriteInstruction,
        _ expected: TabbitIntentError,
        line: UInt = #line
    ) async {
        do {
            _ = try await services.rewrite(text, instruction: instruction)
            XCTFail("expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? TabbitIntentError, expected, line: line)
        }
    }

    func testWaitingForTheModel() async throws {
        let backend = IntentScriptedBackend()
        var probes: [IntentBackendWaiter.Probe] = [.loading, .loading, .ready(backend)]
        let found = try await IntentBackendWaiter.waitForBackend(pollInterval: .milliseconds(1)) { probes.removeFirst() }
        XCTAssertTrue(found === backend)
        XCTAssertTrue(probes.isEmpty)

        do {
            _ = try await IntentBackendWaiter.waitForBackend(pollInterval: .milliseconds(1)) {
                .unavailable("Download Gemma on the Models page to get suggestions.")
            }
            XCTFail("expected noModel")
        } catch {
            XCTAssertEqual(error as? TabbitIntentError,
                           .noModel("Download Gemma on the Models page to get suggestions."))
        }

        do {
            _ = try await IntentBackendWaiter.waitForBackend(timeout: .milliseconds(20), pollInterval: .milliseconds(5)) {
                .loading
            }
            XCTFail("expected modelStillLoading")
        } catch {
            XCTAssertEqual(error as? TabbitIntentError, .modelStillLoading)
        }
    }

    // MARK: - Stats

    func testStatsSummaryText() {
        var day = DayStats()
        XCTAssertEqual(IntentStatsReport(day: day).summary, "You haven’t accepted any suggestions today yet.")

        day.suggestionsShown = 3
        XCTAssertEqual(IntentStatsReport(day: day).summary, "You haven’t accepted any of today’s 3 suggestions yet.")

        day.suggestionsAccepted = 1
        day.wordsAccepted = 1
        day.keystrokesSaved = 5
        XCTAssertEqual(IntentStatsReport(day: day).summary,
                       "Today you accepted 1 word and 33% of suggestions, saving less than a minute of typing.")

        day.suggestionsShown = 10
        day.suggestionsAccepted = 3
        day.wordsAccepted = 42
        day.keystrokesSaved = 900 // 180 s
        let report = IntentStatsReport(day: day)
        XCTAssertEqual(report.summary, "Today you accepted 42 words and 30% of suggestions, saving 3m of typing.")
        XCTAssertEqual(report.acceptancePercent, 30)
        XCTAssertEqual(report.minutesSaved, 3)

        let entity = TabbitDayStatsEntity(report)
        XCTAssertEqual(entity.wordsAccepted, 42)
        XCTAssertEqual(entity.acceptanceRate, 30)
        XCTAssertEqual(entity.minutesSaved, 3)
        XCTAssertEqual(entity.summary, report.summary)
    }

    func testTodayStatsReadTheStore() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = StatsStore(fileURL: nil, now: { now })
        store.recordSuggestionShown(words: 3, app: "Mail")
        store.recordAccepted(words: 3, keystrokesSaved: 15, app: "Mail")
        store.recordSuggestionShown(words: 2, app: "Mail")

        let report = makeServices(stats: store, now: now).todayStats()

        XCTAssertEqual(report.wordsAccepted, 3)
        XCTAssertEqual(report.suggestionsShown, 2)
        XCTAssertEqual(report.suggestionsAccepted, 1)
        XCTAssertEqual(report.acceptanceRate, 0.5)
        XCTAssertEqual(report.timeSaved, 3, accuracy: 0.001)
    }

    // MARK: - Settings

    func testOpenSettingsPassesThePage() {
        let services = makeServices()
        services.openSettings(page: IntentSettingsPage.models.page)
        services.openSettings(page: nil)
        XCTAssertEqual(openedPages, [.models, nil])
    }
}
