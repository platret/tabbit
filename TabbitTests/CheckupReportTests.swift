import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// The "Not working here?" report: what it says, and above all what it never says (anything from the field,
/// its window or its page).
@MainActor
final class CheckupReportTests: XCTestCase {
    private let before = "My secret plan is to buy the red house on Elm Street"
    private let selected = " and paint it blue"
    private let after = " next spring."
    private let secrets = ["secret plan", "Elm Street", "paint it blue", "next spring", "Secret Window",
                           "secret.example.com", "example.com", "secret"]

    private func field(secure: Bool = false, host: String? = "secret.example.com",
                       caret: CGRect? = CGRect(x: 10, y: 10, width: 1, height: 16)) -> FieldSnapshot {
        var field = FieldSnapshot(
            appBundleID: "com.example.chat", appName: "Chat", pid: 4242, element: AXUIElementCreateApplication(4242),
            textBeforeCaret: before, textAfterCaret: after, selectedText: selected,
            caretRect: caret, fieldFrame: CGRect(x: 0, y: 0, width: 400, height: 30),
            fontSize: 13, isSecure: secure, browserHost: host, windowTitle: "Secret Window")
        field.caretSource = .textMarker
        return field
    }

    private func probe(_ field: FieldSnapshot?, blocked: Set<String> = []) -> FocusProbe {
        FocusProbe.from(field: field, role: "AXTextArea", subrole: nil, isEditable: true, hasSelectedRange: true,
                        isBlockedHost: { blocked.contains($0) })
    }

    private func snapshot(_ probe: FocusProbe, appName: String = "Chat") -> DiagnosticSnapshot {
        DiagnosticSnapshot(
            tabbitVersion: "0.3.0", tabbitBuild: "30", macOSVersion: "Version 26.1 (Build 25B78)",
            macModel: "Mac14,2", architecture: "arm64", appName: appName, bundleID: "com.example.chat",
            appVersion: "4.2", family: .electron, probe: probe, appBlocked: false, suggestionsOn: true,
            provider: .llama, modelID: "gemma-3-1b", modelState: "ready",
            accessibilityGranted: true, inputMonitoringGranted: false)
    }

