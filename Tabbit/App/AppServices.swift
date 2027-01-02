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
    let focusReader = AXFocusReader(isBlockedHost: { Preferences.shared.isBlocked(host: $0) })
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
    private var screenshot = ScreenshotWatch()
    /// The focused field when the screenshot shortcut was pressed.
    private var fieldBeforeScreenshot: FieldSnapshot?
    private var screenshotCheck: Task<Void, Never>?
    /// The engine's own handlers, behind the hooks.
    private var engineCaretHandler: (() -> Void)?
    private var engineClickHandler: (() -> Void)?
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)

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
        models.continueDownloads()
        Task { await inference.reload() }
        followMemoryPressure()

        engine.onAccepted = { MascotClap.shared.clap() }
        engine.onUndo = { MascotClap.shared.oops() }
        // Menu bar bunny sleeps while suggestions are off or paused, or the model is out of memory, and wakes when a
        // timed pause ends or the model is back.
        MenuBarClapAnimator.shared.follow(preferences, isModelAsleep: { [inference] in inference.isAsleep })
        engine.start()
        installRewriteHooks()
        engine.isHeld = { [unowned self] in screenshot.isHolding }
        synonyms.isHeld = engine.isHeld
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
        memoryPressure.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        stats.flush()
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

    private func followMemoryPressure() {
        memoryPressure.setEventHandler { [unowned self] in
            MainActor.assumeIsolated {
                let level: InferenceService.MemoryPressure = memoryPressure.data.contains(.critical) ? .critical
                    : memoryPressure.data.contains(.warning) ? .warning : .normal
                inference.memoryPressure = level
                RewriteModel.shared.memoryPressure = level
            }
        }
        memoryPressure.activate()
    }

    // MARK: - Rewrite hooks

    /// The engine owns `keyMonitor.onKey`; wrap it so the rewrite panel, its selection button and the synonyms get
    /// first look.
    private func installRewriteHooks() {
        let engineKeyHandler = keyMonitor.onKey
        keyMonitor.onKey = { [unowned self] stroke in
            if rewrite.isPanelVisible { return .passThrough }
            if screenshotTakes(stroke) { return .passThrough }
            rewrite.hideAffordance()
            if rewrite.headless.handle(stroke) == .swallow { return .swallow }
            if synonyms.handle(stroke) == .swallow { return .swallow }
            if Self.isSelectionKey(stroke) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    self?.selectionMayHaveChanged()
                }
            }
            return engineKeyHandler?(stroke) ?? .passThrough
        }
        engineCaretHandler = keyMonitor.onCaretMayHaveMoved
        keyMonitor.onCaretMayHaveMoved = { [unowned self] in
            if screenshot.takesCaretMove() { return checkFieldAfterScreenshot() }
            caretMayHaveMoved()
        }
        engineClickHandler = keyMonitor.onClick
        keyMonitor.onClick = { [unowned self] in
            if screenshot.takesClick() { return }
            rewrite.headless.clicked()
            engineClickHandler?()
        }
    }

    private func caretMayHaveMoved() {
        screenshotCheck?.cancel()
        screenshot.end()
        fieldBeforeScreenshot = nil
        synonyms.hide()
        rewrite.headless.caretMayHaveMoved()
        engineCaretHandler?()
    }

    private func selectionMayHaveChanged() {
        rewrite.selectionMayHaveChanged()
        synonyms.selectionMayHaveChanged()
    }

    // MARK: - Screenshots

    /// Runs inside the event tap. True for a screenshot shortcut and the keys that belong to it: everything on screen
    /// stays for the picture.
    private func screenshotTakes(_ stroke: KeyStroke) -> Bool {
        switch screenshot.role(of: stroke) {
        case .shortcut:
            // While something is missed, the field read before it is still the one to compare with.
            if !stroke.isRepeat, !screenshot.missedInput {
                DispatchQueue.main.async { [weak self] in self?.readFieldBeforeScreenshot() }
            }
            return true
        case .followUp:
            checkFieldAfterScreenshot()
            return true
        case .ordinary:
            // Typing on before the check: the field may have changed unseen, so start afresh.
            if screenshot.missedInput { caretMayHaveMoved() }
            return false
        }
    }

    private func readFieldBeforeScreenshot() {
        fieldBeforeScreenshot = nil
        // Blocked apps (terminals) are never read.
        guard preferences.isActive, let app = focusReader.frontmostApp(), !preferences.isBlocked(bundleID: app.bundleID) else { return }
        fieldBeforeScreenshot = focusReader.snapshot()
    }

    /// The clicks and keys held back may have reached the app after all (the shortcut is turned off, the screenshot was
    /// over already). Then they count now.
    private func checkFieldAfterScreenshot() {
        screenshotCheck?.cancel()
        screenshotCheck = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(ScreenshotWatch.finish + 0.1))
                guard let self, !Task.isCancelled, screenshot.missedInput else { return }
                if NSEvent.pressedMouseButtons != 0 { continue }
                let field = fieldBeforeScreenshot == nil ? nil : focusReader.snapshot()
                if let field, let before = fieldBeforeScreenshot, ScreenshotWatch.isUnchanged(field, since: before) {
                    screenshot.settle()
                    return
                }
                // No field while the screenshot's own windows are up says nothing yet. macOS keeps that app running for a
                // while afterwards, so only until the screenshot is over.
                if field == nil, screenshot.isWaiting, let before = fieldBeforeScreenshot, isScreenshotUIInFront(of: before) { continue }
                let clicked = screenshot.missedClick
                rewrite.hideAffordance()
                caretMayHaveMoved()
                if clicked {
                    rewrite.headless.clicked()
                    engineClickHandler?()
                    selectionMayHaveChanged()
                }
                return
            }
        }
    }

    /// The screenshot's windows are up and the user has not gone to another app.
    private func isScreenshotUIInFront(of field: FieldSnapshot) -> Bool {
        let screenshotUI = "com.apple.screencaptureui"
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: screenshotUI).isEmpty,
              let front = focusReader.frontmostApp() else { return false }
        return front.bundleID == screenshotUI || front.bundleID == field.appBundleID
    }

    /// Mouse-up can end a text selection; the event tap only reports mouse-down.
    private func installMouseUpMonitor() {
        guard mouseUpMonitor == nil, permissions.accessibility else { return }
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in
            MainActor.assumeIsolated {
                let services = AppServices.shared
                if services.screenshot.takesMouseUp() { return services.checkFieldAfterScreenshot() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { services.selectionMayHaveChanged() }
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
