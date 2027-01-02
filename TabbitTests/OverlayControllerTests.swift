import ApplicationServices
import XCTest
@testable import Tabbit

@MainActor
final class OverlayControllerTests: XCTestCase {
    private var controller: OverlayController!

    override func setUp() async throws {
        controller = OverlayController(suggestionStyle: { .automatic }, animatesAppearance: false)
    }

    override func tearDown() async throws {
        controller.hide()
        controller = nil
    }

    // MARK: Text helpers

    func testDisplayTextKeepsFirstLineAndLeadingSpace() {
        XCTAssertEqual(OverlayController.displayText(" is Alex.  "), " is Alex.")
        XCTAssertEqual(OverlayController.displayText("first\nsecond"), "first")
        XCTAssertEqual(OverlayController.displayText("   "), "")
        XCTAssertEqual(OverlayController.displayText("\nnext line"), "")
    }

    func testCurrentLineIsTextAfterTheLastNewline() {
        XCTAssertEqual(OverlayController.currentLine(before: "Hi there,\n\nMy na"), "My na")
        XCTAssertEqual(OverlayController.currentLine(before: "single"), "single")
        XCTAssertEqual(OverlayController.currentLine(before: "ends with newline\n"), "")
        XCTAssertEqual(OverlayController.currentLine(before: String(repeating: "a", count: 1000)).count, 400)
    }

    // MARK: Panels

    func testPanelsNeverTakeFocusOrClicks() {
        for panel in [controller.contentPanel as NSPanel, controller.badgePanel as NSPanel] {
            XCTAssertFalse(panel.canBecomeKey)
            XCTAssertFalse(panel.canBecomeMain)
            XCTAssertTrue(panel.ignoresMouseEvents)
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            XCTAssertFalse(panel.styleMask.contains(.titled))
            XCTAssertFalse(panel.isOpaque)
            XCTAssertFalse(panel.hidesOnDeactivate)
            XCTAssertGreaterThanOrEqual(panel.level, .statusBar)
            XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
            XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        }
    }

    func testShowPlacesGhostTextAtCaretAndBadgeLeftOfLine() throws {
        let field = try makeField(textBeforeCaret: "My na")
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: field)

