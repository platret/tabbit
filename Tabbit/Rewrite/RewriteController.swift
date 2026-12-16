import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import os

/// Rewrites the selected text in another tone. Opens with the rewrite hotkey (⌥` by default)
/// or the mascot button that appears above a mouse selection.
@MainActor
final class RewriteController {
    private let focus: FocusReading
    private let inserter: TextInserting
    private let backend: () -> CompletionBackend?
    /// Why no model is ready, when that is worth saying (Ollama or LM Studio not reachable). nil otherwise.
    private let unavailableReason: () -> String?
    private let preferences: Preferences
    private let copier: RewriteSelectionCopier
    private let pasteboard: NSPasteboard

    private let panel = RewritePanelController()
    private let hud = RewriteHUD()
    private let affordance = RewriteAffordance()
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Rewrite")

    private var session: RewriteSession?
    private var target: RewriteTarget?
    private var isPreparing = false

    init(
        focus: FocusReading,
        inserter: TextInserting,
        backend: @escaping () -> CompletionBackend?,
        unavailableReason: @escaping () -> String? = { nil },
        preferences: Preferences,
        pasteboard: NSPasteboard = .general
    ) {
        self.focus = focus
        self.inserter = inserter
        self.backend = backend
        self.unavailableReason = unavailableReason
        self.preferences = preferences
        self.pasteboard = pasteboard
        self.copier = RewriteSelectionCopier(pasteboard: pasteboard)
    }

    /// Asked first when the rewrite key is pressed; returning true means someone else used it
    /// (the onboarding playground practises the key in its own window).
    var interceptTrigger: (() -> Bool)?

    /// True while the rewrite panel is open; the suggestion engine should stay quiet meanwhile.
    var isPanelVisible: Bool { panel.isVisible }

    func start() {
        KeyboardShortcuts.onKeyUp(for: .rewriteSelection) { [weak self] in
            guard let self else { return }
            if interceptTrigger?() == true { return }
            trigger()
        }
        affordance.onClick = { [weak self] in self?.trigger() }
        panel.onResignKey = { [weak self] in self?.closePanel() }
    }

    func stop() {
        KeyboardShortcuts.removeHandler(for: .rewriteSelection)
        closePanel()
        hideAffordance()
        hud.hide()
    }

    /// Opens the panel for the current selection, or closes it when it is already open.
    func trigger() {
        hideAffordance()
        if panel.isVisible {
            closePanel()
            return
        }
        guard !isPreparing else { return }
        isPreparing = true
        Task {
            await openPanelForSelection()
            isPreparing = false
        }
    }

    /// Call after a mouse-up or a Shift-arrow selection. Shows the mascot button above a fresh selection.
    func selectionMayHaveChanged() {
        guard !panel.isVisible, preferences.isActive,
              let field = focus.snapshot(), !field.isSecure,
              !field.selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !preferences.isBlocked(bundleID: field.appBundleID),
              !preferences.isBlocked(host: field.browserHost),
              let selectionEnd = RewriteSelectionGeometry.selectionEndRect(in: field)
        else {
            hideAffordance()
            return
        }
        affordance.show(above: selectionEnd)
    }

    /// Call when the user types: the selection is being replaced, so the mascot button goes away.
    func hideAffordance() {
        affordance.hide()
    }

    // MARK: - Opening

    /// The HUD text when no model is ready: the server's own problem in plain words when there is one
    /// ("Ollama isn't running. Open Ollama and try again."), otherwise where to pick a model.
    static func noModelMessage(reason: String?) -> String {
        guard let reason, !reason.isEmpty else { return "No model loaded. Open Settings › Models." }
        return reason
    }

