import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

// MARK: - Resolution

final class StyleResolutionTests: XCTestCase {
    private let chrome = "com.google.Chrome"

    private func style(_ bundleID: String, host: String? = nil, overrides: [AppWritingStyle] = [],
                       globalDefault: WritingStyle = .automatic) -> WritingStyle {
        WritingStyleResolver.style(bundleID: bundleID, host: host, overrides: overrides, globalDefault: globalDefault)
    }

    func testBuiltInAppsHaveTheirStyles() {
        XCTAssertEqual(style("com.apple.MobileSMS"), .casual)
        XCTAssertEqual(style("net.whatsapp.WhatsApp"), .casual)
        XCTAssertEqual(style("com.hnc.Discord"), .casual)
        XCTAssertEqual(style("ru.keepcoder.Telegram"), .casual)
        XCTAssertEqual(style("org.whispersystems.signal-desktop"), .casual)
        XCTAssertEqual(style("com.apple.mail"), .professional)
        XCTAssertEqual(style("com.microsoft.Outlook"), .professional)
        XCTAssertEqual(style("com.tinyspeck.slackmacgap"), .short)
        XCTAssertEqual(style("com.microsoft.teams2"), .short)
    }

    func testEveryBuiltInAppHasAName() {
        XCTAssertEqual(Set(WritingStyleDefaults.appNames.keys), Set(WritingStyleDefaults.apps.keys))
    }

    /// Old and new Teams, WhatsApp and Telegram can be installed side by side: each row needs its own name.
    func testEveryBuiltInAppHasItsOwnName() {
        let names = Array(WritingStyleDefaults.appNames.values)
        XCTAssertEqual(Set(names).count, names.count, "\(names.sorted())")
        let rows = WritingStyleEditing.rows(overrides: [], installed: Set(WritingStyleDefaults.apps.keys))
        XCTAssertEqual(Set(rows.map(\.name)).count, rows.count, "\(rows.map(\.name))")
        XCTAssertEqual(WritingStyleDefaults.appNames["com.microsoft.teams2"], "Microsoft Teams")
        XCTAssertEqual(WritingStyleDefaults.appNames["net.whatsapp.WhatsApp"], "WhatsApp")
        XCTAssertEqual(WritingStyleDefaults.appNames["ru.keepcoder.Telegram"], "Telegram")
    }

    func testAnUnknownAppGetsTheGlobalDefault() {
        XCTAssertEqual(style("com.apple.TextEdit"), .automatic)
        XCTAssertEqual(style("com.apple.TextEdit", globalDefault: .short), .short)
        XCTAssertEqual(style("com.apple.TextEdit", host: nil, globalDefault: .casual), .casual)
    }

    func testABuiltInAppBeatsTheGlobalDefault() {
        XCTAssertEqual(style("com.apple.mail", globalDefault: .casual), .professional)
    }

    func testASiteBeatsTheBrowsersOwnStyle() {
        XCTAssertEqual(style(chrome, host: "mail.google.com", globalDefault: .casual), .professional)
        XCTAssertEqual(style(chrome, host: "outlook.live.com"), .professional)
        XCTAssertEqual(style(chrome, host: "outlook.office.com"), .professional)
        XCTAssertEqual(style(chrome, host: "outlook.office365.com"), .professional)
        XCTAssertEqual(style(chrome, host: "example.com", globalDefault: .casual), .casual, "any other site: the default")
    }

    func testASiteBeatsABuiltInApp() {
        // An app with a built-in style that shows a web page (a web view inside Slack, say) follows the site.
        XCTAssertEqual(style("com.tinyspeck.slackmacgap", host: "mail.google.com"), .professional)
    }

    func testTheUsersAppChoiceBeatsEverything() {
        let overrides = [AppWritingStyle(bundleID: chrome, name: "Chrome", style: .short)]
        XCTAssertEqual(style(chrome, host: "mail.google.com", overrides: overrides, globalDefault: .casual), .short)
        let mail = [AppWritingStyle(bundleID: "com.apple.mail", name: "Mail", style: .casual)]
        XCTAssertEqual(style("com.apple.mail", overrides: mail), .casual)
    }

