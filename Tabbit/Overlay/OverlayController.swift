import AppKit
import SwiftUI

/// Draws suggestions over the focused field: grey ghost text and a Tab chip right at the caret, or a floating
/// pill under the caret line (mid-line, approximate caret, apps that draw their own text, or when the user
/// asked for it), the letter-by-letter diff for typo fixes, and the mascot badge at the start of the caret line
/// (inline only: the pill explains itself with its Tab keycap).
///
/// Two click-through panels are reused, so showing and updating is a view swap and a move.
/// While it stays up in one field, the style does not flip between inline and pill (see `present`).
@MainActor
final class OverlayController: SuggestionPresenting {
    /// True while the user can see a suggestion. The accept keys act on this, so it also asks whether the panel is on
    /// the current desktop: a panel left on another one counts as shown for AppKit, but Tab must not insert its text.
    var isVisible: Bool { isShown && isOnCurrentDesktop(contentPanel) }

    /// Replaced only when macOS leaves one on another desktop (see `present(_:_:frame:)`).
    private(set) var badgePanel = OverlayPanel(rootView: OverlayMascotBadge(size: 0, isLive: false))
    private(set) var contentPanel = OverlayPanel(rootView: OverlayContentView(content: .empty))
    /// The panels are up, on whichever desktop.
    private var isShown = false
    /// The last placement drawn (the pill's own frame, not its panel's, in pill style). For tests and diagnostics.
    private(set) var placement: OverlayPlacement?

    private struct Presentation {
        var kind: Suggestion.Kind
        /// Completion text still to show; unused for typo fixes.
        var text: String
        var field: FieldSnapshot
    }

    private let sampler = FieldBackgroundSampler()
    private let suggestionStyle: @MainActor () -> SuggestionStyle
    private let animatesAppearance: Bool
    private let isOnCurrentDesktop: @MainActor (NSWindow) -> Bool
    private var presentation: Presentation?
    private var badgeSize: CGFloat = 0

    /// - Parameters:
    ///   - suggestionStyle: Read on every draw, so a change in Settings applies to the next keystroke.
    ///     Defaults to the user's setting.
    ///   - animatesAppearance: Fade the pill in when it appears (never on keystroke updates, never with
    ///     Reduce Motion).
    ///   - isOnCurrentDesktop: Whether a panel is on the desktop (Space) the user is looking at.
    init(
        suggestionStyle: (@MainActor () -> SuggestionStyle)? = nil,
        animatesAppearance: Bool = true,
        isOnCurrentDesktop: @escaping @MainActor (NSWindow) -> Bool = { $0.isOnActiveSpace }
    ) {
        self.suggestionStyle = suggestionStyle ?? { Preferences.shared.suggestionStyle }
        self.animatesAppearance = animatesAppearance
        self.isOnCurrentDesktop = isOnCurrentDesktop
    }

    func show(_ suggestion: Suggestion, for field: FieldSnapshot) {
        present(Presentation(kind: suggestion.kind, text: suggestion.text, field: field))
        guard isShown else { return }

        let systemIsDark = OverlayScheme.systemIsDark
        sampler.sampleIfNeeded(for: field, systemIsDark: systemIsDark) { [weak self] key in
            guard let self, let current = self.presentation, FieldBackgroundSampler.FieldKey(current.field) == key else {
                return
            }
            self.present(current)
        }
    }

    func update(remainingText: String, for field: FieldSnapshot) {
        guard var current = presentation else { return }
        current.field = field
        if case .completion = current.kind {
            current.text = remainingText
        }
        present(current)
    }

    func hide() {
        presentation = nil
        placement = nil
        guard isShown else { return }
        contentPanel.orderOut(nil)
        badgePanel.orderOut(nil)
        // Swap the live bunny for a still one: a hidden panel's timeline would otherwise keep drawing.
        badgePanel.hostingView.rootView = OverlayMascotBadge(size: badgeSize, isLive: false)
        isShown = false
    }

    // MARK: Rendering