    private func openPanelForSelection() async {
        let field = focus.snapshot()
        let hudAnchor = field.flatMap(caretAnchor(in:)) ?? RewriteSelectionGeometry.mouseRect

        if field?.isSecure == true || (field == nil && IsSecureEventInputEnabled()) {
            logger.debug("Rewrite refused: secure field")
            hud.show("Rewriting is off in password fields", near: hudAnchor)
            return
        }
        guard backend()?.isReady == true else {
            hud.show(Self.noModelMessage(reason: unavailableReason()), near: hudAnchor)
            return
        }

        var text = field?.selectedText ?? ""
        let readFromAccessibility = !text.isBlank
        if !readFromAccessibility {
            text = await copier.copySelection() ?? ""
        }
        guard !text.isBlank else {
            hud.show("Select some text first", near: hudAnchor)
            return
        }
        guard text.count <= RewritePrompts.maxSelectionLength else {
            hud.show("That’s a lot of text — select a shorter part", near: hudAnchor)
            return
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        target = RewriteTarget(
            field: field,
            pid: field?.pid ?? frontmost?.processIdentifier,
            originalText: text,
            readFromAccessibility: readFromAccessibility
        )
        let session = RewriteSession(
            originalText: text,
            sourceAppName: field?.appName ?? frontmost?.localizedName,
            backend: backend,
            writerName: preferences.userName,
            // Read here, on this Mac: the selection's own language is left out of the Translate row.
            sourceLanguage: LanguageDetection.detect(selection: text),
            lastLanguage: preferences.translateLanguage,
            swissSpelling: preferences.swissSpelling,
            rememberLanguage: { [preferences] in preferences.translateLanguage = $0 }
        )
        self.session = session
        let anchor = field.flatMap(RewriteSelectionGeometry.selectionRect(in:)) ?? RewriteSelectionGeometry.mouseRect
        panel.show(
            session: session,
            actions: RewritePanelActions(
                replace: { [weak self] in self?.replaceSelection() },
                copy: { [weak self] in self?.copyResult() },
                close: { [weak self] in self?.closePanel() }
            ),
            anchor: anchor
        )
    }

    // MARK: - Actions

    private func closePanel() {
        session?.cancel()
        session = nil
        target = nil
        panel.close()
    }

    private func copyResult() {
        guard let result = session?.result else { return }
        let anchor = panelAnchor()
        closePanel()
        writeToPasteboard(result)
        hud.show("Copied to the clipboard", near: anchor)
    }

    private func replaceSelection() {
        guard let result = session?.result, let target else { return }
        let replacement = RewriteOutputCleaner.restoringSurroundingWhitespace(of: target.originalText, to: result)
        let anchor = panelAnchor()
        closePanel()
        Task {
            await activate(pid: target.pid)
            guard let field = target.field, selectionIsUnchanged(for: target),
                  inserter.replaceSelection(with: replacement, in: field) else {
                writeToPasteboard(replacement)
                hud.show("Copied — paste it where you want it", near: anchor)
                logger.info("Selection changed before replacing; copied the rewrite instead")
                return
            }
            logger.info("Replaced a selection of \(target.originalText.count) characters")
        }
    }

    // MARK: - Helpers

    /// Brings the app that owns the selection back to the front before text goes into it.
    private func activate(pid: pid_t?) async {
        guard let pid, let app = NSRunningApplication(processIdentifier: pid), !app.isActive else { return }
        app.activate()
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
        while !app.isActive, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The field must still be focused with the same selection, or replacing would hit the wrong text.
    private func selectionIsUnchanged(for target: RewriteTarget) -> Bool {
        guard let original = target.field, let current = focus.snapshot(),
              current.pid == original.pid, CFEqual(current.element, original.element), !current.isSecure
        else { return false }
        if target.readFromAccessibility {
            return current.selectedText == target.originalText
        }
        // The app does not expose its selection through Accessibility; the field is the best check we have.
        return current.selectedText.isEmpty || current.selectedText == target.originalText
    }

    private func writeToPasteboard(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func caretAnchor(in field: FieldSnapshot) -> CGRect? {
        (field.caretRect ?? field.fieldFrame).map(CGRect.appKitRect(fromQuartz:))
    }

    private func panelAnchor() -> CGRect {
        target?.field.flatMap(caretAnchor(in:)) ?? RewriteSelectionGeometry.mouseRect
    }
}

/// Where the rewrite goes back to.
private struct RewriteTarget {
    /// nil when no editable field was focused (e.g. text selected on a web page); the result is copied then.
    var field: FieldSnapshot?
    var pid: pid_t?
    var originalText: String
    /// True when the selection came from Accessibility rather than a synthetic ⌘C.
    var readFromAccessibility: Bool
}

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
