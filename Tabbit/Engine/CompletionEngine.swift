import AppKit
import os

/// The suggestion loop: watches keys, asks the model after a pause, shows the result at the caret,
/// and inserts it word by word when the user accepts.
///
/// Keys are decided synchronously inside the event tap (`KeyPolicy`); everything slow — reading the field,
/// inserting text, talking to the model — happens afterwards on the main actor.
@MainActor
final class CompletionEngine {
    /// Called the moment the user accepts text (Tab, the whole-line key, an arrow or a typo fix); the bunny claps.
    var onAccepted: (() -> Void)?
    /// Called the moment the user takes an accept back with the undo key; the bunny says "oops".
    var onUndo: (() -> Void)?

    struct Timing {
        /// Added to the trigger delay so the target app has applied the keystroke and Accessibility reflects it.
        var settle: Duration = .milliseconds(25)
        /// Wait between re-reads while the field does not show the expected text yet.
        var resync: Duration = .milliseconds(30)
        var resyncAttempts = 3
        /// The longest the first request in a field waits for context. A little longer than the context service's
        /// own time box (`ContextService.Timing.budget`), so its answer is not lost to a tie; the service answers at
        /// the end of its time box, so the margin is only waited for when the main thread is held up, and then the
        /// request could not go on any sooner.
        var contextTimeout: Duration = .milliseconds(180)
        var contextLifetime: TimeInterval = 20
        /// Context that comes in while the user types joins the prompt once they stop this long (or in the next
        /// field): a different context makes the model read the whole prompt again.
        var contextPause: TimeInterval = 1
        /// Context that is still partial (a slow source missed the time box) is asked for again this much later.
        var contextRetry: Duration = .milliseconds(400)
        /// How long after an accept (or the previous undo) the undo key still takes it back.
        var undoLifetime: TimeInterval = 5
        /// After Tab, Shift-Tab or a click, focus may move to another field a little later (Chromium and WebKit
        /// update it asynchronously), so the field is read this much later. Only while About me has something to offer.
        var focusSettle: Duration = .milliseconds(60)
        /// A Tab this soon after an About me offer appeared in an empty field still moves focus.
        var focusTabGrace: TimeInterval = 0.35
    }

    /// A suggestion from Settings › About me. It is a completion like any other (accepted word by word, undone,
    /// counted); this only says where it came from.
    private struct AboutMeOffer {
        /// Set when a form field asked for it: Esc and undo then leave that field alone for the session.
        var formField: FieldKind?
        /// When it appeared in an empty field, for the Tab grace.
        var shownInEmptyFieldAt: Date?
        /// The writer's name on the line after a sign-off (`SignOffName`). Turned down like a form field's detail: Esc
        /// and undo stop it in that field for the session.
        var isSignOff = false

        /// What Esc and undo turn down in the field it was shown in, for the rest of the session. The sign-off name
        /// is kept as `.fullName`: a mail body is never a form field that asks for it.
        var declinedKind: FieldKind? { isSignOff ? .fullName : formField }
    }

    private struct ActiveSuggestion {
        let id: UUID
        let kind: Suggestion.Kind
        var progress: SuggestionProgress
        /// The latest snapshot of the field the suggestion belongs to.
        var field: FieldSnapshot
        /// The user typed through part of the suggestion and `field` has not been read since: the text after the caret
        /// may have changed (an app that pairs brackets and quotes), so → and ⌥→ do not accept until it is.
        var isFieldStale = false
        /// The end of the field's text before the caret when the suggestion appeared.
        let prefixTail: String
        /// `prefixTail` is all the text there was before the caret (set for completions, where it marks the spot of
        /// one the user turns down).
        var prefixIsWholeText = false
        /// For typo fixes: the misspelled word without its separator.
        let typoWord: String?
        /// For completions offered straight from a learned phrase: that phrase. Undoing one stops the phrase
        /// from being offered again this session.
        var phrase: String? = nil
        /// On the copy kept for undo: the sentences that accept finished and queued for learning. Undoing the accept
        /// takes them all back, even when the sentence tracker can no longer follow the edit.
        var queuedSentences: [String] = []
        var isShownRecorded: Bool
        /// Set for details from About me.
        var aboutMe: AboutMeOffer? = nil

        var isTypo: Bool { typoWord != nil }
        var isShortcut: Bool { if case .shortcut = kind { return true }; return false }
        /// Accepting swaps text the user typed for the whole suggestion (a typo fix or a text shortcut).
        var replacesTypedText: Bool { isTypo || isShortcut }

        /// What the field should end with once everything typed or accepted so far has arrived.
        var expectedPrefixTail: String {
            String((prefixTail + progress.consumed).suffix(TextRules.comparisonLength))
        }
    }

    /// A suggestion the user typed something else over. It counts towards turning it down only once the next key
    /// shows they kept what they typed: a Delete right after means a slip, not a no.
    private struct TypeOver {
        let field: FieldSnapshot
        let text: String
        let prefix: String
        let prefixIsWholeText: Bool
    }

    private static let maximumPendingWords = 64
    private static let maximumPendingSentences = 8

    private let preferences: Preferences
    private let keyMonitor: KeyMonitoring
    private let focus: FocusReading
    private let inserter: TextInserting
    private let presenter: SuggestionPresenting
    private let backend: () -> CompletionBackend?
    private let contextCache: ContextCache?
    private let stats: StatsRecording
    private let vocabulary: VocabularyStore
    private let phrases: PhraseStore
    private let typoDetector: TypoDetector
    private let languageDetector: LanguageDetector
    private let timing: Timing
    private let logger = Logger(subsystem: Brand.bundleID, category: "Engine")

    private var active: ActiveSuggestion?
    /// Bumped whenever pending work becomes stale; async steps compare it before touching state.
    private var generation = 0
    private var requestTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var wordTracker = TypedWordTracker()
    /// Words the user finished typing, counted once the next snapshot shows the field is eligible.
    private var pendingTypedWords: [String] = []
    private var sentenceTracker = TypedSentenceTracker()
    /// Sentences the user finished, offered to phrase learning once the next snapshot shows the field is eligible
    /// and nothing can still change them (a typo fix on offer, an accept the undo key could take back).
    private var pendingSentences: [String] = []
    /// Text the last keystroke or insertion puts before the caret; a request waits until the field shows it.
    private var expectedTail: String?
    /// The last key was Return or Enter passing through: a request may wait for its line break (`isBehind`).
    private var expectsLineBreak = false
    /// Lower-cased words whose typo fix the user dismissed this session.
    private var declinedTypos: Set<String> = []
    /// Accepts the undo key can take back; cleared by anything else the user does.
    private var undoHistory: UndoHistory<ActiveSuggestion>
    /// Bumped whenever the undo history is forgotten; an undo still in flight stops before touching the field.
    private var undoGeneration = 0
    /// The undo in flight. Each undo waits for the previous one, so quick presses walk back in order.
    private var undoTask: Task<Void, Never>?
    /// Form fields (element and kind) whose About me offer the user turned down this session, with Esc or by undoing it,
    /// and fields where they turned down the name after a sign-off (as `.fullName`).
    private var declinedAboutMe: [(element: AXUIElement, kind: FieldKind)] = []
    private static let maximumDeclinedAboutMe = 32
    /// Completions the user turned down in the field they are in (`rejectionsField`). Forgotten in another field or
    /// app, and when Tabbit pauses or stops (`forgetTurnedDown`).
    private var rejections = SuggestionRejections()
    private var rejectionsField: (pid: pid_t, element: AXUIElement, bundleID: String)?
    /// The suggestion the last key typed over, until the next key shows whether the user kept what they typed.
    private var pendingTypeOver: TypeOver?