    private func queryValues(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Privacy

    func testNoTextFromTheFieldWindowOrPageReachesTheReport() {
        XCTAssertEqual(before.utf16.count, 52)
        let probe = probe(field(), blocked: ["secret.example.com"])
        let report = snapshot(probe)
        let text = DiagnosticReport.text(for: report)
        let url = DiagnosticReport.issueURL(for: report)
        let query = queryValues(url)
        let everything = [text, DiagnosticReport.issueTitle(for: report), url.absoluteString,
                          query["title"] ?? "", query["body"] ?? ""]
        for output in everything {
            for secret in secrets {
                XCTAssertFalse(output.localizedCaseInsensitiveContains(secret), "\(secret) leaked")
            }
        }
        // Only the length says anything about the text.
        XCTAssertTrue(text.contains("Text readable: yes (83 characters)"), text)
        XCTAssertEqual(probe.textLength, before.utf16.count + selected.utf16.count + after.utf16.count)
        XCTAssertTrue(probe.isInWebPage)
        XCTAssertTrue(probe.siteBlocked)
        XCTAssertTrue(text.contains("Site blocked: yes"))
        XCTAssertTrue(query["body"]?.contains(text) == true)
    }

    func testOnlyAccessibilityRoleNamesAreKept() {
        XCTAssertEqual(FocusProbe.roleName("AXTextArea"), "AXTextArea")
        XCTAssertEqual(FocusProbe.roleName("AXSearchField"), "AXSearchField")
        XCTAssertNil(FocusProbe.roleName("My secret plan"))
        XCTAssertNil(FocusProbe.roleName("AX secret plan"))
        XCTAssertNil(FocusProbe.roleName("AX"))
        XCTAssertNil(FocusProbe.roleName("AX" + String(repeating: "a", count: 60)))
        XCTAssertNil(FocusProbe.roleName(nil))
        let probe = FocusProbe.from(field: nil, role: "My secret plan", subrole: "AXSecureTextField",
                                    isEditable: true, hasSelectedRange: false, isBlockedHost: { _ in false })
        XCTAssertNil(probe.role)
        XCTAssertEqual(probe.subrole, "AXSecureTextField")
    }

    func testAppNamesStayOnOneLine() {
        let text = DiagnosticReport.text(for: snapshot(probe(field()), appName: "Chat\n```\nInjected: yes"))
        XCTAssertTrue(text.contains("App: Chat     Injected: yes"), text)
        XCTAssertFalse(text.contains("```"))
        XCTAssertEqual(text.components(separatedBy: "\n").count, DiagnosticReport.keys.count)
    }

    // MARK: Lines

    func testEveryKeyIsPresentInOrder() {
        let lines = DiagnosticReport.text(for: snapshot(probe(field()))).components(separatedBy: "\n")
        XCTAssertEqual(lines.map { String($0.prefix { $0 != ":" }) }, DiagnosticReport.keys)
        XCTAssertEqual(lines, [
            "Tabbit: 0.3.0 (30)",
            "macOS: Version 26.1 (Build 25B78)",
            "Mac: Mac14,2 (arm64)",
            "App: Chat",
            "Bundle ID: com.example.chat",
            "App version: 4.2",
            "Tabbit family: electron",
            "Focused element: found",
            "Role: AXTextArea",
            "Subrole: none",
            "Editable: yes",
            "Selected range: yes",
            "Text readable: yes (83 characters)",
            "Caret in text: as reported",
            "Caret: found (textMarker)",
            "Text selected: not checked",
            "Caret lookups: not tried",
            "Web accessibility: not checked",
            "Secure field: no",
            "In a web page: yes",
            "App blocked: no",
            "Site blocked: no",
            "Suggestions: on",
            "Last try: none in this app",
            "Speed: not measured yet",
            "Speed by step: not measured yet",
            "Provider: llama",
            "Model: gemma-3-1b",
            "Model state: ready",
            "Server: not used",
            "Accessibility: granted",
            "Input Monitoring: not granted",
            "Last crash: none in the last 14 days",
            "Crash place: none",
        ])
    }

    func testTheReportSaysWhyTheLastSuggestionDidNotShow() {
        var probe = probe(field())
        probe.caretCorrection = 28
        var report = snapshot(probe)
        report.lastTry = SuggestionTry(outcome: .typedTextMissing, at: Date().addingTimeInterval(-12.5))
        let text = DiagnosticReport.text(for: report)
        XCTAssertTrue(text.contains("Caret in text: corrected by 28"), text)
        XCTAssertTrue(text.contains("Last try: the typed text did not show up in the field, 12 s ago"), text)
        report.lastTry?.outcome = .rejected(.lineStart)
        XCTAssertTrue(DiagnosticReport.text(for: report).contains("Last try: not a spot for a suggestion (lineStart), 12 s ago"))
    }

    func testNothingFoundReadsAsNo() {
        var report = snapshot(FocusProbe())
        report.appVersion = nil
        report.family = .native
        report.suggestionsOn = false
        report.appBlocked = true
        let text = DiagnosticReport.text(for: report)
        for line in ["Focused element: not found", "Role: none", "Editable: no", "Selected range: no",
                     "Text readable: no", "Caret: not found", "In a web page: no", "App blocked: yes",
                     "App version: unknown", "Tabbit family: native", "Suggestions: off"] {
            XCTAssertTrue(text.contains(line), line)
        }
        report.suggestionsPaused = true
        XCTAssertTrue(DiagnosticReport.text(for: report).contains("Suggestions: paused"))
        XCTAssertEqual(DiagnosticReport.familyName(.chromiumBrowser), "chromiumBrowser")
    }

    func testCaretNotFoundWithoutACaretRect() {
        let probe = probe(field(caret: nil))
        XCTAssertNil(probe.caretSource)
        XCTAssertTrue(DiagnosticReport.text(for: snapshot(probe)).contains("Caret: not found"))
    }

    /// A report about a missing caret says which lookups were tried and how each ended.
    func testAMissingCaretComesWithItsReasons() {
        var probe = probe(field(caret: nil))
        var trace = CaretTrace()
        trace.note(.range, .rejected(.noHeight, .zero))
        trace.note(.marker, .noAnswer(AXError.cannotComplete.rawValue))
        trace.note(.line, .paused)
        probe.caretTrace = trace
        probe.hasSelection = false
        probe.webAccessibility = "asked 2 times, last 14 s ago (-25205, -25208)"
        let text = DiagnosticReport.text(for: snapshot(probe))
        for line in ["Caret: not found", "Text selected: no",
                     "Caret lookups: range 0x0 no height; marker timed out; line paused",
                     "Web accessibility: asked 2 times, last 14 s ago (-25205, -25208)"] {
            XCTAssertTrue(text.contains(line), text)
        }
        XCTAssertEqual(text.components(separatedBy: "\n").count, DiagnosticReport.keys.count)
    }

    func testSecureFieldsAreNeverCountedOrRead() {
        let probe = probe(field(secure: true))
        XCTAssertTrue(probe.isSecure)
        XCTAssertFalse(probe.textReadable)
        XCTAssertNil(probe.textLength)
        let text = DiagnosticReport.text(for: snapshot(probe))
        XCTAssertTrue(text.contains("Secure field: yes"))
        XCTAssertTrue(text.contains("Text readable: no"))
        // Secure also when the reader noted it without returning a field.
        XCTAssertTrue(FocusProbe.from(field: nil, role: "AXTextField", subrole: nil, isEditable: true,
                                      hasSelectedRange: true, isSecure: true, isBlockedHost: { _ in false }).isSecure)
    }

    func testUnreadableTextAndNoFieldStillTellTheSite() {
        let probe = FocusProbe.from(field: nil, role: "AXGroup", subrole: nil, isEditable: false,
                                    hasSelectedRange: false, host: "blocked.test", isBlockedHost: { $0 == "blocked.test" })
        XCTAssertTrue(probe.elementFound)
        XCTAssertFalse(probe.textReadable)
        XCTAssertNil(probe.textLength)
        XCTAssertTrue(probe.isInWebPage)
        XCTAssertTrue(probe.siteBlocked)
        let unreadable = FocusProbe.from(field: field(host: nil), role: "AXTextArea", subrole: nil, isEditable: true,
                                         hasSelectedRange: true, textReadable: false, isBlockedHost: { _ in true })
        XCTAssertFalse(unreadable.textReadable)
        XCTAssertNil(unreadable.textLength)
        XCTAssertFalse(unreadable.siteBlocked)
    }

    func testOneCharacterIsSingular() {
        var probe = FocusProbe(elementFound: true, textReadable: true, textLength: 1)
        XCTAssertTrue(DiagnosticReport.text(for: snapshot(probe)).contains("Text readable: yes (1 character)"))
        probe.textLength = 0
        XCTAssertTrue(DiagnosticReport.text(for: snapshot(probe)).contains("Text readable: yes (0 characters)"))
    }

    // MARK: GitHub issue

    func testIssueTitleAndURL() {
        let report = snapshot(probe(field()), appName: "Microsoft Teams")
        XCTAssertEqual(DiagnosticReport.issueTitle(for: report), "Not working in Microsoft Teams")
        let url = DiagnosticReport.issueURL(for: report)
        XCTAssertTrue(url.absoluteString.hasPrefix("https://github.com/platret/tabbit/issues/new?"), url.absoluteString)
        let query = queryValues(url)
        XCTAssertEqual(query["title"], "Not working in Microsoft Teams")
        let body = query["body"] ?? ""
        XCTAssertTrue(body.hasPrefix("### What happened?"))
        XCTAssertTrue(body.contains("### What did you expect?"))
        XCTAssertTrue(body.contains("```\n\(DiagnosticReport.text(for: report))\n```"))
        XCTAssertFalse(body.contains("…"))
    }

    func testSpecialCharactersRoundTrip() throws {
        let title = "Not working in A & B #1 + C?"
        let report = "Line: x=1&y=2 #hash +plus 100%\nÜmlaut: ä é\nLast: done"
        let url = DiagnosticReport.issueURL(title: title, report: report)
        let encoded = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
        // Only the separator between the two items is a raw "&"; "+" and "#" are always encoded.
        XCTAssertEqual(encoded.components(separatedBy: "&").count, 2)
        XCTAssertFalse(encoded.contains("+"))
        XCTAssertFalse(encoded.contains("#"))
        XCTAssertNil(url.fragment)
        let query = queryValues(url)
        XCTAssertEqual(query["title"], title)
        XCTAssertEqual(query["body"], DiagnosticReport.issueBody(report: report))
    }

    func testLongReportsAreCutAtALine() {
        let line = String(repeating: "a", count: 45) + " 1234"
        let report = Array(repeating: line, count: 400).joined(separator: "\n")
        XCTAssertEqual(report.count, 20_399)
        let url = DiagnosticReport.issueURL(title: "Not working in Chat", report: report)
        XCTAssertLessThanOrEqual(url.absoluteString.count, 6000)
        let body = queryValues(url)["body"] ?? ""
        XCTAssertTrue(body.hasPrefix("### What happened?"))
        XCTAssertTrue(body.hasSuffix("\(line)\n…\n```"), String(body.suffix(80)))
        // As many lines as fit: one more would not.
        let keptLines = body.components(separatedBy: "\n").filter { $0 == line }.count
        XCTAssertGreaterThan(keptLines, 10)
        let oneMore = Array(repeating: line, count: keptLines + 1).joined(separator: "\n") + "\n…"
        let longer = DiagnosticReport.issueURL(title: "Not working in Chat", report: oneMore, maxLength: .max)
        XCTAssertGreaterThan(longer.absoluteString.count, 6000)

        let tiny = DiagnosticReport.issueURL(title: "Not working in Chat", report: report, maxLength: 900)
        XCTAssertLessThanOrEqual(tiny.absoluteString.count, 900)
    }

    // MARK: Collector and page

    func testModelStateIsOneWordWithoutTheMessage() {
        XCTAssertEqual(DiagnosticCollector.modelState(.idle), "idle")
        XCTAssertEqual(DiagnosticCollector.modelState(.loading), "loading")
        XCTAssertEqual(DiagnosticCollector.modelState(.ready), "ready")
        XCTAssertEqual(DiagnosticCollector.modelState(.failed("/Users/me/secret.gguf is missing")), "failed")
    }

    func testMacFacts() throws {
        let model = try XCTUnwrap(DiagnosticCollector.macModel())
        XCTAssertFalse(model.isEmpty)
        XCTAssertFalse(model.contains("\0"))
        XCTAssertEqual(DiagnosticCollector.architecture, "arm64")
    }

    func testAppVersionComesFromItsInfoPlist() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("CheckupTests-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        XCTAssertNil(DiagnosticCollector.appVersion(at: app))
        let plist: NSDictionary = ["CFBundleShortVersionString": "4.41.105", "CFBundleVersion": "441105"]
        XCTAssertTrue(plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true))
        XCTAssertEqual(DiagnosticCollector.appVersion(at: app), "4.41.105")
    }