    private func present(_ next: Presentation) {
        let field = next.field
        // No anchor at all (not even an approximate one): show nothing rather than guess.
        guard !field.isSecure,
              let anchorQuartz = field.caretRect, anchorQuartz.height > 0,
              let line = Self.line(for: next)
        else {
            hide()
            return
        }

        let anchor = CGRect.appKitRect(fromQuartz: anchorQuartz)
        let fieldFrame = field.fieldFrame.map(CGRect.appKitRect(fromQuartz:))
        let screens = NSScreen.screens.map(\.frame)
        guard let screen = OverlayLayout.screenFrame(for: CGPoint(x: anchor.midX, y: anchor.midY), in: screens) else {
            hide()
            return
        }

        let source = field.caretSource
        let metrics = OverlayMetrics(fontSize: field.fontSize,
                                     caretHeight: Self.lineHeight(anchor: anchor, source: source, fontSize: field.fontSize))
        let font = metrics.font
        let scheme = sampler.cachedScheme(for: field, systemIsDark: OverlayScheme.systemIsDark) ?? .system

        // Keep the style while the overlay stays up in the same field: some apps miss the exact caret for one
        // keystroke, which would flip inline text to the pill and back.
        let previousStyle = isShown && presentation.map { CFEqual($0.field.element, field.element) } == true
            ? placement?.style : nil
        let inlineAllowed = OverlayLayout.allowsInline(source: source, bundleID: field.appBundleID, style: suggestionStyle(),
                                                       previousStyle: previousStyle,
                                                       fieldIsEmpty: field.textBeforeCaret.isEmpty && field.textAfterCaret.isEmpty)

        let content: OverlayContent
        let panelFrame: CGRect
        if inlineAllowed, let inline = inlinePlacement(line: line, field: field, anchor: anchor, fieldFrame: fieldFrame,
                                                       screen: screen, metrics: metrics) {
            content = OverlayContent(line: line, textWidth: inline.textWidth, metrics: metrics, scheme: scheme, style: .inline)
            panelFrame = inline.frame
            placement = inline
        } else {
            let pill = Self.pill(for: line, kind: next.kind, field: field, anchor: anchor, fieldFrame: fieldFrame,
                                 screen: screen, fieldMetrics: metrics, scheme: scheme)
            content = pill.content
            panelFrame = OverlayLayout.pillPanelFrame(pill.placement.frame, metrics: pill.content.metrics)
            placement = pill.placement
        }

        presentation = next
        // The pill draws its own soft shadow inside the panel's margin; a window shadow would outline the margin.
        contentPanel.hasShadow = false
        let fadesIn = !contentPanel.isVisible && content.style == .bubble && animatesAppearance
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        contentPanel.alphaValue = fadesIn ? 0 : 1
        contentPanel = present(contentPanel, OverlayContentView(content: content), frame: panelFrame)
        if fadesIn {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                contentPanel.animator().alphaValue = 1
            }
        }

