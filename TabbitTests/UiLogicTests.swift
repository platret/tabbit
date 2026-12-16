import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Tabbit

@MainActor
final class UiNavigationTests: XCTestCase {
    func testHistoryBackAndForward() {
        let navigator = SettingsNavigator()
        XCTAssertEqual(navigator.current, .general)
        XCTAssertFalse(navigator.canGoBack)

        navigator.go(to: .models)
        navigator.go(to: .keyboard)
        XCTAssertTrue(navigator.canGoBack)
        XCTAssertFalse(navigator.canGoForward)

        navigator.goBack()
        XCTAssertEqual(navigator.current, .models)
        navigator.goBack()
        XCTAssertEqual(navigator.current, .general)
        XCTAssertFalse(navigator.canGoBack)
        navigator.goBack()
        XCTAssertEqual(navigator.current, .general, "going back past the start does nothing")

        navigator.goForward()
        XCTAssertEqual(navigator.current, .models)
        XCTAssertTrue(navigator.canGoForward)
    }

    func testNewPageClearsForwardHistoryAndSamePageIsIgnored() {
        let navigator = SettingsNavigator()
        navigator.go(to: .models)
        navigator.goBack()
        XCTAssertTrue(navigator.canGoForward)

        navigator.go(to: .about)
        XCTAssertFalse(navigator.canGoForward)

        navigator.go(to: .about)
        navigator.goBack()
        XCTAssertEqual(navigator.current, .general, "re-opening the current page adds no history entry")
    }
}

final class UiSearchIndexTests: XCTestCase {
    func testEmptyQueryFindsNothing() {
        XCTAssertTrue(SettingsSearchIndex.search("").isEmpty)
        XCTAssertTrue(SettingsSearchIndex.search("   ").isEmpty)
    }

    func testFindsByTitlePrefixCaseInsensitive() {
        let results = SettingsSearchIndex.search("TRIG")
        XCTAssertEqual(results.first?.title, "Trigger delay")
        XCTAssertEqual(results.first?.page, .general)
    }

    func testFindsByKeyword() {
        XCTAssertTrue(SettingsSearchIndex.search("gguf").contains { $0.page == .models })
        XCTAssertTrue(SettingsSearchIndex.search("terminal").contains { $0.title == "Blocked apps" })
        XCTAssertTrue(SettingsSearchIndex.search("llama.cpp").contains { $0.title == "Credits" })
    }

    func testAllWordsMustMatchAndTitleHitsComeFirst() {
        let entries = [
            SettingsSearchEntry(title: "Alpha", page: .about, keywords: ["screen"]),
            SettingsSearchEntry(title: "Screen Recording", page: .permissions),
            SettingsSearchEntry(title: "Screen size", page: .general),
        ]
        XCTAssertEqual(SettingsSearchIndex.search("screen", in: entries).map(\.title),
                       ["Screen Recording", "Screen size", "Alpha"])
        XCTAssertEqual(SettingsSearchIndex.search("screen rec", in: entries).map(\.title), ["Screen Recording"])
        XCTAssertTrue(SettingsSearchIndex.search("recording size", in: entries).isEmpty)
    }

    func testEveryPageIsReachableFromSearch() {
        let pages = Set(SettingsSearchIndex.entries.map(\.page))
        XCTAssertEqual(pages, Set(SettingsPage.allCases))
    }

    func testFindsTranslateAndTheArrowKeys() {
        XCTAssertTrue(SettingsSearchIndex.search("translate").contains { $0.title == "Rewrite selected text" })
        XCTAssertTrue(SettingsSearchIndex.search("arrow").contains { $0.title == "Accept with arrow keys" && $0.page == .keyboard })
    }
}

