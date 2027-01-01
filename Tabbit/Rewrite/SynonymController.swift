import AppKit
import os

/// Shows numbered synonyms on screen.
@MainActor
protocol SynonymPresenting: AnyObject {
    var isVisible: Bool { get }
    func show(_ words: [String], for field: FieldSnapshot)
    func hide()
}

/// Lists synonyms under a word the user selected; its number, with or without ⌃, swaps it. The model on this Mac finds them.
@MainActor
final class SynonymController {
    private let focus: FocusReading
    private let inserter: TextInserting
    private let presenter: SynonymPresenting
    private let backend: () -> CompletionBackend?
    private let preferences: Preferences
    private let pause: Duration
    private let check: Duration
    private let timing: CompletionEngine.Timing
    private let logger = Logger(subsystem: Brand.bundleID, category: "Synonyms")

    /// True while the list has to stay whatever the field says: during a screenshot its own windows can have the focus.
    var isHeld: () -> Bool = { false }

    private var task: Task<Void, Never>?
    private var words: [String] = []
    private var shownAt = Date.distantPast
    /// The key that swapped the word, until another key press: held down, it does not type over the new word.
    private var choiceKeyCode: UInt16?
    private var field: FieldSnapshot?
    /// The last swap, until any other key, a caret move or `undoLifetime` makes it final.
    private var lastSwap: Swap?

    private struct Swap {
        /// The field before the swap, with the original word selected.
        var field: FieldSnapshot
        var inserted: String
        var deadline: Date
    }

    /// - Parameter pause: how long a selection has to rest, so a word that is selected to be deleted, copied or typed
    ///   over costs nothing.
    /// - Parameter check: how often the field is looked at while the list shows.
    init(focus: FocusReading, inserter: TextInserting, presenter: SynonymPresenting,
         backend: @escaping () -> CompletionBackend?, preferences: Preferences, pause: Duration = .milliseconds(450),
         check: Duration = .milliseconds(500),
         timing: CompletionEngine.Timing = CompletionEngine.Timing()) {
        self.focus = focus
        self.inserter = inserter
        self.presenter = presenter
        self.backend = backend
        self.preferences = preferences
        self.pause = pause
        self.check = check
        self.timing = timing
    }