    /// No process, no focused element: an empty probe and nothing else.
    func testProbeOfAMissingAppFindsNothing() {
        XCTAssertEqual(AXFocusReader().probe(pid: 999_999, isBlockedHost: { _ in true }), FocusProbe())
    }

    // MARK: Blocked apps and sites

    /// A blocked app is left alone, the check-up too: its field's text is not read, so no length is reported.
    func testABlockedAppsTextIsNeitherReadNorCounted() throws {
        let current = NSRunningApplication.current
        let bundleID = try XCTUnwrap(current.bundleIdentifier)
        let app = MenuBarContext.FrontmostApp(bundleID: bundleID, name: "Chat")
        let preferences = Preferences(defaults: UserDefaults(suiteName: "CheckupReportTests-\(UUID().uuidString)")!)
        let permissions = PermissionsCenter(defaults: UserDefaults(suiteName: "CheckupReportTests-\(UUID().uuidString)")!,
                                            read: { _ in true })
        let focus = ProbeStandIn(field: field(host: nil))

        let open = DiagnosticCollector.collect(for: app, preferences: preferences, focus: focus, permissions: permissions)
        XCTAssertEqual(focus.appBlocked, [false])
        XCTAssertEqual(open.probe.textLength, 83, "an app that is not blocked is checked as before")

        preferences.blockedApps.append(BlockedApp(bundleID: bundleID, name: "Chat"))
        let blocked = DiagnosticCollector.collect(for: app, preferences: preferences, focus: focus, permissions: permissions)
        XCTAssertEqual(focus.appBlocked, [false, true])
        XCTAssertEqual(focus.textReads, 1, "the blocked app's text was never read")
        XCTAssertTrue(blocked.appBlocked)
        XCTAssertNil(blocked.probe.textLength)
        XCTAssertFalse(blocked.probe.textReadable)
        let text = DiagnosticReport.text(for: blocked)
        XCTAssertTrue(text.contains("Text readable: not checked (blocked)"), text)
        XCTAssertFalse(text.contains("characters"))
        XCTAssertTrue(text.contains("App blocked: yes"))
    }

