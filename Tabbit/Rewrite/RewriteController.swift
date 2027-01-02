import AppKit
import KeyboardShortcuts
import os

/// Rewrites the selected text in another tone. Opens with the rewrite hotkey (⌥` by default)
/// or the mascot button that appears above a mouse selection. A preset's own shortcut skips the panel.
@MainActor
final class RewriteController {
    private let focus: FocusReading
    private let inserter: TextInserting
    private let model: RewriteModel
    private let preferences: Preferences
    private let reader: RewriteTargetReader
    private let shortcuts: RewritePresetShortcuts
    /// Rewrites for the preset shortcuts, without the panel.
    let headless: HeadlessRewriter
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
        model: RewriteModel,
        preferences: Preferences,
        pasteboard: NSPasteboard = .general
    ) {
        self.focus = focus
        self.inserter = inserter
        self.model = model
        self.preferences = preferences
        self.pasteboard = pasteboard
        let reader = RewriteTargetReader(focus: focus, copier: RewriteSelectionCopier(pasteboard: pasteboard),
                                         problem: { model.problem })
        self.reader = reader
        shortcuts = RewritePresetShortcuts(preferences: preferences)
        headless = HeadlessRewriter(
            focus: focus,
            reader: reader,
            inserter: inserter,
            progress: RewriteProgressIndicator(),
            // The same path as the Shortcuts actions: suggestions leave the model alone while it runs.
            rewrite: { try await IntentServices.shared.rewrite($0, instruction: $1) },
            copy: { Self.write($0, to: pasteboard) }
        )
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
        shortcuts.start { [weak self] in self?.runWithoutPanel($0) }
        affordance.onClick = { [weak self] in self?.trigger() }
        panel.onResignKey = { [weak self] in self?.closePanel() }
    }

    func stop() {
        KeyboardShortcuts.removeHandler(for: .rewriteSelection)
        shortcuts.stop()
        headless.cancel()
        closePanel()
        hideAffordance()
        hud.hide()
    }

    /// Opens the panel for the current selection, or closes it when it is already open.
    func trigger() {
        openPanel()
    }

    /// A preset's own shortcut: rewrites at once. Translate needs a language, so it opens the panel with those.
    private func runWithoutPanel(_ preset: RewritePreset) {
        guard !panel.isVisible, !isPreparing else { return }
        guard let instruction = RewriteInstruction(preset: preset, custom: nil) else {
            openPanel(pickingLanguage: true)
            return
        }
        hideAffordance()
        hud.hide()
        headless.run(instruction)
    }

    private func openPanel(pickingLanguage: Bool = false) {
        headless.cancel()
        hideAffordance()
        if panel.isVisible {
            closePanel()
            return
        }
        guard !isPreparing else { return }
        isPreparing = true
        Task {
            await openPanelForSelection(pickingLanguage: pickingLanguage)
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

    private func openPanelForSelection(pickingLanguage: Bool) async {
        let target: RewriteTarget
        switch await reader.read() {
        case .refused(let message, let anchor):
            hud.show(message, near: anchor)
            return
        case .target(let read):
            target = read
        }

        // The panel opens right away; the model loads while the user picks a tone.
        Task { [model] in _ = try? await model.load() }

        self.target = target
        let session = RewriteSession(
            originalText: target.originalText,
            sourceAppName: target.appName,
            backend: { [model] in model.backend },
            loadBackend: { [model] in try await model.load() },
            writerName: preferences.userName,
            // Read here, on this Mac: the selection's own language is left out of the Translate row.
            sourceLanguage: LanguageDetection.detect(selection: target.originalText),
            lastLanguage: preferences.translateLanguage,
            swissSpelling: preferences.swissSpelling,
            britishSpelling: preferences.britishSpelling,
            rememberLanguage: { [preferences] in preferences.translateLanguage = $0 },
            showChanges: preferences.showRewriteChanges,
            rememberShowChanges: { [preferences] in preferences.showRewriteChanges = $0 },
            savedPresets: { [preferences] in preferences.rewritePresets },
            savePresets: { [preferences] in preferences.rewritePresets = $0 }
        )
        if pickingLanguage { session.toggleLanguages() }
        self.session = session
        let anchor = target.field.flatMap(RewriteSelectionGeometry.selectionRect(in:)) ?? RewriteSelectionGeometry.mouseRect
        panel.show(
            session: session,
            actions: RewritePanelActions(
                replace: { [weak self] in self?.replaceSelection() },
                copy: { [weak self] in self?.copyResult() },
                close: { [weak self] in self?.closePanel() }
            ),
            anchor: anchor,
            size: preferences.rewritePanelSize,
            rememberSize: { [preferences] in preferences.rewritePanelSize = $0 }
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
        hud.show(tr("Copied to the clipboard"), near: anchor)
    }

    private func replaceSelection() {
        guard let result = session?.result, let target else { return }
        let replacement = RewriteOutputCleaner.restoringSurroundingWhitespace(of: target.originalText, to: result)
        let anchor = panelAnchor()
        closePanel()
        Task {
            await activate(pid: target.pid)
            guard let field = target.field, reader.isUnchanged(target),
                  inserter.replaceSelection(with: replacement, in: field) else {
                writeToPasteboard(replacement)
                hud.show(tr("Copied — paste it where you want it"), near: anchor)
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

    private func writeToPasteboard(_ text: String) {
        Self.write(text, to: pasteboard)
    }

    private static func write(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        ClipboardContext.didReplace(pasteboard)
    }

    private func panelAnchor() -> CGRect {
        target?.field.flatMap(RewriteTargetReader.caretAnchor(in:)) ?? RewriteSelectionGeometry.mouseRect
    }
}