    func testAnExplicitAutomaticBeatsTheBuiltInStyle() {
        let overrides = [AppWritingStyle(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", style: .automatic)]
        XCTAssertEqual(style("com.tinyspeck.slackmacgap", overrides: overrides, globalDefault: .casual), .automatic)
    }

    func testAnAppAddedWithNoStyleHasNoSay() {
        let added = [AppWritingStyle(bundleID: chrome, name: "Google Chrome", style: nil)]
        XCTAssertEqual(style(chrome, host: "mail.google.com", overrides: added, globalDefault: .casual), .professional)
        XCTAssertEqual(style(chrome, host: "example.com", overrides: added, globalDefault: .casual), .casual)
        let slack = [AppWritingStyle(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", style: nil)]
        XCTAssertEqual(style("com.tinyspeck.slackmacgap", overrides: slack, globalDefault: .casual), .short)
    }

    func testAnOverrideForAnotherAppChangesNothing() {
        let overrides = [AppWritingStyle(bundleID: "com.apple.mail", name: "Mail", style: .casual)]
        XCTAssertEqual(style("com.microsoft.Outlook", overrides: overrides), .professional)
    }

    func testHostMatching() {
        XCTAssertEqual(WritingStyleResolver.siteStyle(for: "mail.google.com"), .professional)
        XCTAssertEqual(WritingStyleResolver.siteStyle(for: "MAIL.Google.com"), .professional, "case does not matter")
        XCTAssertEqual(WritingStyleResolver.siteStyle(for: "sub.outlook.office.com"), .professional, "subdomains count")
        XCTAssertNil(WritingStyleResolver.siteStyle(for: "xmail.google.com"), "only whole labels")
        XCTAssertNil(WritingStyleResolver.siteStyle(for: "google.com"), "a parent domain is not the site")
        XCTAssertNil(WritingStyleResolver.siteStyle(for: "mail.google.com.example.org"))
        XCTAssertNil(WritingStyleResolver.siteStyle(for: ""))
        XCTAssertNil(WritingStyleResolver.siteStyle(for: nil))
    }
}

// MARK: - Prompt

final class StylePromptTests: XCTestCase {
    private func request(_ prefix: String, style: WritingStyle = .automatic, suffix: String = "",
                         phrases: [String] = []) -> CompletionRequest {
        CompletionRequest(prefix: prefix, suffix: suffix, context: nil, vocabulary: [], phrases: phrases,
                          maxWords: 6, appName: "Mail", writerName: "", writingStyle: style)
    }

    func testTheExactToneLines() {
        XCTAssertNil(WritingStyle.automatic.promptLine)
        XCTAssertEqual(WritingStyle.casual.promptLine, "Tone: casual and relaxed, like a message to a friend.")
        XCTAssertEqual(WritingStyle.professional.promptLine, "Tone: clear and professional, like a work email.")
        XCTAssertEqual(WritingStyle.short.promptLine, "Tone: brief and to the point.")
    }

    func testTheHeaderCarriesTheTone() {
        let header = PromptBuilder().header(for: request("Hi", style: .professional))
        XCTAssertEqual(header, "A person is writing the text below in Mail.\nTone: clear and professional, like a work email.\n\nText:\n")
    }

    func testAutomaticAddsNothing() {
        let plain = CompletionRequest(prefix: "Hi", suffix: "", context: nil, vocabulary: [], phrases: ["See you soon then."],
                                      maxWords: 6, appName: "Mail", writerName: "")
        XCTAssertEqual(plain.writingStyle, .automatic, "requests built without a style have none")
        let builder = PromptBuilder()
        XCTAssertEqual(builder.header(for: request("Hi", style: .automatic, phrases: ["See you soon then."])),
                       builder.header(for: plain))
        XCTAssertFalse(builder.header(for: plain).contains("Tone:"))
    }

    func testTheToneSitsAfterTheVocabularyAndBeforeTheRestOfTheLine() {
        var request = request("Hi", style: .casual, suffix: "see you", phrases: ["Sounds good to me."])
        request.vocabulary = ["Tabbit"]
        let lines = PromptBuilder().header(for: request).components(separatedBy: "\n")
        let vocabulary = lines.firstIndex { $0.hasPrefix("Names and terms the writer uses:") }
        let tone = lines.firstIndex { $0 == "Tone: casual and relaxed, like a message to a friend." }
        let rest = lines.firstIndex { $0.hasPrefix("The current line continues") }
        XCTAssertNotNil(vocabulary)
        XCTAssertNotNil(tone)
        XCTAssertNotNil(rest)
        XCTAssertEqual(tone, vocabulary.map { $0 + 1 })
        XCTAssertEqual(rest, tone.map { $0 + 1 })
    }

    func testTheHeaderStaysTheSameWhileTyping() {
        let builder = PromptBuilder()
        let headers = ["Hey", "Hey there", "Hey there, are you free tonight"].map {
            builder.completionPrompt(for: request($0, style: .casual)).header
        }
        XCTAssertEqual(Set(headers).count, 1)
        XCTAssertTrue(headers[0].contains("Tone: casual"))
    }

    func testChatBackendsReadTheToneThroughTheHeader() {
        // Apple Intelligence sends `header + typedText`; the tone is in the header, like the phrases.
        let prompt = PromptBuilder().completionPrompt(for: request("Thanks for", style: .short))
        XCTAssertTrue((prompt.header + prompt.typedText).contains("Tone: brief and to the point."))
    }
}

// MARK: - Preferences

@MainActor
final class StylePreferencesTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "StylePreferencesTests-\(UUID().uuidString)")!
    }

    func testDefaultsAreAutomaticWithNoAppsStored() {
        let prefs = Preferences(defaults: makeDefaults())
        XCTAssertEqual(prefs.writingStyleDefault, .automatic)
        XCTAssertEqual(prefs.writingStyleApps, [])
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.apple.mail", host: nil), .professional)
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.apple.TextEdit", host: nil), .automatic)
    }

    func testStylesPersist() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.writingStyleDefault = .casual
        prefs.setWritingStyle(.short, for: BlockedApp(bundleID: "com.apple.Notes", name: "Notes"))
        prefs.setWritingStyle(.automatic, for: BlockedApp(bundleID: "com.apple.mail", name: "Mail"))

        let reloaded = Preferences(defaults: defaults)
        XCTAssertEqual(reloaded.writingStyleDefault, .casual)
        XCTAssertEqual(reloaded.writingStyleApps, [
            AppWritingStyle(bundleID: "com.apple.Notes", name: "Notes", style: .short),
            AppWritingStyle(bundleID: "com.apple.mail", name: "Mail", style: .automatic),
        ])
        XCTAssertEqual(reloaded.writingStyle(forBundleID: "com.apple.mail", host: nil), .automatic)
        XCTAssertEqual(reloaded.writingStyle(forBundleID: "com.apple.Notes", host: nil), .short)
        XCTAssertEqual(reloaded.writingStyle(forBundleID: "com.apple.TextEdit", host: nil), .casual)
    }