        XCTAssertTrue(controller.isVisible)
        XCTAssertTrue(controller.contentPanel.isVisible)
        XCTAssertTrue(controller.badgePanel.isVisible)
        XCTAssertFalse(controller.contentPanel.hasShadow)

        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        XCTAssertEqual(controller.contentPanel.frame.minX, caret.minX, accuracy: 1)
        XCTAssertEqual(controller.contentPanel.frame.midY, caret.midY, accuracy: 1)
        XCTAssertLessThan(controller.badgePanel.frame.maxX, caret.minX)
        XCTAssertEqual(controller.badgePanel.frame.midY, caret.midY, accuracy: 1)
        XCTAssertFalse(controller.contentPanel.isKeyWindow)
    }

    func testChoicesSitUnderTheSuggestionUntilItChanges() throws {
        let field = try makeField(textBeforeCaret: "My na")
        XCTAssertFalse(controller.showChoices(["name", "nation"]), "nothing without a suggestion")

        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: field)
        XCTAssertTrue(controller.showChoices(["name", "nation"]))
        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        XCTAssertTrue(controller.choicesPanel.isVisible)
        XCTAssertTrue(controller.areChoicesVisible)
        XCTAssertTrue(controller.choicesPanel.ignoresMouseEvents)
        XCTAssertFalse(controller.choicesPanel.canBecomeKey)
        XCTAssertLessThan(controller.choicesPanel.frame.midY, caret.minY)

        controller.update(remainingText: "e is Alex.", for: field)
        XCTAssertFalse(controller.choicesPanel.isVisible, "they were for the word before")
        XCTAssertFalse(controller.areChoicesVisible)

        XCTAssertTrue(controller.showChoices(["name", "nation"]))
        controller.hide()
        XCTAssertFalse(controller.choicesPanel.isVisible)
    }

    func testChoicesShowOnTheirOwnAtTheCaret() throws {
        let controller = OverlayController(suggestionStyle: { .automatic }, animatesAppearance: false, isOnCurrentDesktop: { _ in true })
        let field = try makeField(textBeforeCaret: "We meet on ")
        XCTAssertTrue(controller.showChoices(["Monday", "Friday"], for: field))
        XCTAssertFalse(controller.isVisible, "no suggestion is on screen")
        controller.hide()
        XCTAssertFalse(controller.choicesPanel.isVisible)
    }

    func testChoicesAvoidThePillAndTheScreenEdge() {
        let metrics = OverlayMetrics(fontSize: 13, caretHeight: 17).pill
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let size = CGSize(width: 300, height: 26)
        let below = ChoicesList.frame(size: size, startX: 100, avoiding: CGRect(x: 100, y: 300, width: 1, height: 17),
                                       screen: screen, metrics: metrics)
        XCTAssertEqual(below.maxY, 300 - metrics.bubbleOffset)
        let above = ChoicesList.frame(size: size, startX: 700, avoiding: CGRect(x: 700, y: 10, width: 1, height: 17),
                                       screen: screen, metrics: metrics)
        XCTAssertEqual(above.minY, 27 + metrics.bubbleOffset, "no room below")
        XCTAssertEqual(above.maxX, 800, "moved left to stay on screen")
    }

    func testTheBadgeStaysLeftOfAWideFont() throws {
        let typed = "will fill in a list"
        var field = try makeField(textBeforeCaret: typed)
        field.fontName = "Menlo-Regular"
        let font = try XCTUnwrap(NSFont(name: "Menlo-Regular", size: 13))
        let lineStart: CGFloat = 270
        field.caretRect?.origin.x = lineStart + (typed as NSString).size(withAttributes: [.font: font]).width
        controller.show(Suggestion(kind: .completion, text: " of names"), for: field)

        XCTAssertTrue(controller.badgePanel.isVisible)
        XCTAssertLessThanOrEqual(controller.badgePanel.frame.maxX, lineStart)
    }

    func testTheBadgeStaysLeftOfTheFirstLetterWhenTheFontIsUnknown() throws {
        let lineStart: CGFloat = 270
        // Wider than the same words in the system font, which would put the badge on the text.
        var field = try makeField(textBeforeCaret: "Please let me know", caretX: lineStart + 200)
        field.lineStartX = lineStart
        controller.show(Suggestion(kind: .completion, text: " if"), for: field)

        XCTAssertTrue(controller.badgePanel.isVisible)
        XCTAssertLessThanOrEqual(controller.badgePanel.frame.maxX, lineStart)
    }

    func testUpdateShrinksAndFollowsTheCaret() throws {
        let field = try makeField(textBeforeCaret: "My na")
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: field)
        let before = controller.contentPanel.frame

        let moved = try makeField(textBeforeCaret: "My nam", caretX: 312)
        controller.update(remainingText: "e is Alex.", for: moved)

        let after = controller.contentPanel.frame
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(after.minX, 312, accuracy: 1)
        XCTAssertLessThan(after.width, before.width)
    }

    func testUpdateWithNothingLeftHides() throws {
        let field = try makeField(textBeforeCaret: "Done")
        controller.show(Suggestion(kind: .completion, text: "."), for: field)
        controller.update(remainingText: "", for: field)
        XCTAssertFalse(controller.isVisible)
        XCTAssertFalse(controller.contentPanel.isVisible)
        XCTAssertFalse(controller.badgePanel.isVisible)
    }

    func testMidLineSuggestionUsesBubble() throws {
        let field = try makeField(textBeforeCaret: "Thanks ", textAfterCaret: "reply")
        controller.show(Suggestion(kind: .completion, text: "for the quick "), for: field)
        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        let pill = try XCTUnwrap(controller.placement)
        XCTAssertEqual(pill.style, .bubble)
        XCTAssertLessThanOrEqual(pill.frame.maxY, caret.minY)
        XCTAssertTrue(controller.contentPanel.frame.contains(pill.frame))
    }

    func testASentenceThatDoesNotFitOnTheLineWrapsInTheBubble() throws {
        let sentence = "schedule a dedicated training session for the support team next week."
        let field = try makeField(textBeforeCaret: "I think we should ", caretX: 600)
        controller.show(Suggestion(kind: .completion, text: sentence), for: field)
        XCTAssertEqual(controller.placement?.style, .bubble)
        let content = controller.contentPanel.hostingView.rootView.content
        XCTAssertEqual(content.lineCount, 2)
        guard case .ghost(let text) = content.line else { return XCTFail("a completion") }
        XCTAssertEqual(text.replacingOccurrences(of: "\n", with: " "), sentence)
    }

    func testASentenceThatFitsStaysOnTheLine() throws {
        let field = try makeField(textBeforeCaret: "We ", caretX: 270)
        controller.show(Suggestion(kind: .completion, text: "schedule a dedicated training session for the support team next week."), for: field)
        XCTAssertEqual(controller.placement?.style, .inline)
    }

    func testSixWordsThatDoNotFitOnTheLineMoveToTheBubble() throws {
        let field = try makeField(textBeforeCaret: "Unfortunately, I ", caretX: 700)
        controller.show(Suggestion(kind: .completion, text: "won't be able to make it"), for: field)
        XCTAssertEqual(controller.placement?.style, .bubble)
    }

    func testAShortSuggestionIsStillClippedOnTheLine() throws {
        let field = try makeField(textBeforeCaret: "I think we should ", caretX: 700)
        controller.show(Suggestion(kind: .completion, text: "schedule a dedicated training"), for: field)
        XCTAssertEqual(controller.placement?.style, .inline)
    }

    func testTypoShowsDiffAtCaret() throws {
        let field = try makeField(textBeforeCaret: "I will recieve")
        let fix = TypoFix(original: "recieve", corrected: "receive")
        controller.show(Suggestion(kind: .typo(fix), text: fix.corrected), for: field)
        XCTAssertTrue(controller.isVisible)
        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        let gap = OverlayMetrics(fontSize: field.fontSize, caretHeight: caret.height).chipGap
        XCTAssertEqual(controller.contentPanel.frame.minX, caret.minX + gap, accuracy: 1)
        XCTAssertEqual(controller.contentPanel.frame.midY, caret.midY, accuracy: 1)
    }

    func testTypoWithoutChangesIsNotShown() throws {
        let field = try makeField(textBeforeCaret: "fine")
        let fix = TypoFix(original: "fine", corrected: "fine")
        controller.show(Suggestion(kind: .typo(fix), text: "fine"), for: field)
        XCTAssertFalse(controller.isVisible)
    }

    func testSecureFieldsAreNeverShown() throws {
        var field = try makeField(textBeforeCaret: "hunter")
        field.isSecure = true
        controller.show(Suggestion(kind: .completion, text: "2"), for: field)
        XCTAssertFalse(controller.isVisible)
    }

    func testMissingCaretHides() throws {
        var field = try makeField(textBeforeCaret: "Hello")
        controller.show(Suggestion(kind: .completion, text: " world"), for: field)
        field.caretRect = nil
        controller.update(remainingText: "world", for: field)
        XCTAssertFalse(controller.isVisible)
    }

    func testHideIsImmediate() throws {
        controller.show(Suggestion(kind: .completion, text: " world"), for: try makeField(textBeforeCaret: "Hello"))
        controller.hide()
        XCTAssertFalse(controller.isVisible)
        XCTAssertFalse(controller.contentPanel.isVisible)
        XCTAssertFalse(controller.badgePanel.isVisible)
    }

    func testShowAndUpdateStayUnderFiveMilliseconds() throws {
        let suggestion = Suggestion(kind: .completion, text: "me is Alex and I write a lot of email.")
        controller.show(suggestion, for: try makeField(textBeforeCaret: "My na"))
        let fields = try (0..<60).map { try makeField(textBeforeCaret: "My na", caretX: 300 + CGFloat($0)) }

        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for (index, field) in fields.enumerated() {
                if index.isMultiple(of: 10) {
                    controller.show(suggestion, for: field)
                } else {
                    controller.update(remainingText: String(suggestion.text.dropFirst(index % 10)), for: field)
                }
            }
        }
        let perCall = elapsed / fields.count
        XCTAssertTrue(controller.isVisible)
        XCTAssertLessThan(perCall, .milliseconds(5), "average \(perCall) per show/update")
    }

    // MARK: Desktops (Spaces)

    /// macOS can drop a panel's "on every desktop" mark and leave it on one desktop, where it stays through every hide
    /// and show. The panels are then replaced, so the suggestion is on the desktop the user is looking at.
    func testPanelsLeftOnAnotherDesktopAreReplaced() throws {
        var stranded: Set<ObjectIdentifier> = []
        controller = OverlayController(suggestionStyle: { .automatic }, animatesAppearance: false,
                                       isOnCurrentDesktop: { !stranded.contains(ObjectIdentifier($0)) })
        let oldContent = controller.contentPanel, oldBadge = controller.badgePanel
        stranded = [ObjectIdentifier(oldContent), ObjectIdentifier(oldBadge)]

        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: try makeField(textBeforeCaret: "My na"))

        XCTAssertFalse(controller.contentPanel === oldContent)
        XCTAssertFalse(controller.badgePanel === oldBadge)
        XCTAssertFalse(oldContent.isVisible)
        XCTAssertFalse(oldBadge.isVisible)
        XCTAssertTrue(controller.contentPanel.isVisible)
        XCTAssertTrue(controller.badgePanel.isVisible)
        XCTAssertEqual(controller.contentPanel.frame, oldContent.frame)
        XCTAssertEqual(controller.contentPanel.hostingView.rootView.content.line, .ghost("me is Alex."))
        XCTAssertTrue(controller.isVisible)
    }

    /// The same while a suggestion is up: typing through it brings it back.
    func testPanelsStrandedWhileShownAreReplacedOnTheNextUpdate() throws {
        var stranded: Set<ObjectIdentifier> = []
        controller = OverlayController(suggestionStyle: { .automatic }, animatesAppearance: false,
                                       isOnCurrentDesktop: { !stranded.contains(ObjectIdentifier($0)) })
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: try makeField(textBeforeCaret: "My na"))
        let oldContent = controller.contentPanel, oldBadge = controller.badgePanel
        stranded = [ObjectIdentifier(oldContent), ObjectIdentifier(oldBadge)]

        controller.update(remainingText: "e is Alex.", for: try makeField(textBeforeCaret: "My nam", caretX: 312))

        XCTAssertFalse(controller.contentPanel === oldContent)
        XCTAssertFalse(controller.badgePanel === oldBadge)
        XCTAssertTrue(controller.contentPanel.isVisible)
        XCTAssertTrue(controller.badgePanel.isVisible)
        XCTAssertTrue(controller.isVisible)
    }

    /// The accept keys act on `isVisible`: Tab must not insert a suggestion the user cannot see.
    func testASuggestionOnAnotherDesktopIsNotVisible() throws {
        var isOnCurrentDesktop = true
        controller = OverlayController(suggestionStyle: { .automatic }, animatesAppearance: false,
                                       isOnCurrentDesktop: { _ in isOnCurrentDesktop })
        controller.show(Suggestion(kind: .completion, text: " world"), for: try makeField(textBeforeCaret: "Hello"))
        XCTAssertTrue(controller.isVisible)

        isOnCurrentDesktop = false
        XCTAssertFalse(controller.isVisible)
        controller.hide()
        XCTAssertFalse(controller.contentPanel.isVisible, "hiding still takes the panel down")
        XCTAssertFalse(controller.badgePanel.isVisible)
    }

    /// The real thing, through the window server: takes the panel's "on every desktop" mark away and moves it to
    /// another desktop. Needs a Mac with two desktops, so it is skipped elsewhere (CI).
    func testAPanelReallyLeftOnAnotherDesktopComesBack() async throws {
        let field = try makeField(textBeforeCaret: "My na")
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: field)
        let old = controller.contentPanel
        try await DesktopMover.strand(old)
        XCTAssertTrue(old.isVisible, "AppKit still calls it visible")
        XCTAssertFalse(controller.isVisible, "Tab passes through")

        controller.hide()
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: field)
        XCTAssertFalse(controller.contentPanel === old)
        XCTAssertTrue(controller.contentPanel.isOnActiveSpace)
        XCTAssertTrue(controller.isVisible)
    }

    // MARK: Helpers

    /// A field on the main screen, 600 pt wide, with the caret at `caretX` (Quartz coordinates).
    private func makeField(textBeforeCaret: String, textAfterCaret: String = "", caretX: CGFloat = 300) throws -> FieldSnapshot {
        let screen = try XCTUnwrap(NSScreen.screens.first, "the overlay needs a display")
        let top = screen.frame.height / 2
        return FieldSnapshot(
            appBundleID: "app.tabbit.tests",
            appName: "Tests",
            pid: getpid(),
            element: AXUIElementCreateApplication(getpid()),
            textBeforeCaret: textBeforeCaret,
            textAfterCaret: textAfterCaret,
            selectedText: "",
            caretRect: CGRect(x: caretX, y: top, width: 1, height: 17),
            fieldFrame: CGRect(x: 250, y: top - 10, width: 600, height: 37),
            fontSize: 13,
            isSecure: false,
            browserHost: nil,
            windowTitle: nil
        )
    }
}