    /// Call after a mouse-up or a Shift-arrow selection.
    func selectionMayHaveChanged() {
        hide()
        guard preferences.showSynonyms, preferences.isActive else { return }
        task = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            await self?.find()
        }
    }

    /// Runs inside the event tap: decides at once, the field is touched afterwards. Any other key hides the list.
    func handle(_ key: KeyStroke) -> KeyDecision {
        if key.isRepeat, key.keyCode == choiceKeyCode { return .swallow }
        choiceKeyCode = nil
        if let swap = lastSwap, Date() < swap.deadline, KeyClassifier.matches(key, preferences.undoKey) {
            hide()
            task = Task { [weak self] in await self?.undo(swap) }
            return .swallow
        }
        let plainChoice = Date().timeIntervalSince(shownAt) < timing.choiceNumberGrace ? nil : KeyClassifier.plainChoiceIndex(of: key)
        guard let index = KeyClassifier.choiceIndex(of: key) ?? plainChoice, presenter.isVisible, words.indices.contains(index),
              let field else {
            hide()
            return .passThrough
        }
        let word = words[index]
        choiceKeyCode = key.keyCode
        hide()
        DispatchQueue.main.async { [weak self] in self?.replace(field, with: word) }
        return .swallow
    }

    func hide() {
        task?.cancel()
        task = nil
        words = []
        field = nil
        lastSwap = nil
        presenter.hide()
    }

    private func find() async {
        // Blocked apps (terminals) are never read.
        if let app = focus.frontmostApp(), preferences.isBlocked(bundleID: app.bundleID) { return }
        guard let field = focus.snapshot(), !field.selectedText.isEmpty,
              RequestGate.eligibility(of: field, preferences: preferences) == nil,
              let request = Synonyms.request(selection: field.selectedText, before: field.textBeforeCaret, after: field.textAfterCaret),
              let backend = backend(), backend.isReady else { return }
        var answer = ""
        do {
            for try await piece in backend.synonyms(request) { answer += piece }
        } catch {
            if !(error is CancellationError) { logger.error("Synonyms failed: \(error.localizedDescription)") }
            return
        }
        let words = Synonyms.parse(answer, for: request, swissSpelling: preferences.swissSpelling)
        guard !Task.isCancelled, !words.isEmpty, isStillSelected(field) else { return }
        self.words = words
        self.field = field
        presenter.show(words, for: field)
        shownAt = Date()
        await hideOnceGone(field)
    }

    /// A window can close without a key or a click, for example when another app closes it, and macOS does not always tell.
    /// Two looks in a row have to miss the word: a busy app can fail to answer one.
    private func hideOnceGone(_ field: FieldSnapshot) async {
        var misses = 0
        while misses < 2 {
            try? await Task.sleep(for: check)
            guard !Task.isCancelled else { return }
            misses = isHeld() || isStillSelected(field) ? 0 : misses + 1
        }
        hide()
    }

    private func replace(_ field: FieldSnapshot, with word: String) {
        let text = RewriteOutputCleaner.restoringSurroundingWhitespace(of: field.selectedText, to: word)
        guard isStillSelected(field), inserter.replaceSelection(with: text, in: field) else {
            logger.error("Could not swap the selected word")
            return
        }
        lastSwap = Swap(field: field, inserted: text, deadline: Date().addingTimeInterval(timing.undoLifetime))
    }

    /// Only where the caret still sits right behind the new word. The app can be slow to show it.
    private func undo(_ swap: Swap) async {
        for _ in 0...timing.resyncAttempts {
            if let current = focus.snapshot(), isSameField(current, swap.field), current.selectedText.isEmpty,
               TextRules.sameEnding(current.textBeforeCaret, swap.field.textBeforeCaret + swap.inserted) {
                if !inserter.deleteBackward(swap.inserted.count, in: current)
                    || !inserter.insert(swap.field.selectedText, into: current) {
                    logger.error("Could not bring the original word back")
                }
                return
            }
            try? await Task.sleep(for: timing.resync)
            guard !Task.isCancelled else { return }
        }
        logger.debug("Undo skipped: the field no longer ends with the new word")
    }

    private func isSameField(_ current: FieldSnapshot, _ field: FieldSnapshot) -> Bool {
        current.pid == field.pid && CFEqual(current.element, field.element) && !current.isSecure
    }

    private func isStillSelected(_ field: FieldSnapshot) -> Bool {
        guard let current = focus.snapshot() else { return false }
        return isSameField(current, field)
            && current.selectedText == field.selectedText && TextRules.sameEnding(current.textBeforeCaret, field.textBeforeCaret)
    }
}

/// The list of the numbered next words, under the selection.
@MainActor
final class SynonymStrip: SynonymPresenting {
    private var panel: OverlayPanel<ChoicesListView>?

    var isVisible: Bool { panel.map { $0.isVisible && $0.isOnActiveSpace } ?? false }

    func show(_ words: [String], for field: FieldSnapshot) {
        hide()
        guard let selection = RewriteSelectionGeometry.selectionRect(in: field),
              let screen = OverlayLayout.screenFrame(for: CGPoint(x: selection.midX, y: selection.midY), in: NSScreen.screens.map(\.frame))
        else { return }
        let metrics = OverlayMetrics(fontSize: field.fontSize, caretHeight: selection.height).pill
        let list = ChoicesList(words: words, metrics: metrics, scheme: .system)
        let frame = ChoicesList.frame(size: list.size, startX: selection.minX - metrics.bubbleHorizontalPadding,
                                       avoiding: selection, screen: screen, metrics: metrics)
        // A new panel each time: macOS can leave an old one on another desktop (`OverlayController`).
        let panel = OverlayPanel(rootView: ChoicesListView(list: list))
        panel.present(ChoicesListView(list: list), frame: OverlayLayout.pillPanelFrame(frame, metrics: metrics))
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
