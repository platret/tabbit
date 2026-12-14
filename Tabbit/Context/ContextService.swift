import AppKit
import os

/// Extra context so suggestions fit what the user is looking at: app, window title, page host and the text
/// around the field (from the web page's accessibility tree, or from the screen as a fallback).
///
/// Every call is time-boxed. Sources that miss the deadline keep running and fill a short-lived cache,
/// so repeated keystrokes in the same place cost nothing. Nothing is written to disk or logged except timings and counts.
@MainActor
final class ContextService: ContextProviding {
    struct Timing {
        /// The longest `context(for:)` waits for its sources.
        var budget: Duration = .milliseconds(120)
        var pageTextLifetime: TimeInterval = 5
        var screenTextLifetime: TimeInterval = 3
    }

    private let preferences: Preferences
    private let screenRecordingGranted: @MainActor () -> Bool
    private let webReader: WebPageTextReading
    private let screenReader: ScreenTextReading
    private let budget: Duration
    private let pageTexts: CachedLoader<FieldKey, VisibleText>
    private let screenTexts: CachedLoader<WindowKey, VisibleText>

    private static let logger = Logger(subsystem: Brand.bundleID, category: "Context")

    /// `permissions` reports whether Screen Recording is granted.
    convenience init(preferences: Preferences, permissions: @escaping @MainActor () -> Bool) {
        self.init(
            preferences: preferences,
            permissions: permissions,
            webReader: WebPageTextReader(),
            screenReader: ScreenTextReader()
        )
    }

    init(
        preferences: Preferences,
        permissions: @escaping @MainActor () -> Bool,
        webReader: WebPageTextReading,
        screenReader: ScreenTextReading,
        timing: Timing = Timing(),
        now: @escaping () -> Date = Date.init
    ) {
        self.preferences = preferences
        screenRecordingGranted = permissions
        self.webReader = webReader
        self.screenReader = screenReader
        budget = timing.budget
        pageTexts = CachedLoader(lifetime: timing.pageTextLifetime, now: now)
        screenTexts = CachedLoader(lifetime: timing.screenTextLifetime, now: now)
    }

    func context(for field: FieldSnapshot) async -> String? {
        guard !field.isSecure,
              !preferences.isBlocked(bundleID: field.appBundleID),
              !preferences.isBlocked(host: field.browserHost)
        else { return nil }

        let started = ContinuousClock.now
        async let page = pageText(for: field)
        async let screen = screenText(for: field)
        let (pageText, screenText) = await (page, screen)

        let context = ContextAssembler.assemble(
            appName: field.appName,
            windowTitle: field.windowTitle,
            pageHost: field.browserHost,
            visibleText: pageText ?? screenText
        )
        Self.logger.debug("""
            Context: page \(pageText?.characterCount ?? 0) chars, screen \(screenText?.characterCount ?? 0) chars, \
            total \(context?.count ?? 0) chars, \(ContextClock.milliseconds(since: started)) ms
            """)
        return context
    }

    private func pageText(for field: FieldSnapshot) async -> VisibleText? {
        guard preferences.useWebPageContext else { return nil }
        let reference = AXElementReference(element: field.element)
        let reader = webReader
        return await pageTexts.value(for: FieldKey(field), timeout: budget) {
            await reader.pageText(around: reference.element)
        }
    }

    private func screenText(for field: FieldSnapshot) async -> VisibleText? {
        guard preferences.useScreenContext,
              screenRecordingGranted(),
              field.pid != ProcessInfo.processInfo.processIdentifier,
              !hasFreshPageText(for: field)
        else { return nil }

        let request = ScreenTextRequest(
            pid: field.pid, windowTitle: field.windowTitle, fieldFrame: field.fieldFrame, caretRect: field.caretRect
        )
        let reader = screenReader
        return await screenTexts.value(for: WindowKey(field), timeout: budget) {
            await reader.screenText(for: request)
        }
    }

    /// Page text is more precise than OCR of the same window, so the screen is only read when there is none.
    private func hasFreshPageText(for field: FieldSnapshot) -> Bool {
        preferences.useWebPageContext && pageTexts.cachedValue(for: FieldKey(field)) != nil
    }
}

/// Same app, window and field: the page text around it has not changed in a meaningful way.
private struct FieldKey: Hashable {
    var pid: pid_t
    var windowTitle: String?
    var frame: [Int]

    init(_ field: FieldSnapshot) {
        pid = field.pid
        windowTitle = field.windowTitle
        frame = field.fieldFrame.map { [$0.minX, $0.minY, $0.width, $0.height].map { Int($0.rounded()) } } ?? []
    }
}

private struct WindowKey: Hashable {
    var pid: pid_t
    var windowTitle: String?

    init(_ field: FieldSnapshot) {
        pid = field.pid
        windowTitle = field.windowTitle
    }
}
