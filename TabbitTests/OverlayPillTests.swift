import ApplicationServices
import XCTest
@testable import Tabbit

/// The floating pill: when it is used instead of inline ghost text, what it says, and where it goes.
@MainActor
final class OverlayPillTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let metrics = OverlayMetrics(fontSize: 13, caretHeight: 17).pill
    /// AppKit coordinates: caret after "My na" in a field running from x 50 to 450.
    private let caret = CGRect(x: 100, y: 500, width: 1, height: 17)
    private let field = CGRect(x: 50, y: 490, width: 400, height: 37)
    private let oneNote = "com.microsoft.onenote.mac"

    // MARK: Style decision

    func testInlineOnlyForExactCaretsWithTheAutomaticStyle() {
        let inline: [CaretSource] = CaretSource.allCases.filter {
            OverlayLayout.allowsInline(source: $0, bundleID: "com.apple.TextEdit", style: .automatic)
        }
        XCTAssertEqual(inline, [.exact, .textMarker, .previousCharacter])
    }

    func testStyleOnScreenIsKeptWhileTyping() {
        let app = "com.apple.TextEdit"
        // Inline stays inline for one keystroke whose exact caret the app missed...
        XCTAssertTrue(OverlayLayout.allowsInline(source: .lastKnown, bundleID: app, style: .automatic, previousStyle: .inline))
        XCTAssertTrue(OverlayLayout.allowsInline(source: .exact, bundleID: app, style: .automatic, previousStyle: .inline))
        // ...but not at a line estimate or a field frame, whose x is a guess.
        XCTAssertFalse(OverlayLayout.allowsInline(source: .line, bundleID: app, style: .automatic, previousStyle: .inline))
        XCTAssertFalse(OverlayLayout.allowsInline(source: .elementFrame, bundleID: app, style: .automatic, previousStyle: .inline))
        // A pill stays a pill even when the exact caret comes back.
        XCTAssertFalse(OverlayLayout.allowsInline(source: .exact, bundleID: app, style: .automatic, previousStyle: .bubble))
        // The setting and canvas apps still win.
        XCTAssertFalse(OverlayLayout.allowsInline(source: .lastKnown, bundleID: app, style: .alwaysBubble, previousStyle: .inline))
        XCTAssertFalse(OverlayLayout.allowsInline(source: .exact, bundleID: oneNote, style: .automatic, previousStyle: .inline))
    }

    func testEmptyFieldsAlwaysGetThePill() {
        // Grey text in an empty field reads as the field's own placeholder; an About me detail there gets the pill.
        for source in CaretSource.allCases {
            XCTAssertFalse(OverlayLayout.allowsInline(source: source, bundleID: "com.apple.TextEdit", style: .automatic,
                                                      fieldIsEmpty: true), source.rawValue)
            XCTAssertFalse(OverlayLayout.allowsInline(source: source, bundleID: "com.apple.TextEdit", style: .automatic,
                                                      previousStyle: .inline, fieldIsEmpty: true), source.rawValue)
        }
        XCTAssertTrue(OverlayLayout.allowsInline(source: .exact, bundleID: "com.apple.TextEdit", style: .automatic,
                                                 fieldIsEmpty: false))
    }

    func testAlwaysBubbleNeverAllowsInline() {
        for source in CaretSource.allCases {
            XCTAssertFalse(OverlayLayout.allowsInline(source: source, bundleID: "com.apple.TextEdit", style: .alwaysBubble))
        }
    }

    func testCanvasAppsAlwaysGetThePill() {
        XCTAssertTrue(AppCatalog.prefersFloatingSuggestions(oneNote))
        XCTAssertFalse(AppCatalog.prefersFloatingSuggestions("com.microsoft.Word"))
        XCTAssertFalse(AppCatalog.prefersFloatingSuggestions("com.apple.Notes"))
        XCTAssertFalse(OverlayLayout.allowsInline(source: .exact, bundleID: oneNote, style: .automatic))
    }

    func testBadgeOnlyNextToInlineText() {
        XCTAssertTrue(OverlayLayout.showsBadge(style: .inline))
        XCTAssertFalse(OverlayLayout.showsBadge(style: .bubble))
    }

    func testSuggestionStyleDefaultsToAutomaticAndPersists() throws {
        let suite = "OverlayPillTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.suggestionStyle, .automatic)
        prefs.suggestionStyle = .alwaysBubble
        XCTAssertEqual(Preferences(defaults: defaults).suggestionStyle, .alwaysBubble)
        defaults.set("nonsense", forKey: "suggestionStyle")
        XCTAssertEqual(Preferences(defaults: defaults).suggestionStyle, .automatic)
        XCTAssertEqual(SettingsSearchIndex.search("bubble").first?.title, "Suggestion style")
        XCTAssertEqual(SuggestionStyle.allCases.map(\.title), ["Automatic", "Bubble"])
    }

    // MARK: Text

    func testTypedPrefixIsTheWordBeingTyped() {
        XCTAssertEqual(SuggestionPill.typedPrefix(before: "Notes from Monday. I"), "I")
        XCTAssertEqual(SuggestionPill.typedPrefix(before: "My na"), "na")
        XCTAssertEqual(SuggestionPill.typedPrefix(before: "I don't"), "don't")
        XCTAssertEqual(SuggestionPill.typedPrefix(before: "(wor"), "wor")
        XCTAssertEqual(SuggestionPill.typedPrefix(before: "first line\nsec"), "sec")
        XCTAssertEqual(SuggestionPill.typedPrefix(before: "Hello "), "")
        XCTAssertEqual(SuggestionPill.typedPrefix(before: "Done."), "")
        XCTAssertEqual(SuggestionPill.typedPrefix(before: ""), "")
    }

    func testTypedPrefixKeepsTheEndOfLongWords() {
        let word = "Donaudampfschifffahrtsgesellschaft"
        let prefix = SuggestionPill.typedPrefix(before: "the " + word)
        XCTAssertEqual(prefix.count, SuggestionPill.maxTypedPrefixLength)
        XCTAssertTrue(word.hasSuffix(prefix))
    }

    func testCompletionDropsLeadingSpaceOnlyWithoutTypedLetters() {
        XCTAssertEqual(SuggestionPill.completionText(" for the late reply", typedPrefix: ""), "for the late reply")
        XCTAssertEqual(SuggestionPill.completionText(" for the late reply", typedPrefix: "Sorry"), " for the late reply")
        XCTAssertEqual(SuggestionPill.completionText("t can be useful", typedPrefix: "I"), "t can be useful")
    }

    func testTypoAlignsUnderTheMisspelledWord() {
        XCTAssertEqual(SuggestionPill.alignedText(before: "I will recieve ", typoOriginal: "recieve"), "recieve ")
        XCTAssertEqual(SuggestionPill.alignedText(before: "teh cat and teh", typoOriginal: "teh"), "teh")
        XCTAssertEqual(SuggestionPill.alignedText(before: "gone", typoOriginal: "recieve"), "")
        XCTAssertEqual(SuggestionPill.alignedText(before: "My na", typoOriginal: nil), "na")
    }

    func testLongSuggestionsEndOnAWholeWord() {
        let font = metrics.font
        let text = " and then we can go through them one by one before the meeting tonight"
        let maxWidth: CGFloat = 200
        let fitted = SuggestionPill.fitted(text, after: "So", font: font, maxWidth: maxWidth)
        XCTAssertTrue(fitted.hasSuffix("…"))
        XCTAssertTrue(text.hasPrefix(String(fitted.dropLast())), "cut, not changed")
        XCTAssertEqual(text[text.index(text.startIndex, offsetBy: fitted.count - 1)], " ", "cut at a space")
        XCTAssertLessThanOrEqual(TextMeasurer.width(of: "So" + fitted, font: font), maxWidth)
        // Short text is left alone, and a single word too long to fit is left to the view's truncation.
        XCTAssertEqual(SuggestionPill.fitted(" for you", font: font, maxWidth: maxWidth), " for you")
        let word = String(repeating: "m", count: 80)
        XCTAssertEqual(SuggestionPill.fitted(word, font: font, maxWidth: maxWidth), word)
    }

    // MARK: Metrics

    func testPillFontIsClampedToAComfortableRange() {
        XCTAssertEqual(OverlayMetrics(fontSize: 9, caretHeight: 11).pill.fontSize, 12)
        XCTAssertEqual(OverlayMetrics(fontSize: 14, caretHeight: 17).pill.fontSize, 14)
        XCTAssertEqual(OverlayMetrics(fontSize: 32, caretHeight: 40).pill.fontSize, 17)
    }

    func testPillTextWidthIsCappedForReadability() {
        XCTAssertEqual(OverlayMetrics(fontSize: 13, caretHeight: 17).pill.bubbleMaxTextWidth, 312)
        XCTAssertEqual(OverlayMetrics(fontSize: 17, caretHeight: 22).pill.bubbleMaxTextWidth, 340)
    }

    func testPillKeycapIsSlimmerThanTheInlineChip() {
        let inline = OverlayMetrics(fontSize: 14, caretHeight: 17)
        let pill = inline.pill
        XCTAssertFalse(inline.isPill)
        XCTAssertTrue(pill.isPill)
        XCTAssertEqual(pill.chipWidth, 18)
        XCTAssertLessThan(pill.chipWidth, inline.chipWidth)
        XCTAssertGreaterThan(pill.chipGlyphSize, inline.chipGlyphSize)
        XCTAssertEqual(inline.chipVerticalOffset, 0)
    }

    func testPillIsACapsuleSizedForItsText() {
        let size = metrics.bubbleSize(textWidth: 100)
        XCTAssertEqual(size.width, 100 + metrics.chipGap + metrics.chipWidth + 2 * metrics.bubbleHorizontalPadding)
        XCTAssertEqual(size.height, metrics.rowHeight + 2 * metrics.bubbleVerticalPadding)
        XCTAssertGreaterThanOrEqual(metrics.bubbleHorizontalPadding, 10)
        XCTAssertLessThanOrEqual(metrics.bubbleHorizontalPadding, 12)
        XCTAssertTrue((4...6).contains(metrics.bubbleOffset))
    }

    func testLineHeightForFieldFrameAnchorsComesFromTheFont() {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 40)
        XCTAssertEqual(OverlayController.lineHeight(anchor: whole, source: .exact, fontSize: 13), 40)
        XCTAssertEqual(OverlayController.lineHeight(anchor: whole, source: .elementFrame, fontSize: 16), 20, accuracy: 0.001)
        XCTAssertEqual(OverlayController.lineHeight(anchor: whole, source: .elementFrame, fontSize: nil), 17)
        XCTAssertEqual(OverlayController.lineHeight(anchor: CGRect(x: 0, y: 0, width: 1, height: 15),
                                                   source: .elementFrame, fontSize: 16), 15)
    }

    // MARK: Placement

    func testPillTextStartsUnderTheWordBeingTyped() {
        XCTAssertEqual(OverlayLayout.bubbleTextStartX(caret: caret, source: .exact, wordWidth: 20, field: field), 80)
        // Never left of the field, never right of the caret.
        XCTAssertEqual(OverlayLayout.bubbleTextStartX(caret: caret, source: .exact, wordWidth: 90, field: field), 50)
        XCTAssertEqual(OverlayLayout.bubbleTextStartX(caret: caret, source: .exact, wordWidth: -5, field: field), 100)
        XCTAssertEqual(OverlayLayout.bubbleTextStartX(caret: caret, source: .exact, wordWidth: 90, field: nil), 10)
        // A field-frame anchor has no caret: the text starts at the anchor.
        XCTAssertEqual(OverlayLayout.bubbleTextStartX(caret: caret, source: .elementFrame, wordWidth: 20, field: field), 100)
    }

    func testPillSitsJustBelowTheCaretLine() {
        let placement = OverlayLayout.pillPlacement(anchor: caret, source: .line, field: field, screen: screen,
                                                    alignedWidth: 20, textWidth: 120, metrics: metrics)
        XCTAssertEqual(placement.style, .bubble)
        XCTAssertEqual(placement.textWidth, 120)
        XCTAssertEqual(placement.frame.maxY, caret.minY - metrics.bubbleOffset, accuracy: 0.001)
        XCTAssertEqual(placement.frame.minX + metrics.bubbleHorizontalPadding, 80, accuracy: 0.001)
        XCTAssertEqual(placement.frame.size, metrics.bubbleSize(textWidth: 120))
    }

    func testPillFlipsAboveTheLineNearTheScreenBottom() {
        let low = CGRect(x: 100, y: 8, width: 1, height: 17)
        let placement = OverlayLayout.pillPlacement(anchor: low, source: .exact, field: nil, screen: screen,
                                                    alignedWidth: 0, textWidth: 120, metrics: metrics)
        XCTAssertEqual(placement.frame.minY, low.maxY + metrics.bubbleOffset, accuracy: 0.001)
    }

    func testPillIsClampedToTheScreenAndItsWidthCapped() {
        let edge = CGRect(x: 1430, y: 500, width: 1, height: 17)
        let placement = OverlayLayout.pillPlacement(anchor: edge, source: .exact, field: nil, screen: screen,
                                                    alignedWidth: 0, textWidth: 3000, metrics: metrics)
        XCTAssertEqual(placement.textWidth, metrics.bubbleMaxTextWidth)
        XCTAssertLessThanOrEqual(placement.frame.maxX, screen.maxX)
        XCTAssertGreaterThanOrEqual(placement.frame.minX, screen.minX)
    }

    func testFieldFrameAnchorPutsThePillUnderTheField() {
        let fieldAnchor = CGRect(x: field.minX, y: field.minY, width: 1, height: field.height)
        let placement = OverlayLayout.pillPlacement(anchor: fieldAnchor, source: .elementFrame, field: field, screen: screen,
                                                    alignedWidth: 30, textWidth: 120, metrics: metrics)
        XCTAssertEqual(placement.frame.maxY, field.minY - metrics.bubbleOffset, accuracy: 0.001)
        XCTAssertEqual(placement.frame.minX + metrics.bubbleHorizontalPadding, field.minX, accuracy: 0.001)
    }

    func testPanelLeavesRoomForTheShadow() {
        let pill = CGRect(x: 100, y: 100, width: 200, height: 28)
        let panel = OverlayLayout.pillPanelFrame(pill, metrics: metrics)
        XCTAssertEqual(panel, pill.insetBy(dx: -metrics.bubbleShadowMargin, dy: -metrics.bubbleShadowMargin))
        // The wide shadow layer (radius 6, 3 pt down) needs 15 pt below the pill.
        XCTAssertGreaterThanOrEqual(metrics.bubbleShadowMargin, 15)
    }
}