    init(
        preferences: Preferences,
        keyMonitor: KeyMonitoring,
        focus: FocusReading,
        inserter: TextInserting,
        presenter: SuggestionPresenting,
        backend: @escaping () -> CompletionBackend?,
        context: ContextProviding?,
        stats: StatsRecording,
        vocabulary: VocabularyStore,
        phrases: PhraseStore? = nil,
        typoDetector: TypoDetector? = nil,
        languageDetector: LanguageDetector? = nil,
        timing: Timing = Timing()
    ) {
        self.preferences = preferences
        self.keyMonitor = keyMonitor
        self.focus = focus
        self.inserter = inserter
        self.presenter = presenter
        self.backend = backend
        self.contextCache = context.map {
            ContextCache(provider: $0, timeout: timing.contextTimeout, lifetime: timing.contextLifetime,
                         pause: timing.contextPause, retryDelay: timing.contextRetry)
        }
        self.stats = stats
        self.vocabulary = vocabulary
        self.phrases = phrases ?? PhraseStore(preferences: preferences)
        self.typoDetector = typoDetector ?? TypoDetector(spellChecker: SystemSpellChecker.shared)
        self.languageDetector = languageDetector ?? LanguageDetector()
        self.timing = timing
        self.undoHistory = UndoHistory(lifetime: timing.undoLifetime)
    }

    func start() {
        keyMonitor.onKey = { [weak self] key in self?.handle(key) ?? .passThrough }
        keyMonitor.onCaretMayHaveMoved = { [weak self] in self?.caretMayHaveMoved() }
        keyMonitor.onClick = { [weak self] in self?.fieldMayHaveFocused() }
    }

    func stop() {
        keyMonitor.onKey = nil
        keyMonitor.onCaretMayHaveMoved = nil
        keyMonitor.onClick = nil
        caretMayHaveMoved()
        forgetTurnedDown()
    }

    /// Hides the current suggestion and drops pending work, e.g. after a setting or shortcut turned suggestions off.
    /// Also forgets what the undo key could take back.
    func dismissSuggestion() {
        cancelPendingWork()
        endSession()
        forgetUndo()
        if !preferences.isActive { forgetTurnedDown() }
    }

    /// True while the undo key would take back the last accept (for UI hints such as onboarding).
    var canUndo: Bool { undoHistory.canUndo(at: Date()) }

    // MARK: Keys (inside the event tap)

    private func handle(_ key: KeyStroke) -> KeyDecision {
        // Any key is typing, also one that brings no request (typing through a suggestion): context waits for a pause.
        contextCache?.noteTyping()
        let isUndoKey = KeyClassifier.matches(key, preferences.undoKey)
        let intent = KeyClassifier.intent(of: key, acceptWord: preferences.acceptWordKey, acceptAll: preferences.acceptAllKey,
                                          arrowAccepts: preferences.acceptWithArrowKeys && !isUndoKey)
        let undoRequested = isUndoKey && undoHistory.canUndo(at: Date())
        var showing = shownSuggestion
        // Tabbing through a form: a Tab right after an offer appeared in an empty field still moves on.
        if intent == .acceptWord, key.keyCode == KeyClassifier.tabKeyCode,
           let shownAt = active?.aboutMe?.shownInEmptyFieldAt, Date().timeIntervalSince(shownAt) < timing.focusTabGrace {
            showing = nil
        }
        let plan = KeyPolicy.plan(for: intent, showing: showing, undoRequested: undoRequested)
        expectsLineBreak = plan == .restart && intent == .other && KeyClassifier.endsLine(key)
        trackTyping(key, intent: intent, plan: plan)
        trackSentences(key, intent: intent, plan: plan)
        settleTypeOver(after: intent)

        switch plan {
        case .acceptNextWord, .acceptSentence, .acceptAll, .undo:
            break
        case .advance, .dismiss, .restart:
            // Anything else the user does makes the last accept final.
            forgetUndo()
        }

        switch plan {
        case .acceptNextWord:
            accept(.word)
        case .acceptSentence:
            accept(.sentence)
        case .acceptAll:
            accept(.all)
        case .advance(let typed):
            advance(by: typed)
        case .dismiss:
            if intent == .escape, let active {
                // Esc on a form field's About me offer or on the sign-off name: that field is left alone for the rest
                // of the session.
                if let kind = active.aboutMe?.declinedKind { declineAboutMe(kind, in: active.field) }
                // Esc on a completion: it does not come back here.
                if showing != nil, !active.replacesTypedText {
                    turnDown(String(active.progress.remaining), after: active.prefixTail + active.progress.consumed,
                             prefixIsWholeText: active.prefixIsWholeText, in: active.field)
                }
            }
            dismissSuggestion()
            // No request follows to show the field is still eligible, and the next one may read another field
            // (⌘L, ⌃Tab, a message sent with ⌘Return): what was typed so far is not counted.
            dropPendingText()
        case .restart:
            if intent.typedText != nil, showing != nil, let active, !active.replacesTypedText {
                pendingTypeOver = TypeOver(field: active.field, text: String(active.progress.remaining),
                                           prefix: active.prefixTail + active.progress.consumed,
                                           prefixIsWholeText: active.prefixIsWholeText)
            }
            dismissSuggestion()
            expectedTail = intent.typedText
            scheduleRequest(movingFocus: key.keyCode == KeyClassifier.tabKeyCode)
        case .undo:
            undoLastAccept()
        }
        return plan.decision
    }

    private var shownSuggestion: ShownSuggestion? {
        guard let active, presenter.isVisible else { return nil }
        return ShownSuggestion(remaining: active.progress.remaining, isTypo: active.replacesTypedText,
                               isAtLineEnd: !active.isFieldStale && active.field.isKnownToBeAtLineEnd)
    }