        if OverlayLayout.showsBadge(style: content.style) {
            let badgeFrame = OverlayLayout.badgeFrame(
                caret: anchor,
                field: fieldFrame,
                lineWidthBeforeCaret: TextMeasurer.width(of: Self.currentLine(before: field.textBeforeCaret), font: font),
                screen: screen,
                metrics: metrics
            )
            if badgeSize != metrics.badgeSize || !badgePanel.isVisible || !isOnCurrentDesktop(badgePanel) {
                badgeSize = metrics.badgeSize
                badgePanel = present(badgePanel, OverlayMascotBadge(size: badgeSize), frame: badgeFrame)
            } else {
                badgePanel.setFrameOrigin(badgeFrame.origin)
            }
        } else if badgePanel.isVisible {
            badgePanel.orderOut(nil)
        }
        isShown = true
    }

    /// Presents `panel`, or a new one in its place when it did not come up on the current desktop. Returns the panel used.
    ///
    /// The panels join every desktop, but macOS can lose that mark (seen on 27.3 after days of running). The panel then
    /// stays on one desktop through every hide and show, and setting `collectionBehavior` again does nothing. A new
    /// panel is on the current desktop at once.
    private func present<Content: View>(_ panel: OverlayPanel<Content>, _ rootView: Content,
                                        frame: CGRect) -> OverlayPanel<Content> {
        panel.present(rootView, frame: frame)
        guard !isOnCurrentDesktop(panel) else { return panel }
        OverlayLog.logger.notice("An overlay panel was left on another desktop and has been replaced")
        let replacement = OverlayPanel(rootView: rootView)
        replacement.alphaValue = panel.alphaValue
        panel.orderOut(nil)
        replacement.present(rootView, frame: frame)
        return replacement
    }

    /// Grey text right at the caret, when the caret is exact, inline is allowed for this app and setting,
    /// the caret ends its line, and enough room is left; else nil (the pill is drawn instead).
    private func inlinePlacement(
        line: OverlayContent.Line,
        field: FieldSnapshot,
        anchor: CGRect,
        fieldFrame: CGRect?,
        screen: CGRect,
        metrics: OverlayMetrics
    ) -> OverlayPlacement? {
        // A correction is set apart from the word it fixes; a completion continues the word seamlessly.
        let contentAnchor = line.isTypo ? anchor.offsetBy(dx: metrics.chipGap, dy: 0) : anchor
        let placement = OverlayLayout.placement(
            caret: contentAnchor,
            field: fieldFrame,
            screen: screen,
            textWidth: TextMeasurer.width(of: Self.plainText(of: line), font: metrics.font),
            caretAtLineEnd: field.isCaretAtLineEnd,
            metrics: metrics
        )
        return placement.style == .inline ? placement : nil
    }

    /// The floating pill: the typed part of the word in ink, then the suggestion in grey, then the Tab chip.
    private static func pill(
        for line: OverlayContent.Line,
        kind: Suggestion.Kind,
        field: FieldSnapshot,
        anchor: CGRect,
        fieldFrame: CGRect?,
        screen: CGRect,
        fieldMetrics: OverlayMetrics,
        scheme: OverlayScheme
    ) -> (content: OverlayContent, placement: OverlayPlacement) {
        let metrics = fieldMetrics.pill
        let typedPrefix: String
        let pillLine: OverlayContent.Line
        let alignedText: String
        switch (kind, line) {
        case (.completion, .ghost(let text)):
            typedPrefix = SuggestionPill.typedPrefix(before: field.textBeforeCaret)
            let completion = SuggestionPill.completionText(text, typedPrefix: typedPrefix)
            pillLine = .ghost(SuggestionPill.fitted(completion, after: typedPrefix, font: metrics.font,
                                                    maxWidth: OverlayLayout.bubbleMaxTextWidth(screen: screen, metrics: metrics)))
            alignedText = typedPrefix
        case (.typo(let fix), .typo(let segments)):
            // The misspelling is right above the pill, in the text: the pill shows only the fix.
            typedPrefix = ""
            pillLine = .typo(segments.filter { $0.kind != .removed })
            alignedText = SuggestionPill.alignedText(before: field.textBeforeCaret, typoOriginal: fix.original)
        default:
            typedPrefix = ""
            pillLine = line
            alignedText = ""
        }
        let placement = OverlayLayout.pillPlacement(
            anchor: anchor,
            source: field.caretSource,
            field: fieldFrame,
            screen: screen,
            alignedWidth: TextMeasurer.width(of: alignedText, font: fieldMetrics.font),
            textWidth: TextMeasurer.width(of: typedPrefix + plainText(of: pillLine), font: metrics.font),
            metrics: metrics
        )
        let content = OverlayContent(line: pillLine, textWidth: placement.textWidth, metrics: metrics,
                                     scheme: scheme, style: .bubble, typedPrefix: typedPrefix)
        return (content, placement)
    }

    /// Height of one text line at the anchor. A field-frame anchor spans the whole field, so the line height
    /// is estimated from the font size there (17 pt, the usual 13 pt line, when that is unknown too).
    static func lineHeight(anchor: CGRect, source: CaretSource, fontSize: CGFloat?) -> CGFloat {
        if source.hasLineHeight { return anchor.height }
        guard let fontSize, fontSize > 0 else { return 17 }
        return min(fontSize / AXFocusReader.fontSizePerLineHeight, anchor.height)
    }

    /// What to draw for a presentation, or nil when there is nothing visible to suggest.
    private static func line(for presentation: Presentation) -> OverlayContent.Line? {
        switch presentation.kind {
        case .completion:
            let text = displayText(presentation.text)
            return text.isEmpty ? nil : .ghost(text)
        case .typo(let fix):
            let segments = CharacterDiff.segments(from: fix.original, to: fix.corrected)
            return segments.contains { $0.kind != .unchanged } ? .typo(segments) : nil
        case .shortcut(let e):
            let t = ShortcutPreview.text(e.text)
            return t.isEmpty ? nil : .ghost(t)
        }
    }

    /// The first line of a completion without trailing spaces; empty when nothing would be visible.
    static func displayText(_ completion: String) -> String {
        let firstLine = completion.prefix { !$0.isNewline }
        guard firstLine.contains(where: { !$0.isWhitespace }) else { return "" }
        var text = String(firstLine)
        while text.last?.isWhitespace == true {
            text.removeLast()
        }
        return text
    }

    /// The caret's line of text before the caret, capped so measuring stays cheap in long paragraphs.
    static func currentLine(before textBeforeCaret: String) -> String {
        let maxLength = 400
        let line = textBeforeCaret.lastIndex(where: \.isNewline)
            .map { textBeforeCaret[textBeforeCaret.index(after: $0)...] } ?? textBeforeCaret[...]
        return String(line.suffix(maxLength))
    }

    private static func plainText(of line: OverlayContent.Line) -> String {
        switch line {
        case .ghost(let text): return text
        case .typo(let segments): return segments.map(\.text).joined()
        }
    }
}
