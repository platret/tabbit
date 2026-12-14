import ApplicationServices
import XCTest
@testable import Tabbit

private final class FakeWebReader: WebPageTextReading, @unchecked Sendable {
    let calls = ContextCallCounter()
    var result: VisibleText?
    var delay: Duration = .zero

    init(_ result: VisibleText?) { self.result = result }

    func pageText(around element: AXUIElement) async -> VisibleText? {
        calls.increment()
        if delay > .zero { try? await Task.sleep(for: delay) }
        return result
    }
}

private final class FakeScreenReader: ScreenTextReading, @unchecked Sendable {
    let calls = ContextCallCounter()
    var result: VisibleText?

    init(_ result: VisibleText?) { self.result = result }

    func screenText(for request: ScreenTextRequest) async -> VisibleText? {
        calls.increment()
        return result
    }
}

@MainActor
final class ContextServiceTests: XCTestCase {
    private var preferences: Preferences!
    private var clock: ContextTestClock!
    private var screenRecordingGranted = true

    override func setUp() async throws {
        preferences = Preferences(defaults: UserDefaults(suiteName: "ContextServiceTests-\(UUID().uuidString)")!)
        clock = ContextTestClock()
        screenRecordingGranted = true
    }

    private func makeService(web: FakeWebReader, screen: FakeScreenReader, budget: Duration = .seconds(2)) -> ContextService {
        ContextService(
            preferences: preferences,
            permissions: { [unowned self] in screenRecordingGranted },
            webReader: web,
            screenReader: screen,
            timing: ContextService.Timing(budget: budget),
            now: { [clock] in clock!.now }
        )
    }

    private func field(
        bundleID: String = "com.example.Mail",
        host: String? = nil,
        isSecure: Bool = false
    ) -> FieldSnapshot {
        FieldSnapshot(
            appBundleID: bundleID,
            appName: "Mail",
            pid: 4242,
            element: AXUIElementCreateApplication(4242),
            textBeforeCaret: "Thanks for",
            textAfterCaret: "",
            selectedText: "",
            caretRect: CGRect(x: 100, y: 500, width: 2, height: 16),
            fieldFrame: CGRect(x: 0, y: 480, width: 600, height: 200),
            fontSize: 13,
            isSecure: isSecure,
            browserHost: host,
            windowTitle: "Re: Friday launch"
        )
    }

    func testAssemblesPageTextAndSkipsTheScreenOnceItIsCached() async {
        let web = FakeWebReader(VisibleText(above: ["Can you send the deck?"]))
        let screen = FakeScreenReader(VisibleText(above: ["OCR text"]))
        let service = makeService(web: web, screen: screen)

        let first = await service.context(for: field(host: "mail.example.com"))
        XCTAssertEqual(first, """
            App: Mail
            Window: Re: Friday launch
            Page: mail.example.com
            Visible text:
            Can you send the deck?
            """)

        try? await Task.sleep(for: .milliseconds(30))
        _ = await service.context(for: field(host: "mail.example.com"))
        XCTAssertEqual(web.calls.count, 1, "repeated keystrokes in the same field are served from the cache")
        XCTAssertEqual(screen.calls.count, 1, "the screen is not read again while page text is cached")
    }

    func testFallsBackToScreenTextOutsideWebPages() async {
        let service = makeService(web: FakeWebReader(nil), screen: FakeScreenReader(VisibleText(above: ["Lunch at noon?"])))

        let context = await service.context(for: field())

        XCTAssertEqual(context, "App: Mail\nWindow: Re: Friday launch\nVisible text:\nLunch at noon?")
    }

    func testNeverRunsForSecureOrBlockedFields() async {
        let web = FakeWebReader(VisibleText(above: ["text"]))
        let screen = FakeScreenReader(VisibleText(above: ["text"]))
        let service = makeService(web: web, screen: screen)
        preferences.blockedSites = ["bank.example.com"]

        let secure = await service.context(for: field(isSecure: true))
        let blockedApp = await service.context(for: field(bundleID: "com.apple.Terminal"))
        let blockedSite = await service.context(for: field(host: "login.bank.example.com"))

        XCTAssertNil(secure)
        XCTAssertNil(blockedApp)
        XCTAssertNil(blockedSite)
        XCTAssertEqual(web.calls.count + screen.calls.count, 0)
    }

    func testRespectsPreferencesAndScreenRecordingPermission() async {
        let web = FakeWebReader(nil)
        let screen = FakeScreenReader(VisibleText(above: ["OCR text"]))
        let service = makeService(web: web, screen: screen)

        screenRecordingGranted = false
        preferences.useWebPageContext = false
        let withoutPermission = await service.context(for: field())
        XCTAssertEqual(withoutPermission, "App: Mail\nWindow: Re: Friday launch")
        XCTAssertEqual(web.calls.count, 0)
        XCTAssertEqual(screen.calls.count, 0)

        screenRecordingGranted = true
        preferences.useScreenContext = false
        _ = await service.context(for: field())
        XCTAssertEqual(screen.calls.count, 0)
    }

    func testSlowSourcesAreTimeBoxedAndFillTheCacheForTheNextCall() async {
        let web = FakeWebReader(VisibleText(above: ["Slow page text"]))
        web.delay = .milliseconds(200)
        let service = makeService(web: web, screen: FakeScreenReader(nil), budget: .milliseconds(40))

        let started = ContinuousClock.now
        let first = await service.context(for: field())
        XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(150))
        XCTAssertEqual(first, "App: Mail\nWindow: Re: Friday launch")

        try? await Task.sleep(for: .milliseconds(350))
        let second = await service.context(for: field())
        XCTAssertEqual(second, "App: Mail\nWindow: Re: Friday launch\nVisible text:\nSlow page text")
        XCTAssertEqual(web.calls.count, 1)
    }

    func testPageTextExpiresAfterFiveSeconds() async {
        let web = FakeWebReader(VisibleText(above: ["Page"]))
        let service = makeService(web: web, screen: FakeScreenReader(nil))

        _ = await service.context(for: field())
        try? await Task.sleep(for: .milliseconds(30))
        clock.advance(4)
        _ = await service.context(for: field())
        XCTAssertEqual(web.calls.count, 1)

        clock.advance(2)
        _ = await service.context(for: field())
        XCTAssertEqual(web.calls.count, 2)
    }
}