    private func trackTyping(_ key: KeyStroke, intent: KeyIntent, plan: KeyPlan) {
        switch (intent, plan) {
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .undo):
            wordTracker.reset()
        case (.text(let text), _):
            pendingTypedWords += wordTracker.type(text)
            if pendingTypedWords.count > Self.maximumPendingWords {
                pendingTypedWords.removeFirst(pendingTypedWords.count - Self.maximumPendingWords)
            }
        case (.deleteBackward, _) where KeyClassifier.deletesMoreThanOneCharacter(key):
            wordTracker.reset()
        case (.deleteBackward, _):
            wordTracker.deleteBackward()
        case (.escape, _):
            break
        default:
            wordTracker.reset()
        }
    }

    /// Follows the sentence being written. Accepts and undos are followed where they change the text
    /// (`accept`, `undoLastAccept`), so a sentence finished with Tabbit's help still counts.
    private func trackSentences(_ key: KeyStroke, intent: KeyIntent, plan: KeyPlan) {
        switch (intent, plan) {
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .undo):
            break
        case (.text(let text), _):
            queueSentences(sentenceTracker.type(text))
        case (.deleteBackward, _) where !KeyClassifier.deletesMoreThanOneCharacter(key):
            sentenceTracker.deleteBackward()
        case (.escape, _):
            break
        case _ where KeyClassifier.endsLine(key) && plan != .dismiss:
            if let line = sentenceTracker.finishLine() { queueSentences([line]) }
        default:
            // Arrows, paste, ⌥Delete and shortcuts (⌘Return too: no request follows to check the field it sent from):
            // the text around the caret is no longer what was typed.
            sentenceTracker.abandon()
        }
    }

    /// Follows a typo fix or an undo. When it reached back into a sentence that is still waiting to be learned
    /// from, that sentence is replaced by the one the edit leaves behind. An undo also passes the sentences the
    /// accept it takes back had queued (`takingBack`); they are dropped whether or not the tracker could follow.
    /// Returns the sentences the edit finished.
    @discardableResult
    private func applySentenceEdit(removing count: Int, with text: String, takingBack queued: [String] = []) -> [String] {
        let edit = sentenceTracker.replaceEnd(removing: count, with: text)
        var takenBack = queued
        if let reopened = edit.reopened, !takenBack.contains(reopened) { takenBack.append(reopened) }
        for sentence in takenBack {
            if let index = pendingSentences.lastIndex(of: sentence) { pendingSentences.remove(at: index) }
        }
        queueSentences(edit.finished)
        return edit.finished
    }

    private func queueSentences(_ sentences: [String]) {
        guard !sentences.isEmpty else { return }
        pendingSentences += sentences
        if pendingSentences.count > Self.maximumPendingSentences {
            pendingSentences.removeFirst(pendingSentences.count - Self.maximumPendingSentences)
        }
    }

    private func advance(by typed: String) {
        guard active?.progress.consumeTyped(typed) == true, let active else { return }
        if active.progress.remaining.isEmpty {
            endSession()
            expectedTail = typed
            scheduleChainedRequest(after: active)
        } else {
            self.active?.isFieldStale = true
            scheduleRefresh()
        }
    }

    /// How much of a completion one accept takes: a word (Tab, ⌥→), up to the sentence end (→) or all of it (`).
    private enum AcceptAmount { case word, sentence, all }

    private func accept(_ amount: AcceptAmount) {
        guard let current = active else { return }
        let field = current.field
        switch current.kind {
        case .typo(let fix):
            let word = current.typoWord
            var accepted = current
            accepted.queuedSentences = applySentenceEdit(removing: fix.original.count, with: fix.corrected)
            undoHistory.record(.typo(fix), snapshot: accepted, sessionID: current.id, at: Date())
            onAccepted?()
            cancelPendingWork()
            endSession(declined: false)
            DispatchQueue.main.async { [weak self] in
                self?.applyTypoFix(fix, word: word, in: field)
            }
        case .shortcut(let expansion):
            // The expansion is the user's own saved text, not something they wrote here: never learned from.
            sentenceTracker.abandon()
            undoHistory.record(.shortcut(expansion), snapshot: current, sessionID: current.id, at: Date())
            onAccepted?()
            cancelPendingWork()
            endSession(declined: false)
            DispatchQueue.main.async { [weak self] in
                self?.applyShortcut(expansion, in: field)
            }
        case .completion:
            var progress = current.progress
            let chunk: String
            switch amount {
            case .word: chunk = progress.takeNextChunk()
            case .all: chunk = progress.takeRest()
            // An About me detail is one fact: → never cuts it at an abbreviation's full stop ("Bahnhofstr. 12").
            case .sentence: chunk = current.aboutMe != nil ? progress.takeRest() : progress.takeThroughSentenceEnd()
            }
            guard !chunk.isEmpty else { return }
            var accepted = current
            accepted.progress = progress
            if current.aboutMe != nil {
                // The user's own saved detail, like a text shortcut: the sentence around it is never learned.
                sentenceTracker.abandon()
            } else {
                accepted.queuedSentences = sentenceTracker.type(chunk)
            }
            undoHistory.record(.completion(chunk), snapshot: accepted, sessionID: current.id, at: Date())
            queueSentences(accepted.queuedSentences)
            onAccepted?()
            active?.progress = progress
            DispatchQueue.main.async { [weak self] in
                self?.insertAccepted(chunk, into: field, suggestionID: current.id)
            }
        }
    }

    private func caretMayHaveMoved() {
        focus.forgetCaretEstimate()
        dismissSuggestion()
        pendingTypeOver = nil
        wordTracker.reset()
        pendingTypedWords.removeAll()
        sentenceTracker.reset()
        pendingSentences.removeAll()
        expectedTail = nil
        expectsLineBreak = false
        languageDetector.forget()
        // Another app came to the front: what was turned down in the field left behind is forgotten.
        if let known = rejectionsField, focus.frontmostApp()?.bundleID != known.bundleID { forgetTurnedDown() }
    }

    // MARK: Accepting

    private func insertAccepted(_ chunk: String, into field: FieldSnapshot, suggestionID: UUID) {
        guard inserter.insert(chunk, into: field) else {
            logger.error("Could not insert the accepted text")
            sentenceTracker.abandon()
            forgetUndo()
            if active?.id == suggestionID { endSession() }
            return
        }
        stats.recordAccepted(words: WordChunker.wordCount(chunk), keystrokesSaved: max(0, chunk.count - 1), app: field.appName)

        guard let active, active.id == suggestionID else { return }
        if active.progress.remaining.isEmpty {
            endSession()
            expectedTail = chunk
            scheduleChainedRequest(after: active)
        } else {
            scheduleRefresh()
        }
    }

    private func applyTypoFix(_ fix: TypoFix, word: String?, in field: FieldSnapshot) {
        guard inserter.deleteBackward(fix.original.count, in: field),
              inserter.insert(fix.corrected, into: field) else {
            logger.error("Could not apply a typo fix")
            sentenceTracker.abandon()
            forgetUndo()
            return
        }
        stats.recordTypoAccepted(app: field.appName)
        if let word { vocabulary.suppress(word) }
        expectedTail = fix.corrected
        scheduleRequest()
    }

    // MARK: Undo

    /// Takes back the newest accept: deletes what it inserted (or puts the misspelled word back). A completion is not
    /// shown again, and stays turned down at that spot: the user said no, and a Tab right after should do what Tab
    /// does. A typo fix or a text shortcut shows again, so the accept key can still take it.
    /// Runs inside the event tap: only bookkeeping here, the field is touched afterwards.
    private func undoLastAccept() {
        guard let entry = undoHistory.takeLast(at: Date()) else { return }
        onUndo?()
        cancelPendingWork()

        // The live suggestion if it is still the one the accept came from (keeps text streamed since).
        var suggestion = active.flatMap { $0.id == entry.sessionID ? $0 : nil } ?? entry.snapshot
        endSession(declined: false)
        if entry.edit.isShortcut {
            // The expansion was never followed as a sentence; the trigger coming back is not one either.
            sentenceTracker.abandon()
        } else {
            applySentenceEdit(removing: entry.edit.inserted.count, with: entry.edit.restored,
                              takingBack: entry.snapshot.queuedSentences)
        }
        let tails = Self.undoTails(for: entry.edit, suggestion: suggestion)
        if case .completion(let chunk) = entry.edit {
            if suggestion.progress.giveBack(chunk) {
                // Undo means no: what the accept took is not offered here again.
                turnDown(String(suggestion.progress.remaining), after: suggestion.prefixTail + suggestion.progress.consumed,
                         prefixIsWholeText: suggestion.prefixIsWholeText, in: suggestion.field)
            } else {
                logger.error("The undone text is not part of the suggestion")
            }
        }

        let generation = undoGeneration
        let previous = undoTask
        undoTask = Task { [weak self] in
            await previous?.value
            await self?.performUndo(entry.edit, restoring: suggestion, tails: tails, generation: generation)
        }
    }

    /// What the field ends with before and after undoing `edit`, given the suggestion right after the accept.
    private static func undoTails(for edit: AcceptedEdit, suggestion: ActiveSuggestion) -> (before: String, after: String) {
        switch edit {
        case .completion:
            let before = suggestion.prefixTail + suggestion.progress.consumed
            return (before, String(before.dropLast(edit.inserted.count)))
        case .typo(let fix):
            let after = suggestion.prefixTail
            return (String(after.dropLast(fix.original.count)) + fix.corrected, after)
        case .shortcut(let expansion):
            // Expansions can be long: compare only the end of the field, like every other check.
            let after = suggestion.prefixTail
            let before = String(after.dropLast(expansion.trigger.count)) + expansion.text
            return (String(before.suffix(TextRules.comparisonLength)), String(after.suffix(TextRules.comparisonLength)))
        }
    }

    private func performUndo(_ edit: AcceptedEdit, restoring suggestion: ActiveSuggestion,
                             tails: (before: String, after: String), generation: Int) async {
        let pid = suggestion.field.pid
        guard let field = await undoSnapshot(pid: pid, endingWith: tails.before, generation: generation) else {
            logger.debug("Undo skipped: the field no longer ends with the accepted text")
            if generation == undoGeneration { forgetUndo() }
            return
        }
        guard inserter.deleteBackward(edit.inserted.count, in: field),
              edit.restored.isEmpty || inserter.insert(edit.restored, into: field) else {
            logger.error("Could not undo an accept")
            if generation == undoGeneration { forgetUndo() }
            return
        }
        recordUndone(edit, suggestion: suggestion, app: field.appName)
        // A form field's detail or the sign-off name taken back: the field stays as the user left it, and is left alone
        // from now on.
        if let kind = suggestion.aboutMe?.declinedKind {
            declineAboutMe(kind, in: field)
            return
        }
        // A completion taken back stays gone (`undoLastAccept` turned it down).
        guard suggestion.replacesTypedText else { return }

        let staleTail = tails.before == tails.after ? nil : tails.before
        guard let updated = await undoSnapshot(pid: pid, endingWith: tails.after, unlike: staleTail, generation: generation),
              generation == undoGeneration else {
            logger.debug("Undo done, but the field did not catch up to show the suggestion again")
            return
        }
        var restored = suggestion
        restored.field = updated
        restored.isFieldStale = false
        restored.isShownRecorded = true
        let text = restored.progress.text
        guard !text.isEmpty else { return }
        active = restored
        presenter.show(Suggestion(id: restored.id, kind: restored.kind, text: text), for: updated)
    }

    /// Reads the field until it ends with `tail` (and, when given, no longer with `staleTail`).
    /// Nil when it never does, the app changed, the field is secure or the undo was forgotten meanwhile.
    private func undoSnapshot(pid: pid_t, endingWith tail: String, unlike staleTail: String? = nil,
                              generation: Int) async -> FieldSnapshot? {
        for attempt in 0...timing.resyncAttempts {
            guard generation == undoGeneration, !Task.isCancelled else { return nil }
            if let field = focus.snapshot(), field.pid == pid, !field.isSecure,
               TextRules.text(field.textBeforeCaret, endsWith: tail),
               staleTail.map({ !TextRules.text(field.textBeforeCaret, endsWith: $0) }) ?? true {
                return field
            }
            if attempt < timing.resyncAttempts {
                guard await pause(timing.resync) else { return nil }
            }
        }
        return nil
    }

    private func recordUndone(_ edit: AcceptedEdit, suggestion: ActiveSuggestion, app: String) {
        let undoStats = stats as? StatsUndoRecording
        switch edit {
        case .completion:
            undoStats?.recordAcceptUndone(words: edit.wordCount, keystrokesSaved: edit.keystrokesSaved, app: app)
            // The phrase came up where the user did not want it: stop offering it for the rest of the session.
            if let phrase = suggestion.phrase { phrases.suppress(phrase) }
        case .typo:
            undoStats?.recordTypoUndone(app: app)
            // The user meant the word as typed: it may be a name worth learning after all.
            if let word = suggestion.typoWord { vocabulary.unsuppress(word) }
        case .shortcut:
            undoStats?.recordAcceptUndone(words: edit.wordCount, keystrokesSaved: edit.keystrokesSaved, app: app)
        }
    }

    /// Makes the last accept final: the undo key goes back to its normal meaning.
    private func forgetUndo() {
        undoHistory.clear()
        undoGeneration &+= 1
    }

    /// After typing or inserting, re-reads the field so the rest of the suggestion follows the caret.
    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in await self?.refreshActiveSuggestion() }
    }

    private func refreshActiveSuggestion() async {
        guard await pause(timing.settle) else { return }
        for attempt in 0...timing.resyncAttempts {
            guard let current = active else { return }
            if let field = focus.snapshot(), field.pid == current.field.pid,
               TextRules.text(field.textBeforeCaret, endsWith: current.expectedPrefixTail) {
                active?.field = field
                active?.isFieldStale = false
                presenter.update(remainingText: String(current.progress.remaining), for: field)
                return
            }
            if attempt < timing.resyncAttempts {
                guard await pause(timing.resync) else { return }
            }
        }
        logger.debug("The field no longer matches the suggestion")
        dismissSuggestion()
        scheduleRequest()
    }

    // MARK: Requests

    /// Asks for the next suggestion once the last one is used up, unless it ended a sentence: what follows ". " is a
    /// guess, so the next suggestion waits for the next key. So does what follows the name under a sign-off (a title,
    /// a phone number: a guess about the user).
    private func scheduleChainedRequest(after suggestion: ActiveSuggestion) {
        guard suggestion.aboutMe?.isSignOff != true, let last = suggestion.progress.text.last,
              !CaretPosition.sentenceEnders.contains(last) else { return }
        scheduleRequest()
    }

    /// `movingFocus`: Tab or Shift-Tab passed through, so focus may be on its way to another field. The field is then
    /// read a little later (`Timing.focusSettle`), but only while About me has something to offer.
    private func scheduleRequest(movingFocus: Bool = false) {
        cancelPendingWork()
        guard preferences.isActive else {
            pendingTypedWords.removeAll()
            pendingSentences.removeAll()
            forgetTurnedDown()
            return
        }
        let extraDelay: Duration = movingFocus && AboutMeFacts(preferences: preferences).hasAny ? timing.focusSettle : .zero
        let generation = generation
        requestTask = Task { [weak self] in await self?.runRequest(generation: generation, extraDelay: extraDelay) }
    }

    private func cancelPendingWork() {
        generation &+= 1
        requestTask?.cancel()
        requestTask = nil
    }

    private func isCurrent(_ generation: Int) -> Bool {
        generation == self.generation && !Task.isCancelled
    }

    private func runRequest(generation: Int, extraDelay: Duration = .zero) async {
        let delay = timing.settle + .milliseconds(max(0, preferences.triggerDelayMs)) + extraDelay
        guard await pause(delay), isCurrent(generation) else { return }

        // Cheap check first, so blocked apps (terminals) are never even read.
        if let app = focus.frontmostApp(), app.bundleID == Brand.bundleID || preferences.isBlocked(bundleID: app.bundleID) {
            pendingTypedWords.removeAll()
            pendingSentences.removeAll()
            forgetTurnedDown()
            return
        }
        guard let field = await settledSnapshot(generation: generation) else {
            // Unreadable (or never caught up), so not known to be eligible. A later request may well read another
            // field, e.g. after ⌘T from a blocked site whose field was slow to answer.
            if isCurrent(generation) { dropPendingText() }
            return
        }
        useRejections(of: field)
        if let rejection = RequestGate.eligibility(of: field, preferences: preferences) {
            pendingTypedWords.removeAll()
            pendingSentences.removeAll()
            logger.debug("No suggestion: \(rejection.rawValue, privacy: .public)")
            return
        }
        flushTypedWords(app: field.appName)

        // About me: a form field that asks for one of the user's details gets that detail and nothing else (the
        // model's guesses there are junk). A typed text shortcut still expands.
        let facts = AboutMeFacts(preferences: preferences)
        let purpose = aboutMePurpose(of: field, facts: facts)
        if case .asks(let kind) = purpose {
            flushSentences()
            if RequestGate.caretRejection(for: field) == nil,
               !(RequestGate.suggestionRejection(for: field) == nil && showShortcut(for: field)) {
                showAboutMeField(kind, facts: facts, in: field)
            }
            return
        }

        if let rejection = RequestGate.suggestionRejection(for: field) {
            // A half-typed email ("alex.muster@ex") is exactly what the link rule turns down.
            if rejection == .linkOrAddress, purpose == .unknown, showAboutMeText(in: field, facts: facts) {
                flushSentences()
                return
            }
            flushSentences()
            logger.debug("No suggestion: \(rejection.rawValue, privacy: .public)")
            return
        }

        // A text shortcut is known for sure: offer it first, even with no model loaded.
        if showShortcut(for: field) { flushSentences(); return }
        // So is the user's own detail after "my email is", or the rest of their email: no model either.
        if purpose == .unknown, showAboutMeText(in: field, facts: facts) { flushSentences(); return }
        // And their name on the line after "Best regards," in mail, a line start the model is never asked at.
        if purpose == .unknown, showSignOffName(in: field, facts: facts) { flushSentences(); return }
        if preferences.fixTypos,
           let match = typoDetector.fix(prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                        vocabulary: vocabulary.words + phrases.terms, declined: declinedTypos,
                                        language: languageDetector.language(for: field), swissSpelling: preferences.swissSpelling) {
            // The sentences wait: accepting the fix changes the one just finished ("… tomorow. " → "… tomorrow. "),
            // and the misspelled version must not count towards learning it.
            showTypo(match, in: field)
            return
        }
        flushSentences()
        // A learned phrase is known for sure: offer it at once, even with no model loaded.
        if showPhrase(for: field) { return }
        // Where the model mostly guesses (a line start, finished text, a single word), it is not asked.
        if let rejection = RequestGate.modelRejection(for: field) {
            logger.debug("No model suggestion: \(rejection.rawValue, privacy: .public)")
            return
        }
        await streamCompletion(for: field, generation: generation)
    }

    /// The rest of the learned phrase the user is typing, through the same path as a model's suggestion (so the
    /// accept keys, undo and statistics treat it the same). False when no phrase fits.
    private func showPhrase(for field: FieldSnapshot) -> Bool {
        guard let match = phrases.continuation(forPrefix: field.textBeforeCaret),
              let cleaned = CompletionCleaner.clean(match.rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(maxSuggestionWords, Self.minimumPhraseWords)),
              showCompletion(cleaned.text, requestedFor: field, phrase: match.phrase) != nil else { return false }
        // Nothing streams after this, so it counts as shown right away.
        recordShownIfNeeded()
        return true
    }

    private var maxSuggestionWords: Int { min(max(preferences.suggestionLength, 1), 10) }
    /// A learned phrase is the writer's own text, not a guess: it may run longer than a model suggestion.
    static let minimumPhraseWords = 6

    /// A snapshot that already contains the last keystroke, or nil if the field never caught up.
    private func settledSnapshot(generation: Int) async -> FieldSnapshot? {
        for attempt in 0...timing.resyncAttempts {
            guard isCurrent(generation), let field = focus.snapshot() else { return nil }
            // Secure fields are never read, so the typed text never shows up in them. Hand the snapshot over at once
            // so the eligibility check turns it down and drops what was typed there.
            if field.isSecure { return field }
            guard isBehind(field) else { return field }
            if attempt < timing.resyncAttempts {
                guard await pause(timing.resync) else { return nil }
            }
        }
        logger.debug("No suggestion: the field did not show the typed text in time")
        return nil
    }

    /// The field does not show the last keystroke yet: the typed text, or the line break of a Return after a sign-off
    /// in mail, where the name is offered on the new line (Chromium web mail may apply it a little later). Other line
    /// breaks are not waited for: nothing is offered at a line start.
    private func isBehind(_ field: FieldSnapshot) -> Bool {
        if let expected = expectedTail { return !TextRules.text(field.textBeforeCaret, endsWith: expected) }
        return expectsLineBreak && AppCatalog.isMail(bundleID: field.appBundleID, host: field.browserHost)
            && AboutMeFacts(preferences: preferences).value(for: .fullName) != nil
            && SignOffName.isAtEndOfSignOff(field.textBeforeCaret)
    }

    /// Forgets the words and sentences waiting for a request to show their field is eligible.
    private func dropPendingText() {
        pendingTypedWords.removeAll()
        pendingSentences.removeAll()
    }

    /// Counts and learns from the words the user typed, now that the field is known to be eligible.
    private func flushTypedWords(app: String) {
        guard !pendingTypedWords.isEmpty else { return }
        stats.recordTypedWords(pendingTypedWords.count, app: app)
        for word in pendingTypedWords {
            vocabulary.observe(typedWord: word)
        }
        pendingTypedWords.removeAll()
    }

    /// Learns from the sentences the user finished, now that the field is known to be eligible. Not while the undo
    /// key could still take an accept back: the sentence it finished would then be one the user rejected. They are
    /// learned from at the next request after that.
    private func flushSentences() {
        guard !pendingSentences.isEmpty, !undoHistory.canUndo(at: Date()) else { return }
        for sentence in pendingSentences {
            phrases.observe(sentence: sentence)
        }
        pendingSentences.removeAll()
    }

    private func showTypo(_ match: TypoMatch, in field: FieldSnapshot) {
        let suggestion = Suggestion(kind: .typo(match.fix), text: match.fix.corrected)
        active = ActiveSuggestion(
            id: suggestion.id, kind: suggestion.kind, progress: SuggestionProgress(text: match.fix.corrected), field: field,
            prefixTail: String(field.textBeforeCaret.suffix(TextRules.comparisonLength)),
            typoWord: match.word, isShownRecorded: true
        )
        presenter.show(suggestion, for: field)
        stats.recordTypoOffered(app: field.appName)
    }

    private func streamCompletion(for field: FieldSnapshot, generation: Int) async {
        guard let backend = backend(), backend.isReady else {
            logger.debug("No suggestion: no model is ready")
            return
        }
        let context = await contextIfEnabled(for: field)
        guard isCurrent(generation) else { return }

        let maxWords = maxSuggestionWords
        var request = CompletionRequest(
            prefix: field.textBeforeCaret, suffix: field.textAfterCaret, context: context,
            vocabulary: vocabulary.words, phrases: phrases.phrases, maxWords: maxWords, appName: field.appName,
            writerName: preferences.userName, writingStyle: preferences.writingStyle(forBundleID: field.appBundleID, host: field.browserHost)
        )
        request.language = languageDetector.language(for: field)
        request.swissSpelling = preferences.swissSpelling
        // Only for the content rules: the details never go into a prompt.
        request.ownFacts = AboutMeFacts(preferences: preferences).guardExemptions
        var raw = ""
        var suggestionID: UUID?
        /// The start of a suggestion the user turned down here ("the" of "the cat"), waiting for the rest of the stream
        /// to show whether it is that one again or another ("the dog").
        var held: String?
        /// A chat model's reply that finishes the typed word but came with a space ("invo" + " ice.") loses it.
        var joinsTypedWord = false
        /// The first word is checked once, as it comes in: the words streamed after it never change it.
        var checkedFirstWord = false
        /// The text so far only finishes the typed word, by too little to show (`ValueFloor`).
        var isBelowFloor = false
        do {
            for try await piece in backend.complete(request) {
                guard isCurrent(generation) else { return }
                raw += piece
                guard let cleaned = CompletionCleaner.clean(raw, prefix: request.prefix, suffix: request.suffix) else {
                    continue
                }
                var text = cleaned.text
                // Only Apple Intelligence answers as a chat (`ReplyJoiner`); the other backends continue the text and
                // finish the typed word themselves.
                if !checkedFirstWord, backend.kind == .apple {
                    switch chatWordJoin(text, request: request) {
                    case .keep: break
                    case .join: joinsTypedWord = true
                    case .drop:
                        logger.debug("No suggestion: the reply splits the typed word")
                        return
                    }
                }
                if joinsTypedWord { text = String(text.drop(while: \.isWhitespace)) }
                if !checkedFirstWord {
                    guard finishesARealWord(text, request: request) else {
                        logger.debug("No suggestion: it would not finish the typed word into a known one")
                        return
                    }
                    checkedFirstWord = true
                }
                if let suggestionID {
                    guard active?.id == suggestionID else { return }
                    extendActiveSuggestion(to: text)
                } else if ValueFloor.isWorthShowing(spelled(text), after: request.prefix) {
                    if !cleaned.isFinal, startsATurnedDownOne(text, in: field) {
                        held = text
                        continue
                    }
                    guard let shownID = showCompletion(text, requestedFor: field) else { return }
                    suggestionID = shownID
                } else {
                    // Not shown yet, so nothing flashes: it may still grow past the floor as the next word comes in.
                    isBelowFloor = true
                }
                if cleaned.isFinal { break }
            }
        } catch is CancellationError {
            return
        } catch {
            logger.error("Completion failed: \(error.localizedDescription)")
        }
        guard isCurrent(generation) else { return }
        if suggestionID == nil, held == nil, isBelowFloor {
            logger.debug("No suggestion: it only finishes the typed word, by too little")
        }
        // The stream ended on only the start of what was turned down ("the" of "the cat"): that is another suggestion.
        if suggestionID == nil, let held { suggestionID = showCompletion(held, requestedFor: field) }
        guard let suggestionID, active?.id == suggestionID else { return }
        recordShownIfNeeded()
    }

    /// When the caret is inside a word, the suggestion has to finish it into a word the spell checker, the vocabulary,
    /// the typed text or the context knows ("zur" + "b" is not one). While the language is unknown, any of the user's
    /// spelling languages will do. Not checked for Swiss German, where dialect words ("Znacht") are not in any
    /// dictionary (nor, with Swiss spelling on, while the language is unknown: it may be dialect).
    private func finishesARealWord(_ suggestion: String, request: CompletionRequest) -> Bool {
        guard !writesSwissGerman(request) else { return true }
        let partial = Self.typedWord(before: request.prefix)
        let ending = String(suggestion.prefix(while: PromptBuilder.isWordCharacter))
        guard partial.contains(where: \.isLetter), !ending.isEmpty else { return true }
        return isKnownWord(partial + ending, request: request, typedPartial: partial)
    }

    private func writesSwissGerman(_ request: CompletionRequest) -> Bool {
        request.swissSpelling && (request.language == .german || request.language == nil)
    }

    /// The letters and digits right before the caret.
    private static func typedWord(before prefix: String) -> String {
        String(prefix.reversed().prefix(while: PromptBuilder.isWordCharacter).reversed())
    }

    /// Known to the spell checker (in the detected language, or any of the user's spelling languages), capitalised or
    /// not ("Kubernetes"), or in the vocabulary, the typed text before `typedPartial`, or the context.
    private func isKnownWord(_ raw: String, request: CompletionRequest, typedPartial: String) -> Bool {
        let word = raw.trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
        guard !word.isEmpty else { return false }
        if BrandWord.isBrandName(word) { return true }
        let spellChecker = typoDetector.spellChecker
        let languages: [String?]
        if let language = request.language {
            languages = [TypoDetector.spellingLanguage(for: language, preferred: spellChecker.preferredLanguages)
                ?? language.spellCheckerLanguage]
        } else {
            languages = spellChecker.preferredLanguages.isEmpty ? [nil] : spellChecker.preferredLanguages
        }
        let capitalised = word.prefix(1).uppercased() + word.dropFirst()
        for language in languages {
            if spellChecker.isKnownWord(word, language: language) { return true }
            if capitalised != word, spellChecker.isKnownWord(capitalised, language: language) { return true }
        }
        let lower = word.lowercased()
        if request.vocabulary.contains(where: { $0.lowercased() == lower }) { return true }
        // The user's own street, city or company ("Bahnhofstr" + "asse").
        if request.ownFacts.contains(where: { SuggestionGuard.words($0).contains(lower) }) { return true }
        let elsewhere = (request.prefix.dropLast(typedPartial.count) + "\n" + (request.context ?? "")).lowercased()
        return elsewhere.split { !PromptBuilder.isWordCharacter($0) }.contains { $0 == lower }
    }

    private enum WordJoin { case keep, join, drop }

    /// A chat model cannot tell a half-typed word from a finished one, so its reply may finish "invo" as " ice.".
    /// With the caret inside a word and a reply that starts a new word: when the typed letters and the reply's first
    /// letters make a known word ("birth" + "day"), they are joined; otherwise, when the typed word is no known word
    /// on its own ("deci" + " sion"), nothing is shown. Short function words ("for" + "getting") are never joined.
    private func chatWordJoin(_ suggestion: String, request: CompletionRequest) -> WordJoin {
        guard suggestion.first?.isWhitespace == true else { return .keep }
        let partial = Self.typedWord(before: request.prefix)
        guard partial.contains(where: \.isLetter) else { return .keep }
        let next = suggestion.drop(while: \.isWhitespace).prefix(while: PromptBuilder.isWordCharacter)
        guard next.contains(where: \.isLetter) else { return .keep }
        let isFunctionWord = SuggestionPolicy.shortFunctionWords.contains(partial.lowercased())
        let partialIsAWord = isKnownWord(partial, request: request, typedPartial: partial)
        // "num" + " Is correct" is no "numIs": a capital starts a new word.
        if !isFunctionWord, next.first?.isLowercase == true,
           isKnownWord(partial + next, request: request, typedPartial: partial) {
            // "may" + " be" could be "maybe" or "may be", "birth" + " day" "birthday" or "birth day": when both halves
            // are words on their own, either reading may be wrong, so nothing is shown rather than a guess.
            if partialIsAWord, isKnownWord(String(next), request: request, typedPartial: partial) { return .drop }
            return .join
        }
        if partialIsAWord { return .keep }
        // Dialect words are in no dictionary, and a capitalised word mid-sentence is most likely a name.
        if writesSwissGerman(request) || Self.isCapitalisedMidSentence(partial, prefix: request.prefix) { return .keep }
        return .drop
    }

    private static func isCapitalisedMidSentence(_ word: String, prefix: String) -> Bool {
        guard word.first?.isUppercase == true else { return false }
        let before = prefix.dropLast(word.count).reversed().drop { CaretPosition.isHorizontalSpace($0) }
        guard let mark = before.first, !mark.isNewline else { return false }
        return !CaretPosition.sentenceEnders.contains(mark)
    }

    private func contextIfEnabled(for field: FieldSnapshot) async -> String? {
        guard let contextCache, preferences.useScreenContext || preferences.useWebPageContext else { return nil }
        return await contextCache.context(for: field)
    }

    /// Shows the first useful text, unless the field changed while the model was thinking.
    /// About me details are shown exactly as stored (never respelled), and a form field's only in that same field.
    private func showCompletion(_ text: String, requestedFor field: FieldSnapshot, phrase: String? = nil,
                                aboutMe: AboutMeOffer? = nil) -> UUID? {
        let text = aboutMe == nil ? spelled(text) : text
        guard let current = focus.snapshot(), current.pid == field.pid, current.caretRect != nil,
              TextRules.sameEnding(current.textBeforeCaret, field.textBeforeCaret),
              aboutMe?.formField == nil || CFEqual(current.element, field.element) else {
            logger.debug("Dropped a suggestion for text that has changed")
            return nil
        }
        useRejections(of: current)
        if rejections.verdict(on: text, after: current.textBeforeCaret) == .turnedDown {
            logger.debug("No suggestion: the user turned it down here")
            return nil
        }
        endSession()
        let suggestion = Suggestion(kind: .completion, text: text)
        active = ActiveSuggestion(
            id: suggestion.id, kind: .completion, progress: SuggestionProgress(text: text), field: current,
            prefixTail: String(current.textBeforeCaret.suffix(TextRules.comparisonLength)),
            prefixIsWholeText: current.textBeforeCaret.count <= TextRules.comparisonLength,
            typoWord: nil, phrase: phrase, isShownRecorded: false, aboutMe: aboutMe
        )
        presenter.show(suggestion, for: current)
        return suggestion.id
    }

    /// True while `text` is only the start of a suggestion the user turned down in `field` at the caret: it waits for
    /// more of the stream before anything shows.
    private func startsATurnedDownOne(_ text: String, in field: FieldSnapshot) -> Bool {
        useRejections(of: field)
        return rejections.verdict(on: spelled(text), after: field.textBeforeCaret) == .startOfOne
    }

    private func extendActiveSuggestion(to text: String) {
        let text = spelled(text)
        guard var current = active else { return }
        let before = current.progress.remaining
        guard current.progress.extend(to: text) else { return }
        active = current
        let remaining = current.progress.remaining
        if remaining != before, !remaining.isEmpty {
            presenter.update(remainingText: String(remaining), for: current.field)
        }
    }

    // MARK: Turned down

    /// Points `rejections` at `field`, forgetting what was turned down in another one.
    private func useRejections(of field: FieldSnapshot) {
        if let known = rejectionsField, known.pid == field.pid, CFEqual(known.element, field.element) { return }
        rejections = SuggestionRejections()
        rejectionsField = (field.pid, field.element, field.appBundleID)
    }

    /// The user left the field (another app, a blocked one) or Tabbit paused or stopped: nothing of what they turned
    /// down is kept.
    private func forgetTurnedDown() {
        rejections = SuggestionRejections()
        rejectionsField = nil
        pendingTypeOver = nil
    }

    private func turnDown(_ text: String, after prefix: String, prefixIsWholeText: Bool, in field: FieldSnapshot) {
        useRejections(of: field)
        rejections.turnDown(text, after: prefix, prefixIsWholeText: prefixIsWholeText)
    }

    /// The key after a type-over decides it: a Delete or a shortcut (⌘Z) takes the typed text back, so it was a slip
    /// and does not count. Anything else keeps it, and it counts towards turning that continuation down.
    private func settleTypeOver(after intent: KeyIntent) {
        guard let typeOver = pendingTypeOver else { return }
        pendingTypeOver = nil
        switch intent {
        case .deleteBackward, .shortcut:
            return
        case .acceptWord, .acceptAll, .acceptSentence, .acceptWordAtLineEnd, .escape, .text, .other:
            useRejections(of: typeOver.field)
            rejections.typedOver(typeOver.text, after: typeOver.prefix, prefixIsWholeText: typeOver.prefixIsWholeText)
        }
    }

    // MARK: About me

    /// What the focused field asks for. `.unknown` while About me is switched off (and then nothing else is read).
    private func aboutMePurpose(of field: FieldSnapshot, facts: AboutMeFacts) -> FieldPurpose {
        aboutMePurpose(of: field.element, hints: field.hints,
                       allowsBareName: FieldKindClassifier.allowsBareName(browserHost: field.browserHost), facts: facts)
    }

    /// The field's visible label is read (once per field, the reader keeps it) whenever there may be something to
    /// offer, and classified together with the other hints: a placeholder may only say "Name" or an id "email" where
    /// the label says "Recipient's name". Not read when the hints already rule the field out or nothing could be shown.
    private func aboutMePurpose(of element: AXUIElement, hints: FieldHints, allowsBareName: Bool,
                                facts: AboutMeFacts) -> FieldPurpose {
        guard preferences.aboutMeEnabled else { return .unknown }
        let purpose = FieldKindClassifier.classify(hints, allowsBareName: allowsBareName)
        switch purpose {
        case .notMine:
            return purpose
        case .asks(let kind) where facts.value(for: kind) == nil:
            // Nothing to offer, and the model stays out of the field either way.
            return purpose
        case .unknown where !facts.hasAny || hints.isTextArea:
            return purpose
        default:
            break
        }
        guard let label = focus.fieldLabel(of: element) else { return purpose }
        var labelled = hints
        labelled.label = label
        return FieldKindClassifier.classify(labelled, allowsBareName: allowsBareName)
    }

    /// The detail a form field asks for: all of it in an empty field, the rest when the field holds its start.
    /// Through the same path as a model's suggestion, so the accept keys, undo and statistics treat it the same.
    private func showAboutMeField(_ kind: FieldKind, facts: AboutMeFacts, in field: FieldSnapshot) {
        // A field whose text the app does not give may well hold some: it is not known to be empty.
        guard field.isTextReadable, !isAboutMeDeclined(kind, in: field), let value = facts.value(for: kind),
              let rest = AboutMeFill.rest(of: value, before: field.textBeforeCaret, after: field.textAfterCaret),
              let cleaned = CompletionCleaner.clean(rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(1, WordChunker.wordCount(rest))) else { return }
        let offer = AboutMeOffer(formField: kind, shownInEmptyFieldAt: field.textBeforeCaret.isEmpty ? Date() : nil)
        guard showCompletion(cleaned.text, requestedFor: field, aboutMe: offer) != nil else { return }
        // Nothing streams after this, so it counts as shown right away.
        recordShownIfNeeded()
    }

    /// In free text: the detail after a cue ("my email is"), or the rest of the email, website or phone number being
    /// typed. False when nothing fits.
    private func showAboutMeText(in field: FieldSnapshot, facts: AboutMeFacts) -> Bool {
        guard facts.hasAny else { return false }
        let spellChecker = typoDetector.spellChecker
        guard let match = AboutMeMatcher.match(prefix: field.textBeforeCaret, facts: facts,
                                               isKnownWord: { spellChecker.isKnownWord($0, language: nil) }),
              let cleaned = CompletionCleaner.clean(match.rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(1, WordChunker.wordCount(match.rest))),
              showCompletion(cleaned.text, requestedFor: field, aboutMe: AboutMeOffer(formField: nil, shownInEmptyFieldAt: nil)) != nil
        else { return false }
        recordShownIfNeeded()
        return true
    }

    /// In mail, on the line after a sign-off ("Best regards,", "Liebe Grüsse"): the writer's name, or the rest of it
    /// once its start is typed. Not again in a field where the user turned it down. False when nothing fits.
    private func showSignOffName(in field: FieldSnapshot, facts: AboutMeFacts) -> Bool {
        guard AppCatalog.isMail(bundleID: field.appBundleID, host: field.browserHost),
              let name = facts.value(for: .fullName), !isAboutMeDeclined(.fullName, in: field),
              let rest = SignOffName.rest(of: name, prefix: field.textBeforeCaret, suffix: field.textAfterCaret),
              let cleaned = CompletionCleaner.clean(rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(1, WordChunker.wordCount(rest))),
              showCompletion(cleaned.text, requestedFor: field,
                             aboutMe: AboutMeOffer(formField: nil, shownInEmptyFieldAt: nil, isSignOff: true)) != nil
        else { return false }
        recordShownIfNeeded()
        return true
    }

    /// A left click may have put the caret in an empty form field: offer its detail without waiting for a key.
    /// Costs nothing (no Accessibility read at all) while About me is off or has nothing to offer, and one batched
    /// read (`FocusReading.glance()`) for a click into text or into a field that asks for nothing.
    private func fieldMayHaveFocused() {
        guard preferences.isActive, AboutMeFacts(preferences: preferences).hasAny else { return }
        cancelPendingWork()
        expectedTail = nil
        expectsLineBreak = false
        let generation = generation
        requestTask = Task { [weak self] in await self?.runFocusRequest(generation: generation) }
    }

    /// The click's request: only an empty form field gets an offer. A click into text is for editing it. No word
    /// counts, no sentences, no model.
    private func runFocusRequest(generation: Int) async {
        guard await pause(timing.focusSettle), isCurrent(generation) else { return }
        if let app = focus.frontmostApp(), app.bundleID == Brand.bundleID || preferences.isBlocked(bundleID: app.bundleID) {
            return
        }
        let facts = AboutMeFacts(preferences: preferences)
        // A quick look first (no text, no caret): most clicks land in text, or in a field that asks for nothing. The
        // page is not known yet, so a lone "Name" passes here and is decided on the full read below.
        guard let glance = focus.glance(), !glance.isSecure, glance.characterCount.map({ $0 == 0 }) ?? true,
              case .asks(let glimpsed) = aboutMePurpose(of: glance.element, hints: glance.hints, allowsBareName: true,
                                                        facts: facts),
              facts.value(for: glimpsed) != nil else { return }
        guard let field = focus.snapshot(), RequestGate.eligibility(of: field, preferences: preferences) == nil,
              RequestGate.caretRejection(for: field) == nil,
              field.textBeforeCaret.isEmpty, field.textAfterCaret.isEmpty,
              case .asks(let kind) = aboutMePurpose(of: field, facts: facts) else { return }
        showAboutMeField(kind, facts: facts, in: field)
    }

    private func declineAboutMe(_ kind: FieldKind, in field: FieldSnapshot) {
        guard !isAboutMeDeclined(kind, in: field) else { return }
        declinedAboutMe.append((field.element, kind))
        if declinedAboutMe.count > Self.maximumDeclinedAboutMe {
            declinedAboutMe.removeFirst(declinedAboutMe.count - Self.maximumDeclinedAboutMe)
        }
    }

    private func isAboutMeDeclined(_ kind: FieldKind, in field: FieldSnapshot) -> Bool {
        declinedAboutMe.contains { $0.kind == kind && CFEqual($0.element, field.element) }
    }

    /// Swiss spelling: no ß in any suggestion (ß is only German, so short German text the detector cannot call yet is covered too).
    private func spelled(_ text: String) -> String { preferences.swissSpelling ? SwissSpelling.applied(to: text) : text }

    // MARK: Session

    /// Hides the suggestion. A typo fix that goes away without being accepted is not offered again this session.
    private func endSession(declined: Bool = true) {
        refreshTask?.cancel()
        refreshTask = nil
        guard active != nil else { return }
        recordShownIfNeeded()
        if declined, let word = active?.typoWord {
            declinedTypos.insert(word.lowercased())
        }
        active = nil
        presenter.hide()
    }

    /// Counts a completion once, with the words it had when streaming finished or when it went away.
    private func recordShownIfNeeded() {
        guard let current = active, !current.isShownRecorded else { return }
        active?.isShownRecorded = true
        stats.recordSuggestionShown(words: WordChunker.wordCount(current.progress.text), app: current.field.appName)
    }

    private func pause(_ duration: Duration) async -> Bool {
        do {
            try await Task.sleep(for: duration)
            return true
        } catch {
            return false
        }
    }

    // MARK: Text shortcuts

    /// Offers the expansion of the shortcut whose trigger the user just typed, through the same path as a typo fix
    /// (the accept keys swap the trigger for the whole text, the undo key brings the trigger back). Runs after the
    /// eligibility checks, so never in secure fields or blocked apps and sites. False when no trigger was typed.
    private func showShortcut(for field: FieldSnapshot) -> Bool {
        let shortcuts = preferences.textShortcuts
        guard !shortcuts.isEmpty,
              let shortcut = TextShortcutMatcher.match(prefix: field.textBeforeCaret, shortcuts: shortcuts) else { return false }
        let expansion = ShortcutExpansion(trigger: String(field.textBeforeCaret.suffix(shortcut.trigger.count)),
                                          text: TextShortcutExpander.expand(shortcut.expansion))
        guard !expansion.text.isEmpty else { return false }
        let suggestion = Suggestion(kind: .shortcut(expansion), text: expansion.text)
        active = ActiveSuggestion(
            id: suggestion.id, kind: suggestion.kind, progress: SuggestionProgress(text: expansion.text), field: field,
            prefixTail: String(field.textBeforeCaret.suffix(TextRules.comparisonLength)),
            typoWord: nil, isShownRecorded: true
        )
        presenter.show(suggestion, for: field)
        stats.recordSuggestionShown(words: WordChunker.wordCount(expansion.text), app: field.appName)
        return true
    }

    /// Deletes the typed trigger and inserts the expansion. Text with line breaks is pasted (see
    /// `InsertionMethodMemory`), so a Return in it never sends a chat message.
    /// The model is not asked right after: an expansion (an address, bank details) is often the end of what the
    /// user writes, so the next suggestion waits for the next key they type.
    private func applyShortcut(_ expansion: ShortcutExpansion, in field: FieldSnapshot) {
        guard inserter.deleteBackward(expansion.trigger.count, in: field),
              inserter.insert(expansion.text, into: field) else {
            logger.error("Could not expand a text shortcut")
            forgetUndo()
            return
        }
        let edit = AcceptedEdit.shortcut(expansion)
        stats.recordAccepted(words: edit.wordCount, keystrokesSaved: edit.keystrokesSaved, app: field.appName)
        expectedTail = nil
    }
}
