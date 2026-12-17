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
    var delay: Duration = .zero

    init(_ result: VisibleText?) { self.result = result }

    func screenText(for request: ScreenTextRequest) async -> VisibleText? {
        calls.increment()
        if delay > .zero { try? await Task.sleep(for: delay) }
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
        XCTAssertTrue(first.isComplete)
        XCTAssertEqual(first.text, """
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

        XCTAssertEqual(context, ContextAnswer(text: "App: Mail\nWindow: Re: Friday launch\nVisible text:\nLunch at noon?"))
    }

    func testNeverRunsForSecureOrBlockedFields() async {
        let web = FakeWebReader(VisibleText(above: ["text"]))
        let screen = FakeScreenReader(VisibleText(above: ["text"]))
        let service = makeService(web: web, screen: screen)
        preferences.blockedSites = ["bank.example.com"]

        let secure = await service.context(for: field(isSecure: true))
        let blockedApp = await service.context(for: field(bundleID: "com.apple.Terminal"))
        let blockedSite = await service.context(for: field(host: "login.bank.example.com"))

        XCTAssertEqual(secure, ContextAnswer(text: nil))
        XCTAssertEqual(blockedApp, ContextAnswer(text: nil))
        XCTAssertEqual(blockedSite, ContextAnswer(text: nil))
        XCTAssertEqual(web.calls.count + screen.calls.count, 0)
    }

    func testRespectsPreferencesAndScreenRecordingPermission() async {
        let web = FakeWebReader(nil)
        let screen = FakeScreenReader(VisibleText(above: ["OCR text"]))
        let service = makeService(web: web, screen: screen)

        screenRecordingGranted = false
        preferences.useWebPageContext = false
        let withoutPermission = await service.context(for: field())
        XCTAssertEqual(withoutPermission, ContextAnswer(text: "App: Mail\nWindow: Re: Friday launch"),
                       "a source that is not asked leaves nothing to wait for")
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
        XCTAssertEqual(first, ContextAnswer(text: "App: Mail\nWindow: Re: Friday launch", isComplete: false),
                       "the page text is still loading, so asking again may bring more")

        try? await Task.sleep(for: .milliseconds(350))
        let second = await service.context(for: field())
        XCTAssertEqual(second, ContextAnswer(text: "App: Mail\nWindow: Re: Friday launch\nVisible text:\nSlow page text"))
        XCTAssertEqual(web.calls.count, 1)
    }

    func testScreenTextWhilePageTextIsStillLoadingIsPartial() async {
        let web = FakeWebReader(VisibleText(above: ["Page text"]))
        web.delay = .milliseconds(200)
        let service = makeService(web: web, screen: FakeScreenReader(VisibleText(above: ["OCR text"])),
                                  budget: .milliseconds(40))

        let first = await service.context(for: field())
        XCTAssertEqual(first, ContextAnswer(text: "App: Mail\nWindow: Re: Friday launch\nVisible text:\nOCR text",
                                            isComplete: false), "the page's own text may still replace the OCR")

        try? await Task.sleep(for: .milliseconds(350))
        let second = await service.context(for: field())
        XCTAssertEqual(second, ContextAnswer(text: "App: Mail\nWindow: Re: Friday launch\nVisible text:\nPage text"))
    }

    func testScreenStillLoadingDoesNotMatterOnceThereIsPageText() async {
        let screen = FakeScreenReader(VisibleText(above: ["OCR text"]))
        screen.delay = .milliseconds(200)
        let service = makeService(web: FakeWebReader(VisibleText(above: ["Page text"])), screen: screen,
                                  budget: .milliseconds(40))

        let answer = await service.context(for: field())

        XCTAssertEqual(answer, ContextAnswer(text: "App: Mail\nWindow: Re: Friday launch\nVisible text:\nPage text"))
    }

    // MARK: With the engine's cache in front

    func testTheEngineWaitsALittleLongerThanTheServiceTimeBox() {
        let margin = CompletionEngine.Timing().contextTimeout - ContextService.Timing().budget
        XCTAssertGreaterThanOrEqual(margin, .milliseconds(20), "a tie would lose the service's answer")
        XCTAssertLessThanOrEqual(margin, .milliseconds(50), "the first suggestion in a field must not wait much longer")
    }

    func testFirstRequestInAFieldGetsTheTimeBoxedAnswerWhileTheScreenIsSlow() async {
        let screen = FakeScreenReader(VisibleText(above: ["Lunch at noon?"]))
        screen.delay = .milliseconds(400)
        let service = makeService(web: FakeWebReader(nil), screen: screen, budget: ContextService.Timing().budget)
        let cache = ContextCache(provider: service, timeout: CompletionEngine.Timing().contextTimeout, lifetime: 20)

        let started = ContinuousClock.now
        let first = await cache.context(for: field())

        XCTAssertEqual(first, "App: Mail\nWindow: Re: Friday launch", "app and window are not lost to the slow screen")
        XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(300))
    }

    func testLateScreenTextReachesThePromptAtThePause() async {
        let screen = FakeScreenReader(VisibleText(above: ["Lunch at noon?"]))
        screen.delay = .milliseconds(150)
        let service = makeService(web: FakeWebReader(nil), screen: screen, budget: .milliseconds(40))
        let start = Date(timeIntervalSince1970: 0)
        var typedAt = start
        let cache = ContextCache(provider: service, timeout: .milliseconds(200), lifetime: 20, pause: 1,
                                 now: { typedAt })

        let first = await cache.context(for: field())
        XCTAssertEqual(first, "App: Mail\nWindow: Re: Friday launch")

        try? await Task.sleep(for: .milliseconds(250))
        typedAt = start + 0.3
        let typing = await cache.context(for: field())
        try? await Task.sleep(for: .milliseconds(50))
        typedAt = start + 0.5
        let stillTyping = await cache.context(for: field())
        XCTAssertEqual(typing, "App: Mail\nWindow: Re: Friday launch")
        XCTAssertEqual(stillTyping, "App: Mail\nWindow: Re: Friday launch")

        typedAt = start + 2
        let afterPause = await cache.context(for: field())
        XCTAssertEqual(afterPause, "App: Mail\nWindow: Re: Friday launch\nVisible text:\nLunch at noon?")
        XCTAssertEqual(screen.calls.count, 1, "asking again reads the service's cache, not the screen")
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