    func testResettingForgetsTheChoice() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.setWritingStyle(.casual, for: BlockedApp(bundleID: "com.apple.mail", name: "Mail"))
        prefs.resetWritingStyle(bundleID: "com.apple.mail")
        XCTAssertEqual(Preferences(defaults: defaults).writingStyleApps, [])
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.apple.mail", host: nil), .professional)
    }

    func testPickingABuiltInAppsOwnStyleForgetsTheChoice() {
        let prefs = Preferences(defaults: makeDefaults())
        let slack = BlockedApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
        prefs.setWritingStyle(.casual, for: slack)
        XCTAssertEqual(prefs.writingStyleApps.map(\.style), [.casual])
        prefs.setWritingStyle(.short, for: slack)
        XCTAssertEqual(prefs.writingStyleApps, [], "back to the built-in style, nothing to reset")
    }

    func testChangingAnAppAgainUpdatesItsEntry() {
        let prefs = Preferences(defaults: makeDefaults())
        let notes = BlockedApp(bundleID: "com.apple.Notes", name: "Notes")
        prefs.setWritingStyle(.casual, for: notes)
        prefs.setWritingStyle(.professional, for: notes)
        XCTAssertEqual(prefs.writingStyleApps, [AppWritingStyle(bundleID: "com.apple.Notes", name: "Notes", style: .professional)])
    }

    /// Adding an app on the Style page picks no style: a browser keeps Gmail Professional, and an added app keeps
    /// following the default style when it changes.
    func testAddingAnAppChangesNothingUntilAStyleIsPicked() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.writingStyleDefault = .casual
        prefs.addWritingStyleApp(BlockedApp(bundleID: "com.google.Chrome", name: "Google Chrome"))
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.google.Chrome", host: "mail.google.com"), .professional)
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.google.Chrome", host: nil), .casual)

        prefs.writingStyleDefault = .automatic
        prefs.addWritingStyleApp(BlockedApp(bundleID: "com.apple.Notes", name: "Notes"))
        prefs.writingStyleDefault = .professional
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.apple.Notes", host: nil), .professional,
                       "follows the default, not the one it was added under")

        let reloaded = Preferences(defaults: defaults)
        XCTAssertEqual(reloaded.writingStyleApps.map(\.bundleID), ["com.google.Chrome", "com.apple.Notes"])
        XCTAssertEqual(reloaded.writingStyleApps.map(\.style), [nil, nil])
        XCTAssertEqual(reloaded.writingStyle(forBundleID: "com.google.Chrome", host: "mail.google.com"), .professional)

        let rows = WritingStyleEditing.rows(overrides: reloaded.writingStyleApps, installed: [],
                                            globalDefault: reloaded.writingStyleDefault)
        XCTAssertEqual(rows.map(\.name), ["Google Chrome", "Notes"])
        XCTAssertEqual(rows.map(\.style), [.professional, .professional], "shows the default it follows")
        XCTAssertTrue(rows.allSatisfy { !$0.isOverridden && $0.action == .remove })

        reloaded.setWritingStyle(.short, for: BlockedApp(bundleID: "com.apple.Notes", name: "Notes"))
        XCTAssertEqual(reloaded.writingStyle(forBundleID: "com.apple.Notes", host: nil), .short, "a picked style wins")
        reloaded.addWritingStyleApp(BlockedApp(bundleID: "com.apple.Notes", name: "Notes"))
        XCTAssertEqual(reloaded.writingStyle(forBundleID: "com.apple.Notes", host: nil), .short, "adding again keeps it")
    }

    func testAnUnknownDefaultReadsAsAutomatic() {
        let defaults = makeDefaults()
        defaults.set("pirate", forKey: "writingStyleDefault")
        XCTAssertEqual(Preferences(defaults: defaults).writingStyleDefault, .automatic)
    }

    func testAnUnknownAppStyleSkipsOnlyThatEntry() {
        let defaults = makeDefaults()
        let json = """
        [{"bundleID":"com.apple.Notes","name":"Notes","style":"casual"},
         {"bundleID":"com.example.Future","name":"Future","style":"pirate"},
         {"bundleID":"com.apple.mail","name":"Mail","style":"automatic"},
         {"bundleID":"com.example.Broken","name":"Broken"},
         {"bundleID":"com.apple.Notes","name":"Notes again","style":"short"}]
        """
        defaults.set(Data(json.utf8), forKey: "writingStyleApps")
        XCTAssertEqual(Preferences(defaults: defaults).writingStyleApps, [
            AppWritingStyle(bundleID: "com.apple.Notes", name: "Notes", style: .casual),
            AppWritingStyle(bundleID: "com.apple.mail", name: "Mail", style: .automatic),
        ])
    }

    func testBrokenStoredAppsReadAsEmpty() {
        XCTAssertEqual(Preferences.decodeWritingStyleApps(nil), [])
        XCTAssertEqual(Preferences.decodeWritingStyleApps(Data("not json".utf8)), [])
        XCTAssertEqual(Preferences.decodeWritingStyleApps(Data("{\"a\":1}".utf8)), [])
    }

    func testTheResolverUsesTheHost() {
        let prefs = Preferences(defaults: makeDefaults())
        prefs.writingStyleDefault = .casual
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.apple.Safari", host: "mail.google.com"), .professional)
        XCTAssertEqual(prefs.writingStyle(forBundleID: "com.apple.Safari", host: "news.example.com"), .casual)
    }
}