    /// Settings › About me and what a field says about itself (placeholder, ids, label) stay out of the report.
    func testAboutMeNeverReachesTheReport() throws {
        let current = NSRunningApplication.current
        let app = MenuBarContext.FrontmostApp(bundleID: try XCTUnwrap(current.bundleIdentifier), name: "Chat")
        let preferences = Preferences(defaults: UserDefaults(suiteName: "CheckupReportTests-\(UUID().uuidString)")!)
        let permissions = PermissionsCenter(defaults: UserDefaults(suiteName: "CheckupReportTests-\(UUID().uuidString)")!,
                                            read: { _ in true })
        preferences.userName = "Maya Rossi"
        let details: [AboutMeDetail: String] = [
            .email: "maya.rossi@example.org", .phone: "+41 79 555 01 02", .website: "mayarossi.ch",
            .street: "Quellenweg 7", .postalCode: "3012", .city: "Bern", .country: "Switzerland",
            .company: "Rossi Atelier", .jobTitle: "Typographer",
        ]
        for (detail, value) in details { preferences.setAboutMe(value, for: detail) }
        var withHints = field(host: nil)
        withHints.hints = FieldHints(identifier: "billing_email", placeholder: "Email", label: "Where we send receipts")
        let focus = ProbeStandIn(field: withHints)

        let report = DiagnosticCollector.collect(for: app, preferences: preferences, focus: focus, permissions: permissions)
        let text = DiagnosticReport.text(for: report)
        let url = DiagnosticReport.issueURL(for: report)
        let query = queryValues(url)
        let everything = [text, DiagnosticReport.issueTitle(for: report), url.absoluteString,
                          query["title"] ?? "", query["body"] ?? ""]
        let personal = ["Maya", "Rossi", "Email", "billing_email", "Where we send receipts"] + Array(details.values)
        for output in everything {
            for value in personal {
                XCTAssertFalse(output.localizedCaseInsensitiveContains(value), "\(value) leaked")
            }
        }
        XCTAssertTrue(text.contains("Text readable: yes (83 characters)"), "the report itself is unchanged: \(text)")
    }