/// Puts a window into the state macOS sometimes leaves one in, with the window server's private calls. Tests only.
@MainActor
private enum DesktopMover {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias ActiveSpace = @convention(c) (Int32) -> UInt64
    private typealias ClearTags = @convention(c) (Int32, Int32, UnsafePointer<Int32>, Int32) -> Int32
    private typealias MoveWindows = @convention(c) (Int32, CFArray, UInt64) -> Void

    private static func function<T>(_ name: String, as type: T.Type) throws -> T {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { throw XCTSkip("no \(name) here") }
        return unsafeBitCast(symbol, to: type)
    }

    static func strand(_ window: NSWindow) async throws {
        let connection = try function("CGSMainConnectionID", as: MainConnection.self)()
        let displays = try function("CGSCopyManagedDisplaySpaces", as: CopySpaces.self)(connection)?
            .takeRetainedValue() as? [[String: Any]] ?? []
        let active = try function("CGSGetActiveSpace", as: ActiveSpace.self)(connection)
        let desktops = displays.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }
            .filter { $0["type"] as? Int == 0 }
            .compactMap { ($0["ManagedSpaceID"] as? Int).map(UInt64.init) }
        guard let other = desktops.first(where: { $0 != active }) else { throw XCTSkip("needs a second desktop") }

        let onEveryDesktop: [Int32] = [1 << 11, 0]
        _ = try function("CGSClearWindowTags", as: ClearTags.self)(connection, Int32(window.windowNumber), onEveryDesktop, 64)
        try await Task.sleep(for: .milliseconds(100))
        try function("CGSMoveWindowsToManagedSpace", as: MoveWindows.self)(connection, [window.windowNumber] as CFArray, other)
        for _ in 0..<40 where window.isOnActiveSpace { try await Task.sleep(for: .milliseconds(25)) }
        if window.isOnActiveSpace { throw XCTSkip("this macOS did not move the window") }
    }
}