final class UiActivityStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOnShowsWordsToday() {
        let status = ActivityStatus.make(suggestionsEnabled: true, pausedUntil: nil, wordsToday: 2, now: now)
        XCTAssertEqual(status.state, .on)
        XCTAssertEqual(status.summary, "On · 2 words today")
        XCTAssertEqual(status.headline, "Tabbit is on")
    }

    func testSingularWord() {
        XCTAssertEqual(ActivityStatus.wordsTodayText(1), "1 word today")
        XCTAssertEqual(ActivityStatus.wordsTodayText(0), "0 words today")
    }

    func testPausedUntilFutureDate() {
        let until = now.addingTimeInterval(600)
        let status = ActivityStatus.make(suggestionsEnabled: true, pausedUntil: until, wordsToday: 5, now: now,
                                         formatTime: { _ in "3:15 PM" })
        XCTAssertEqual(status.state, .paused)
        XCTAssertEqual(status.summary, "Paused until 3:15 PM")
        XCTAssertEqual(status.headline, "Tabbit is paused")
    }

    func testExpiredPauseCountsAsOn() {
        let status = ActivityStatus.make(suggestionsEnabled: true, pausedUntil: now.addingTimeInterval(-1),
                                         wordsToday: 0, now: now)
        XCTAssertEqual(status.state, .on)
    }

    func testDisabledWinsOverPause() {
        let status = ActivityStatus.make(suggestionsEnabled: false, pausedUntil: now.addingTimeInterval(600),
                                         wordsToday: 9, now: now)
        XCTAssertEqual(status.state, .off)
        XCTAssertEqual(status.summary, "Off")
        XCTAssertEqual(status.headline, "Tabbit is off")
    }

    func testPauseDurations() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 22, minute: 40))!

        XCTAssertEqual(PauseOption.fifteenMinutes.resumeDate(from: start, calendar: calendar).timeIntervalSince(start), 900)
        XCTAssertEqual(PauseOption.oneHour.resumeDate(from: start, calendar: calendar).timeIntervalSince(start), 3600)
        XCTAssertEqual(PauseOption.fourHours.resumeDate(from: start, calendar: calendar).timeIntervalSince(start), 14_400)
        XCTAssertEqual(PauseOption.untilTomorrow.resumeDate(from: start, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 15)))
    }
}

final class UiBlocklistEditingTests: XCTestCase {
    func testNormalizesHosts() {
        XCTAssertEqual(BlocklistEditing.normalizedHost(from: "https://Mail.Google.com/mail/u/0"), "mail.google.com")
        XCTAssertEqual(BlocklistEditing.normalizedHost(from: "  www.example.com  "), "example.com")
        XCTAssertEqual(BlocklistEditing.normalizedHost(from: "news.ycombinator.com:443"), "news.ycombinator.com")
        XCTAssertEqual(BlocklistEditing.normalizedHost(from: "example.com."), "example.com")
        XCTAssertEqual(BlocklistEditing.normalizedHost(from: "localhost"), "localhost")
    }

    func testRejectsNonHosts() {
        XCTAssertNil(BlocklistEditing.normalizedHost(from: ""))
        XCTAssertNil(BlocklistEditing.normalizedHost(from: "not a site"))
        XCTAssertNil(BlocklistEditing.normalizedHost(from: "intranet"))
        XCTAssertNil(BlocklistEditing.normalizedHost(from: "exa_mple.com"))
        XCTAssertNil(BlocklistEditing.normalizedHost(from: "-bad.com"))
        XCTAssertNil(BlocklistEditing.normalizedHost(from: "a..com"))
    }

    func testAddingSitesSkipsCoveredHosts() {
        let sites = ["google.com"]
        XCTAssertEqual(BlocklistEditing.adding(host: "mail.google.com", to: sites), ["google.com"])
        XCTAssertEqual(BlocklistEditing.adding(host: "google.com", to: sites), ["google.com"])
        XCTAssertEqual(BlocklistEditing.adding(host: "example.com", to: sites), ["google.com", "example.com"])
    }

    func testUnblockingRemovesParentDomainsToo() {
        let sites = ["google.com", "mail.google.com", "example.com"]
        XCTAssertEqual(BlocklistEditing.removingBlocks(covering: "mail.google.com", from: sites), ["example.com"])
        XCTAssertEqual(BlocklistEditing.removingBlocks(covering: "notgoogle.com", from: sites), sites)
    }

    func testAppsAreUniqueByBundleID() {
        let terminal = BlockedApp(bundleID: "com.apple.Terminal", name: "Terminal")
        let apps = BlocklistEditing.adding(terminal, to: [terminal])
        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(BlocklistEditing.removing(bundleID: "com.apple.Terminal", from: apps), [])
    }
}