    func testABlockedSitesTextIsNeitherReadNorCounted() {
        let blocked: (String) -> Bool = { $0 == "secret.example.com" }
        XCTAssertFalse(FocusProbe.readsText(host: "secret.example.com", appBlocked: false, isBlockedHost: blocked))
        XCTAssertFalse(FocusProbe.readsText(host: nil, appBlocked: true, isBlockedHost: blocked))
        XCTAssertTrue(FocusProbe.readsText(host: "news.example.org", appBlocked: false, isBlockedHost: blocked))
        XCTAssertTrue(FocusProbe.readsText(host: nil, appBlocked: false, isBlockedHost: blocked))

        let focus = ProbeStandIn(field: field())
        let probe = focus.probe(pid: 4242, isBlockedHost: blocked, appBlocked: false)
        XCTAssertEqual(focus.textReads, 0)
        XCTAssertTrue(probe.textSkipped)
        XCTAssertNil(probe.textLength)
        XCTAssertTrue(probe.siteBlocked)
        let text = DiagnosticReport.text(for: snapshot(probe))
        XCTAssertTrue(text.contains("Text readable: not checked (blocked)"), text)
        XCTAssertTrue(text.contains("Site blocked: yes"))
    }

    func testASecureFieldInABlockedAppReadsAsSecure() {
        let probe = FocusProbe.from(field: field(secure: true), role: "AXTextField", subrole: nil, isEditable: true,
                                    hasSelectedRange: true, textSkipped: true, isBlockedHost: { _ in false })
        XCTAssertTrue(probe.isSecure)
        XCTAssertFalse(probe.textSkipped)
        XCTAssertTrue(DiagnosticReport.text(for: snapshot(probe)).contains("Text readable: no"))
    }

    func testTheWindowClosesWithDone() {
        XCTAssertEqual(DiagnosticReportView.closeTitle, "Done")
    }

