import AppKit
import SwiftUI

/// Shows the rewrite panel next to the selection and routes its keyboard shortcuts.
///
/// The panel is non-activating: it becomes key so number keys, Return and Esc reach it, but Tabbit never
/// becomes the active app, so the app the user is writing in stays frontmost with its selection intact.
@MainActor
final class RewritePanelController: NSObject, NSWindowDelegate {
    /// Called when the panel lost key status because the user clicked somewhere else.
    var onResignKey: (() -> Void)?

    private var panel: RewritePanelWindow?
    private var session: RewriteSession?
    private var actions: RewritePanelActions = .inert
    private var keyMonitor: Any?
    private var firstResponderObservation: NSKeyValueObservation?
    /// Set when typing outside the field moved focus into it; the caret then goes after the typed text.
    private var placesCaretAtEndOnFocus = false
    private var anchor: CGRect = .zero
    private var side: RewritePlacement.Side = .below

    private static let gap: CGFloat = 8
    /// Height the panel reaches with a long result; used to pick a side it will not outgrow.
    private static let tallestExpectedHeight: CGFloat = 440
    /// The panel's content is inset by its padding; shift it left so the text lines up with the selection.
    private static let leadingInset: CGFloat = 14

    var isVisible: Bool { panel?.isVisible ?? false }

    /// - Parameter anchor: the selection in AppKit global coordinates.
    func show(session: RewriteSession, actions: RewritePanelActions, anchor: CGRect) {
        close()
        self.session = session
        self.actions = actions
        self.anchor = anchor

        let hostingView = NSHostingView(
            rootView: RewritePanelView(session: session, actions: actions) { [weak self] size in
                self?.contentSizeChanged(size)
            }
        )
        let size = hostingView.fittingSize
        let visible = RewriteSelectionGeometry.visibleFrame(containing: anchor)
        side = RewritePlacement.side(forHeight: Self.tallestExpectedHeight, anchor: anchor, visible: visible, gap: Self.gap)
        let frame = placement(for: size, visible: visible)

        let panel = RewritePanelWindow(contentRect: frame, allowsKey: true)
        panel.setContent(hostingView, cornerRadius: RewritePanelView.cornerRadius)
        panel.delegate = self
        panel.setAccessibilityTitle("Rewrite")
        self.panel = panel

        panel.makeKeyAndOrderFront(nil)
        // Keep keyboard focus off the instruction field so number keys pick tones; typing still lands in it.
        panel.makeFirstResponder(nil)
        firstResponderObservation = panel.observe(\.firstResponder) { [weak self] panel, _ in
            MainActor.assumeIsolated { self?.firstResponderChanged(in: panel) }
        }
        installKeyMonitor()
    }

    func close() {
        removeKeyMonitor()
        firstResponderObservation = nil
        placesCaretAtEndOnFocus = false
        guard let panel else { return }
        panel.delegate = nil
        panel.orderOut(nil)
        self.panel = nil
        session = nil
        actions = .inert
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        onResignKey?()
    }

    // MARK: Layout

    private func contentSizeChanged(_ size: CGSize) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        let visible = RewriteSelectionGeometry.visibleFrame(containing: anchor)
        let frame = placement(for: size, visible: visible)
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func placement(for size: CGSize, visible: CGRect) -> CGRect {
        RewritePlacement.frame(size: size, anchor: anchor, side: side, visible: visible, gap: Self.gap, leadingInset: Self.leadingInset)
    }

    // MARK: Keyboard

    /// AppKit selects the whole field when it takes focus, so the next key would replace what was just typed.
    /// The select-all happens after the responder changes, hence the extra turn of the run loop.
    private func firstResponderChanged(in panel: NSWindow) {
        guard placesCaretAtEndOnFocus, let editor = panel.firstResponder as? NSTextView else { return }
        placesCaretAtEndOnFocus = false
        DispatchQueue.main.async {
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Returns true when the event was a panel shortcut and must not reach the responder chain.
    private func handle(_ event: NSEvent) -> Bool {
        guard let panel, let session, event.window === panel else { return false }
        let command = RewriteKeyCommand.command(
            keyCode: event.keyCode,
            characters: event.characters,
            modifiers: event.modifierFlags,
            isEditingText: panel.firstResponder is NSText,
            hasResult: session.result != nil,
            canRetry: session.lastInstruction != nil && !session.isStreaming,
            languages: session.isPickingLanguage ? session.offeredLanguages : nil
        )
        switch command {
        case .chooseTone(let tone): session.choose(tone)
        case .toggleLanguages: session.toggleLanguages()
        case .chooseLanguage(let language): session.translate(into: language)
        case .replace: actions.replace()
        case .copy: actions.copy()
        case .retry: session.retry()
        case .close: actions.close()
        case .typeInstruction(let characters):
            placesCaretAtEndOnFocus = true
            session.typeIntoInstruction(characters)
        case nil: return false
        }
        return true
    }
}