final class UiKeyboardTests: XCTestCase {
    func testCapLabelsForDefaults() {
        XCTAssertEqual(KeyComboFormatter.capLabels(for: .tab, character: { _ in nil }), ["Tab"])
        XCTAssertEqual(KeyComboFormatter.capLabels(for: .grave, character: { _ in "`" }), ["`"])
    }

    func testCapLabelsOrderModifiersLikeMacOS() {
        let flags: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: flags.rawValue)
        XCTAssertEqual(KeyComboFormatter.capLabels(for: combo, character: { _ in "k" }), ["⌃", "⌥", "⇧", "⌘", "K"])
    }

    func testUnknownKeyFallsBackToCode() {
        XCTAssertEqual(KeyComboFormatter.keyLabel(200, character: { _ in nil }), "Key 200")
    }

    func testRecordingRules() {
        XCTAssertEqual(KeyRecordingRules.outcome(keyCode: UInt16(kVK_Escape), modifiers: []), .cancel)
        XCTAssertEqual(KeyRecordingRules.outcome(keyCode: UInt16(kVK_Delete), modifiers: []), .restoreDefault)
        XCTAssertEqual(KeyRecordingRules.outcome(keyCode: UInt16(kVK_ANSI_A), modifiers: []), .rejected)
        XCTAssertEqual(KeyRecordingRules.outcome(keyCode: UInt16(kVK_ANSI_A), modifiers: .shift), .rejected)
        XCTAssertEqual(KeyRecordingRules.outcome(keyCode: UInt16(kVK_Space), modifiers: []), .rejected)
        XCTAssertEqual(KeyRecordingRules.outcome(keyCode: UInt16(kVK_Tab), modifiers: [.capsLock]), .record(.tab))

        let optionA = KeyRecordingRules.outcome(keyCode: UInt16(kVK_ANSI_A), modifiers: .option)
        XCTAssertEqual(optionA, .record(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: NSEvent.ModifierFlags.option.rawValue)))
        XCTAssertEqual(KeyRecordingRules.outcome(keyCode: UInt16(kVK_Escape), modifiers: .option),
                       .record(KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: NSEvent.ModifierFlags.option.rawValue)))
    }

    func testAssigningTheOtherAcceptKeySwapsThem() {
        let keys = AcceptKeys(word: .tab, all: .grave)
        XCTAssertEqual(keys.assigning(.grave, to: .word), AcceptKeys(word: .grave, all: .tab))
        XCTAssertEqual(keys.assigning(.tab, to: .all), AcceptKeys(word: .grave, all: .tab))

        let f5 = KeyCombo(keyCode: UInt16(kVK_F5), modifiers: 0)
        XCTAssertEqual(keys.assigning(f5, to: .word), AcceptKeys(word: f5, all: .grave))
    }
}

final class UiOnboardingTests: XCTestCase {
    func testStepsRunInOrder() {
        XCTAssertNil(OnboardingStep.welcome.previous)
        XCTAssertEqual(OnboardingStep.welcome.next, .name)
        XCTAssertEqual(OnboardingStep.name.next, .permissions)
        XCTAssertEqual(OnboardingStep.tryIt.next, .done)
        XCTAssertNil(OnboardingStep.done.next)
    }

    func testRecommendedModelPrefersRecommendedLocalModel() {
        func model(_ id: String, provider: ProviderKind, recommended: Bool) -> ModelEntry {
            ModelEntry(id: id, name: id, vendor: .google, provider: provider, detail: "", sizeBytes: 1,
                       fileName: "\(id).gguf", downloadURL: nil, recommended: recommended)
        }
        let catalog = [
            model("apple", provider: .apple, recommended: true),
            model("small", provider: .llama, recommended: false),
            model("gemma", provider: .llama, recommended: true),
        ]
        XCTAssertEqual(OnboardingModelChoice.recommended(in: catalog)?.id, "gemma")
        XCTAssertEqual(OnboardingModelChoice.recommended(in: Array(catalog.prefix(2)))?.id, "small")
        XCTAssertNil(OnboardingModelChoice.recommended(in: []))
    }
}

final class UiAboutTests: XCTestCase {
    func testDisplayAddress() {
        XCTAssertEqual(AboutPage.displayAddress(URL(string: "https://github.com/tabbit-app")!), "github.com/tabbit-app")
        XCTAssertEqual(AboutPage.displayAddress(URL(string: "https://tabbit.app/")!), "tabbit.app")
    }
}