    func testSupportRowNamesTheLastApp() {
        XCTAssertEqual(CheckupRow.subtitle(appName: "Slack"),
                       "Make a short report about Slack (no text from it), to copy or send on GitHub.")
        XCTAssertTrue(CheckupRow.subtitle(appName: nil).contains("the app you were just in"))
    }

    func testTheReportIsFoundBySearch() {
        XCTAssertEqual(SettingsSearchIndex.search("diagnostic").first?.title, "Not working here?")
        XCTAssertEqual(SettingsSearchIndex.search("not working").first?.page, .support)
    }
}

/// Stands in for `AXFocusReader`: decides like it whether the text may be read (`FocusProbe.readsText`), and
/// counts how often it was.
@MainActor
private final class ProbeStandIn: FocusProbing {
    let field: FieldSnapshot
    private(set) var appBlocked: [Bool] = []
    private(set) var textReads = 0

    init(field: FieldSnapshot) {
        self.field = field
    }

    func probe(pid: pid_t, isBlockedHost: (String) -> Bool, appBlocked: Bool) -> FocusProbe {
        self.appBlocked.append(appBlocked)
        let reads = FocusProbe.readsText(host: field.browserHost, appBlocked: appBlocked, isBlockedHost: isBlockedHost)
        if reads { textReads += 1 }
        var seen = field
        if !reads {
            seen.textBeforeCaret = ""
            seen.selectedText = ""
            seen.textAfterCaret = ""
            seen.caretRect = nil
        }
        return FocusProbe.from(field: seen, role: "AXTextArea", subrole: nil, isEditable: true, hasSelectedRange: true,
                               textReadable: reads, textSkipped: !reads, isBlockedHost: isBlockedHost)
    }
}

/// Writes review renders of the "Not working here?" window when TABBIT_CHECKUP_RENDER names a folder (pass it to
/// xcodebuild as TEST_RUNNER_TABBIT_CHECKUP_RENDER).
@MainActor
final class CheckupRenderTests: XCTestCase {
    func testWritesCheckupRendersWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_CHECKUP_RENDER"] else {
            throw XCTSkip("set TABBIT_CHECKUP_RENDER=/some/folder to write the report window PNGs")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let working = DiagnosticSnapshot(
            tabbitVersion: "0.3.0", tabbitBuild: "30", macOSVersion: "Version 26.1 (Build 25B78)",
            macModel: "Mac14,2", architecture: "arm64", appName: "Microsoft Teams", bundleID: "com.microsoft.teams2",
            appVersion: "26304.1206.5384.1209", family: .electron,
            probe: FocusProbe(elementFound: true, role: "AXTextArea", isEditable: true, hasSelectedRange: true,
                              textReadable: true, textLength: 152, caretSource: .textMarker),
            appBlocked: false, suggestionsOn: true, provider: .llama, modelID: "gemma-3-1b-it-q4", modelState: "ready",
            accessibilityGranted: true, inputMonitoringGranted: true)
        var broken = working
        broken.appName = "A Very Long App Name That Keeps Going On And On"
        broken.probe = FocusProbe()
        broken.suggestionsOn = false
        broken.suggestionsPaused = true
        broken.modelState = "failed"
        for (name, snapshot) in [("working", working), ("nothing-found", broken)] {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = DiagnosticReportView(snapshot: snapshot)
                let data = try XCTUnwrap(Self.png(of: view, size: DiagnosticReportView.size, appearance: appearance))
                try data.write(to: url.appendingPathComponent("checkup-\(name)-\(suffix).png"))
            }
        }
        // The Support page with its new row.
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let page = SupportPage().background(Theme.canvas)
            let data = try XCTUnwrap(Self.png(of: page, size: CGSize(width: 620, height: 640), appearance: appearance))
            try data.write(to: url.appendingPathComponent("support-page-\(suffix).png"))
        }
    }

    /// Draws a view in an offscreen window at 2x. `ImageRenderer` leaves scroll views empty (they are AppKit
    /// views), so this goes through a hosting view and `cacheDisplay` like the real window.
    static func png<V: View>(of view: V, size: CGSize, appearance: NSAppearance.Name) -> Data? {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let scaled = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let scaled else { return nil }
        scaled.size = size
        host.cacheDisplay(in: host.bounds, to: scaled)
        return scaled.representation(using: .png, properties: [:])
    }
}