// MARK: - Style page

final class StyleEditingTests: XCTestCase {
    func testInstalledBuiltInAppsAreListedSortedByName() {
        let rows = WritingStyleEditing.rows(overrides: [],
                                            installed: ["com.tinyspeck.slackmacgap", "com.apple.mail", "com.apple.MobileSMS"])
        XCTAssertEqual(rows.map(\.name), ["Mail", "Messages", "Slack"])
        XCTAssertEqual(rows.map(\.style), [.professional, .casual, .short])
        XCTAssertTrue(rows.allSatisfy { $0.isBuiltIn && !$0.isOverridden && $0.action == .none })
    }

    func testAppsThatAreNotInstalledOrNotBuiltInAreLeftOut() {
        XCTAssertEqual(WritingStyleEditing.rows(overrides: [], installed: []), [])
        XCTAssertEqual(WritingStyleEditing.rows(overrides: [], installed: ["com.apple.TextEdit"]), [])
    }

    func testAChangedBuiltInAppShowsResetToItsStyle() {
        let rows = WritingStyleEditing.rows(
            overrides: [AppWritingStyle(bundleID: "com.apple.mail", name: "Mail", style: .automatic)],
            installed: ["com.apple.mail"])
        XCTAssertEqual(rows.count, 1, "listed once")
        XCTAssertEqual(rows[0].style, .automatic)
        XCTAssertTrue(rows[0].isOverridden)
        XCTAssertEqual(rows[0].action, .reset(to: .professional))
    }