/// The controller picks inline text or the pill per caret source, setting and app.
@MainActor
final class OverlayPillControllerTests: XCTestCase {
    private var style: SuggestionStyle = .automatic
    private var controller: OverlayController!

    override func setUp() async throws {
        style = .automatic
        controller = OverlayController(suggestionStyle: { [unowned self] in self.style }, animatesAppearance: false)
    }

    override func tearDown() async throws {
        controller.hide()
        controller = nil
    }

    func testExactCaretAtLineEndStaysInline() throws {
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: try makeField(textBeforeCaret: "My na"))
        XCTAssertEqual(controller.placement?.style, .inline)
        XCTAssertEqual(content().typedPrefix, "")
        XCTAssertTrue(controller.badgePanel.isVisible)
    }

    func testApproximateCaretGetsThePillWithTheTypedWord() throws {
        let field = try makeField(textBeforeCaret: "Notes from Monday. I", source: .line)
        controller.show(Suggestion(kind: .completion, text: "t can be useful"), for: field)

        XCTAssertTrue(controller.isVisible)
        let placement = try XCTUnwrap(controller.placement)
        XCTAssertEqual(placement.style, .bubble)
        let caret = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.caretRect))
        XCTAssertLessThanOrEqual(placement.frame.maxY, caret.minY)
        XCTAssertTrue(controller.contentPanel.frame.contains(placement.frame), "the panel holds the pill and its shadow")
        XCTAssertFalse(controller.contentPanel.hasShadow)

        let content = content()
        XCTAssertEqual(content.style, .bubble)
        XCTAssertEqual(content.typedPrefix, "I")
        XCTAssertEqual(content.line, .ghost("t can be useful"))
        XCTAssertFalse(controller.badgePanel.isVisible, "no badge where the line start is a guess")
    }

    func testAlwaysBubbleSettingUsesThePillForExactCarets() throws {
        style = .alwaysBubble
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: try makeField(textBeforeCaret: "My na"))
        XCTAssertEqual(controller.placement?.style, .bubble)
        XCTAssertEqual(content().typedPrefix, "na")
        XCTAssertFalse(controller.badgePanel.isVisible, "the pill explains itself; no second floating object")
    }

    func testCanvasAppGetsThePill() throws {
        controller.show(Suggestion(kind: .completion, text: "me is Alex."),
                        for: try makeField(textBeforeCaret: "My na", bundleID: "com.microsoft.onenote.mac"))
        XCTAssertEqual(controller.placement?.style, .bubble)
        XCTAssertFalse(controller.badgePanel.isVisible)
    }

    func testFieldFrameAnchorShowsThePillUnderTheField() throws {
        let field = try makeField(textBeforeCaret: "Hi", source: .elementFrame, caretHeight: 37)
        controller.show(Suggestion(kind: .completion, text: " there"), for: field)
        let placement = try XCTUnwrap(controller.placement)
        let fieldFrame = CGRect.appKitRect(fromQuartz: try XCTUnwrap(field.fieldFrame))
        XCTAssertEqual(placement.style, .bubble)
        XCTAssertLessThanOrEqual(placement.frame.maxY, fieldFrame.minY)
    }

    func testTypoFixUsesThePillWhenInlineIsNotPossible() throws {
        let field = try makeField(textBeforeCaret: "I will recieve ", source: .lastKnown)
        let fix = TypoFix(original: "recieve", corrected: "receive")
        controller.show(Suggestion(kind: .typo(fix), text: fix.corrected), for: field)
        XCTAssertEqual(controller.placement?.style, .bubble)
        XCTAssertEqual(content().typedPrefix, "")
        // The misspelling is in the text above: the pill shows only the corrected word.
        guard case .typo(let segments) = content().line else { return XCTFail("expected a typo line") }
        XCTAssertEqual(segments.map(\.text).joined(), "receive")
        XCTAssertFalse(segments.contains { $0.kind == .removed })
        XCTAssertTrue(segments.contains { $0.kind == .added })
    }

    func testInlineTextSurvivesOneKeystrokeWithoutAnExactCaret() throws {
        controller.show(Suggestion(kind: .completion, text: "me is Alex."), for: try makeField(textBeforeCaret: "My na"))
        XCTAssertEqual(controller.placement?.style, .inline)
        controller.update(remainingText: "e is Alex.", for: try makeField(textBeforeCaret: "My nam", source: .lastKnown, caretX: 308))
        XCTAssertEqual(controller.placement?.style, .inline, "no flip to the pill and back")
        XCTAssertEqual(controller.placement?.frame.minX, 308)
    }

    func testPillStaysAPillWhenTheExactCaretComesBack() throws {
        controller.show(Suggestion(kind: .completion, text: "me is Alex."),
                        for: try makeField(textBeforeCaret: "My na", source: .lastKnown))
        XCTAssertEqual(controller.placement?.style, .bubble)
        controller.update(remainingText: "e is Alex.", for: try makeField(textBeforeCaret: "My nam", caretX: 308))
        XCTAssertEqual(controller.placement?.style, .bubble)
        // A new presentation after the overlay was hidden decides afresh.
        controller.hide()
        controller.show(Suggestion(kind: .completion, text: "e is Alex."), for: try makeField(textBeforeCaret: "My nam", caretX: 308))
        XCTAssertEqual(controller.placement?.style, .inline)
    }

    func testLongCompletionInThePillEndsOnAWholeWord() throws {
        let long = "t can be useful to go through all of the notes from the meeting before we decide anything"
        controller.show(Suggestion(kind: .completion, text: long), for: try makeField(textBeforeCaret: "I", source: .line))
        guard case .ghost(let shown) = content().line else { return XCTFail("expected a completion") }
        XCTAssertTrue(shown.hasSuffix("…"))
        XCTAssertLessThanOrEqual(try XCTUnwrap(controller.placement).textWidth, content().metrics.bubbleMaxTextWidth)
    }

    func testNoAnchorShowsNothing() throws {
        var field = try makeField(textBeforeCaret: "Hello", source: .line)
        field.caretRect = nil
        controller.show(Suggestion(kind: .completion, text: " world"), for: field)
        XCTAssertFalse(controller.isVisible)
        XCTAssertNil(controller.placement)
    }

    func testPillFollowsTypingInTheSamePanels() throws {
        let content = controller.contentPanel
        let badge = controller.badgePanel
        controller.show(Suggestion(kind: .completion, text: "t can be useful"),
                        for: try makeField(textBeforeCaret: "I", source: .line))
        let first = try XCTUnwrap(controller.placement)

        // The caret moves by the width of the typed "t"; the word's start stays put.
        let font = OverlayMetrics(fontSize: 13, caretHeight: 17).font
        let moved = 300 + TextMeasurer.width(of: "It", font: font) - TextMeasurer.width(of: "I", font: font)
        controller.update(remainingText: " can be useful", for: try makeField(textBeforeCaret: "It", source: .line, caretX: moved))
        let second = try XCTUnwrap(controller.placement)

        XCTAssertTrue(controller.contentPanel === content)
        XCTAssertTrue(controller.badgePanel === badge)
        XCTAssertEqual(self.content().typedPrefix, "It")
        XCTAssertEqual(self.content().line, .ghost(" can be useful"))
        XCTAssertEqual(second.frame.minX, first.frame.minX, accuracy: 1, "the pill stays under the word's start")
    }

    // MARK: Helpers

    private func content() -> OverlayContent {
        controller.contentPanel.hostingView.rootView.content
    }

    /// A field on the main screen with the anchor at `caretX` (Quartz coordinates).
    private func makeField(
        textBeforeCaret: String,
        source: CaretSource = .exact,
        bundleID: String = "app.tabbit.tests",
        caretX: CGFloat = 300,
        caretHeight: CGFloat = 17
    ) throws -> FieldSnapshot {
        let screen = try XCTUnwrap(NSScreen.screens.first, "the overlay needs a display")
        let top = screen.frame.height / 2
        let fieldFrame = CGRect(x: 250, y: top - 10, width: 600, height: 37)
        let caret = source == .elementFrame
            ? CGRect(x: fieldFrame.minX, y: fieldFrame.minY, width: 1, height: fieldFrame.height)
            : CGRect(x: caretX, y: top, width: 1, height: caretHeight)
        return FieldSnapshot(
            appBundleID: bundleID,
            appName: "Tests",
            pid: getpid(),
            element: AXUIElementCreateApplication(getpid()),
            textBeforeCaret: textBeforeCaret,
            textAfterCaret: "",
            selectedText: "",
            caretRect: caret,
            caretSource: source,
            fieldFrame: fieldFrame,
            fontSize: 13,
            isSecure: false,
            browserHost: nil,
            windowTitle: nil
        )
    }
}
