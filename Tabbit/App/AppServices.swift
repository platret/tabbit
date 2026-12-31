import AppKit

/// Composition root: creates every module once and wires them together.
@MainActor
final class AppServices {
    static let shared = AppServices()

    // Shared state
    let preferences = Preferences.shared
    let stats = StatsStore.shared
    let models = ModelStore.shared
    let inference = InferenceService.shared
    let permissions = PermissionsCenter.shared

    // Input
    let keyMonitor = EventTapKeyMonitor()
    let focusReader = AXFocusReader()
    let textInserter = AXTextInserter()

    // Output and context
    let overlay = OverlayController()
    let context: ContextService

    // Behaviour
    let vocabulary: VocabularyStore
    /// Learned and added phrases; Settings adds, removes and clears through it.
    let phrases: PhraseStore
    let engine: CompletionEngine
    let hotkeys: HotkeyController
    let rewrite: RewriteController
    let synonyms: SynonymController

    // UI helpers
    let updater = Updater.shared
    let menuBarContext = MenuBarContext.shared

    private var observers: [NSObjectProtocol] = []
    private var mouseUpMonitor: Any?

    private init() {
        context = ContextService(
            preferences: preferences,
            permissions: { PermissionsCenter.shared.screenRecording }
        )
        vocabulary = VocabularyStore(preferences: preferences)
        phrases = PhraseStore(preferences: preferences)
        let inference = inference
        engine = CompletionEngine(
            preferences: preferences,
            keyMonitor: keyMonitor,
            focus: focusReader,
            inserter: textInserter,
            presenter: overlay,
            backend: { IntentServices.shared.isRewriting ? nil : inference.backend },
            context: context,
            stats: stats,
            vocabulary: vocabulary,
            phrases: phrases
        )
        hotkeys = HotkeyController(preferences: preferences, focus: focusReader)
        rewrite = RewriteController(
            focus: focusReader,
            inserter: textInserter,
            model: .shared,
            preferences: preferences
        )
        synonyms = SynonymController(
            focus: focusReader,
            inserter: textInserter,
            presenter: SynonymStrip(),
            backend: { IntentServices.shared.isRewriting ? nil : inference.backend },
            preferences: preferences
        )
    }

    func start() {
        permissions.refresh()
        models.refresh()
        models.continueInterruptedDownloads()
        Task { await inference.reload() }

        engine.onAccepted = { MascotClap.shared.clap() }
        engine.onUndo = { MascotClap.shared.oops() }
        // Menu bar bunny sleeps while suggestions are off or paused, or the model is out of memory, and wakes when a
        // timed pause ends or the model is back.
        MenuBarClapAnimator.shared.follow(preferences, isModelAsleep: { [inference] in inference.isAsleep })
        engine.start()
        installRewriteHooks()
        hotkeys.onToggle = { [unowned self] in engine.dismissSuggestion() }
        hotkeys.start()
        rewrite.interceptTrigger = { [unowned self] in
            synonyms.hide()
            return OnboardingKeyBridge.shared.handleRewriteKey()
        }
        rewrite.start()

        // The tap needs Accessibility. Retry whenever a permission flips to granted.
        permissions.onChange = { [unowned self] kind, granted in
            guard granted, kind != .screenRecording, !keyMonitor.isRunning else { return }
            keyMonitor.start()
            installMouseUpMonitor()
        }
        keyMonitor.start()
        installMouseUpMonitor()
        // Lets the permission screens offer "Restart Tabbit" when both switches are on but the tap still fails.
        // Set only now that the first start was tried, so a launch never reads "not running" before it.
        permissions.eventTapProbe = { [unowned self] in keyMonitor.isRunning }
        permissions.noteEventTap(running: keyMonitor.isRunning)

        // Catch permissions granted in System Settings while no permission screen is open.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppServices.shared.permissions.refresh() }
        })

        menuBarContext.appProvider = { [unowned self] in
            focusReader.frontmostApp().map { MenuBarContext.FrontmostApp(bundleID: $0.bundleID, name: $0.name) }
        }
        // Runs at every app switch.
        menuBarContext.hostProvider = { [unowned self] in
            if let app = focusReader.frontmostApp(), preferences.isActive, !preferences.isBlocked(bundleID: app.bundleID) {
                focusReader.prepareFrontmostWebApp()
            }
            return focusReader.frontmostBrowserHost()
        }
        menuBarContext.refresh()

        _ = updater
        // AppDelegate opens the first window (onboarding or Settings) once everything is running.
    }

    func stop() {
        keyMonitor.stop()
        hotkeys.stop()
        rewrite.stop()
        synonyms.hide()
        engine.stop()
        overlay.hide()
        if let mouseUpMonitor { NSEvent.removeMonitor(mouseUpMonitor) }
        observers.forEach(NotificationCenter.default.removeObserver)
        stats.flush()
        models.suspendDownloads()
        // Required: llama.cpp's Metal backend aborts at exit if a model is still loaded.
        inference.unload()
        RewriteModel.shared.unload()
    }

    /// Called after a setting changes so a visible suggestion disappears at once.
    func settingsChanged() {
        engine.dismissSuggestion()
        synonyms.hide()
        menuBarContext.refresh()
    }

    // MARK: - Rewrite hooks

    /// The engine owns `keyMonitor.onKey`; wrap it so the rewrite panel, its selection button and the synonyms get
    /// first look.
    private func installRewriteHooks() {
        let engineKeyHandler = keyMonitor.onKey
        keyMonitor.onKey = { [unowned self] stroke in
            if rewrite.isPanelVisible { return .passThrough }
            rewrite.hideAffordance()
            if synonyms.handle(stroke) == .swallow { return .swallow }
            if Self.isSelectionKey(stroke) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    self?.rewrite.selectionMayHaveChanged()
                    self?.synonyms.selectionMayHaveChanged()
                }
            }
            return engineKeyHandler?(stroke) ?? .passThrough
        }
        let engineCaretHandler = keyMonitor.onCaretMayHaveMoved
        keyMonitor.onCaretMayHaveMoved = { [unowned self] in
            synonyms.hide()
            engineCaretHandler?()
        }
    }

    /// Mouse-up can end a text selection; the event tap only reports mouse-down.
    private func installMouseUpMonitor() {
        guard mouseUpMonitor == nil, permissions.accessibility else { return }
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                AppServices.shared.rewrite.selectionMayHaveChanged()
                AppServices.shared.synonyms.selectionMayHaveChanged()
            }
        }
    }

    /// Shift + arrow / Home / End / Page keys extend a selection.
    private static func isSelectionKey(_ stroke: KeyStroke) -> Bool {
        guard stroke.modifiers.contains(.shift) else { return false }
        let selectionKeys: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121]
        return selectionKeys.contains(stroke.keyCode)
    }
}