    func testAnAppTheUserAddedCanBeRemoved() {
        let rows = WritingStyleEditing.rows(
            overrides: [AppWritingStyle(bundleID: "com.apple.Notes", name: "Notes", style: .short)],
            installed: ["com.apple.mail"])
        XCTAssertEqual(rows.map(\.name), ["Mail", "Notes"])
        XCTAssertEqual(rows[1].action, .remove)
        XCTAssertFalse(rows[1].isBuiltIn)
    }

    func testAChangedBuiltInAppIsListedEvenWhenNotInstalled() {
        let rows = WritingStyleEditing.rows(
            overrides: [AppWritingStyle(bundleID: "ru.keepcoder.Telegram", name: "Telegram Lite", style: .short)],
            installed: [])
        XCTAssertEqual(rows.map(\.name), ["Telegram"], "the built-in name")
        XCTAssertEqual(rows[0].action, .reset(to: .casual))
    }

    func testSettingAStyle() {
        let notes = BlockedApp(bundleID: "com.apple.Notes", name: "Notes")
        var list = WritingStyleEditing.setting(.casual, for: notes, in: [])
        XCTAssertEqual(list, [AppWritingStyle(bundleID: "com.apple.Notes", name: "Notes", style: .casual)])
        list = WritingStyleEditing.setting(.automatic, for: notes, in: list)
        XCTAssertEqual(list.map(\.style), [.automatic], "an explicit Automatic is kept for any app")
        let mail = BlockedApp(bundleID: "com.apple.mail", name: "Mail")
        list = WritingStyleEditing.setting(.short, for: mail, in: list)
        XCTAssertEqual(list.count, 2)
        list = WritingStyleEditing.setting(.professional, for: mail, in: list)
        XCTAssertEqual(list.map(\.bundleID), ["com.apple.Notes"], "Mail back to its own style")
    }

    func testThePageAndSearch() {
        XCTAssertEqual(SettingsPage.style.title, "Style")
        XCTAssertEqual(SettingsPage.style.symbol, "text.bubble")
        XCTAssertEqual(SettingsPage.allCases.firstIndex(of: .style), 2, "right after Statistics")
        XCTAssertTrue(SettingsSearchIndex.search("tone").contains { $0.page == .style })
        XCTAssertTrue(SettingsSearchIndex.search("whatsapp").contains { $0.page == .style })
        XCTAssertEqual(IntentSettingsPage.style.page, .style)
    }

    func testEveryStyleHasWords() {
        for style in WritingStyle.allCases {
            XCTAssertFalse(style.title.isEmpty)
            XCTAssertFalse(style.subtitle.isEmpty)
        }
        XCTAssertEqual(WritingStyle.allCases, [.automatic, .casual, .professional, .short])
    }
}

// MARK: - Renders

/// Review renders of the Style page in light and dark, when TABBIT_RENDER_STYLE names a folder (pass it to
/// xcodebuild as TEST_RUNNER_TABBIT_RENDER_STYLE=<folder>).
@MainActor
final class StylePageRenderTests: XCTestCase {
    func testWritesStylePageRendersWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_RENDER_STYLE"] else {
            throw XCTSkip("set TABBIT_RENDER_STYLE=/some/folder to write Style page review PNGs")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let prefs = Preferences(defaults: UserDefaults(suiteName: "StylePageRenderTests-\(UUID().uuidString)")!)
        prefs.writingStyleDefault = .casual
        prefs.setWritingStyle(.automatic, for: BlockedApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack"))
        prefs.setWritingStyle(.professional, for: BlockedApp(bundleID: "com.apple.Notes", name: "Notes"))
        let installed: Set<String> = ["com.apple.MobileSMS", "com.apple.mail", "com.tinyspeck.slackmacgap",
                                      "com.hnc.Discord", "com.microsoft.teams2", "net.whatsapp.WhatsApp",
                                      "com.microsoft.Outlook"]
        let empty = Preferences(defaults: UserDefaults(suiteName: "StylePageRenderTests-\(UUID().uuidString)")!)

        let shots: [(String, Preferences, Set<String>)] = [("filled", prefs, installed), ("empty", empty, [])]
        for (name, preferences, apps) in shots {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = StylePage(preferences: preferences, installed: apps)
                    .frame(width: 632, height: 720)
                    .background(Theme.canvas)
                let data = try XCTUnwrap(Self.png(of: view, size: CGSize(width: 632, height: 720), appearance: appearance))
                try data.write(to: url.appendingPathComponent("style-\(name)-\(suffix).png"))
            }
        }
    }

    /// Draws through AppKit (an offscreen window), so the native pickers and menus show as they do on screen.
    private static func png<V: View>(of view: V, size: CGSize, appearance: NSAppearance.Name) -> Data? {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
