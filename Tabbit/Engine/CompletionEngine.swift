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
        /// Early looks at the field while `settle` runs (from its start). The first one that certainly shows the typed
        /// text (`TypedRun`) lets the model start; nothing is shown before the usual read. Measured in five apps: a read
        /// 8 ms after the key had the letter in 124 of 154 tries, after 15 ms in 294 of 294.
        var earlyLooks: [Duration] = [.milliseconds(8), .milliseconds(15)]
        /// No early looks while the app took longer than this for the last read, in milliseconds: every read holds up the
        /// main thread, and the event tap with it. Ordinary apps took 13 at most.
        var earlyLookLimit: Double = 20
        /// An app that takes longer than this for two reads in a row, in milliseconds, answers slowly. A key pressed
        /// during a read has to wait for it, so there the field is only read once the user stops for `slowSettle`, at the
        /// price of suggestions while typing. Measured twice in a slow test app at 157 ms a key: with reads of about
        /// 80 ms, half of the keys waited 18 and 22 ms or longer; with reads of about 45 ms, half of them 0.1 and 4 ms at
        /// most (1 in 20 about 40 ms), so there suggestions while typing are worth more.
        var slowRead: Double = 60
        var slowSettle: Duration = .milliseconds(300)
        /// Wait between re-reads while the field does not show the expected text yet.
        var resync: Duration = .milliseconds(30)
        var resyncAttempts = 3
        /// Wait between looks while an app that was just asked for its text boxes has none yet (`isCaretComing`).
        var caretComing: Duration = .milliseconds(300)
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
        /// The numbered next words show once the user stops typing this long after the suggestion is complete.
        /// Long enough that someone who types on never meets the list with a number they meant as text.
        var choicePause: Duration = .milliseconds(1000)
        /// The same where the model was not sure enough for a suggestion: nothing was on screen, so the list has to
        /// wait until the user really stopped.
        var bareChoicePause: Duration = .milliseconds(1000)
        /// How often the field is looked at while something shows and no key is pressed (`FieldWatch`).
        var fieldCheck: Duration = .milliseconds(500)
        /// A plain number this soon after a list appeared was on its way before the user could see it: it types.
        var choiceNumberGrace: TimeInterval = 0.25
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

    /// One of the numbered next words.
    private struct WordChoice {
        /// What goes into the field, with a leading space when it starts a new word.
        var text: String
        /// The whole word, also when `text` only finishes the typed one.
        var label: String
    }

    /// A model request that started before the field was read the usual way. It only counts when that read asks for
    /// exactly the same.
    private struct HeadStart {
        let request: CompletionRequest
        let backend: CompletionBackend
        let stream: AsyncThrowingStream<String, Error>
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

    private let fieldWatch: FieldWatch
    /// See `FieldWatch.isHeld`.
    var isHeld: () -> Bool {
        get { fieldWatch.isHeld }
        set { fieldWatch.isHeld = newValue }
    }

    private var active: ActiveSuggestion?
    /// The numbered next words on screen. The first one is the suggestion's own next word.
    private var choices: [WordChoice] = []
    private var choicesTask: Task<Void, Never>?
    private var choicesShownAt = Date.distantPast
    /// The key that took a numbered word, until another key press: held down, it neither types nor takes another word.
    private var choiceKeyCode: UInt16?
    /// The last key was a letter held down, so macOS may be showing its accents.
    private var isLetterHeld = false
    /// Set while `choices` are on screen without a suggestion.
    private var bareChoicesField: FieldSnapshot?
    /// Esc on such a list: no more of them in this field.
    private var declinesBareChoices = false
    /// What the model was asked for the suggestion on screen, so the choices reuse its cached prompt. Gone with the suggestion.
    private var choiceRequest: CompletionRequest?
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
    /// What was typed in one go up to now, to tell early whether the field shows it.
    private var typedRun = TypedRun()
    private var headStart: HeadStart?
    private var headStartTask: Task<Void, Never>?
    /// False once the engine asked for a model and got none that is ready, or not the built-in one: early looks are then
    /// for nothing. Remembered, because asking has a price (`readyBackend`).
    private var modelCanStartEarly = true
    /// How long the last read of the field took, in milliseconds, and how many in a row were slow (`Timing.slowRead`).
    private var lastReadTime = 0.0
    private var slowReads = 0
    /// Text the last keystroke or insertion puts before the caret; a request waits until the field shows it.
    private var expectedTail: String?
    /// The last key was Return or Enter passing through: a request may wait for its line break (`isBehind`).
    private var expectsLineBreak = false
    /// Lower-cased words whose typo fix the user does not want this session: Esc, or passed over `typoPassesToDecline` times.
    private var declinedTypos: Set<String> = []
    private var typoPasses: [String: Int] = [:]
    private static let typoPassesToDecline = 2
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
    /// How the last request in each app ended, by bundle ID. Only in memory.
    private var lastTries: [String: SuggestionTry] = [:]
    /// Times the request that is running; every new one starts its own. A request checks `isCurrent` after every wait,
    /// so one that was overtaken never writes into the next one's.
    private var stopwatch: RequestStopwatch?
    /// How long the last requests in each app took, by bundle ID. Only in memory.
    private var timings: [String: RequestTimings] = [:]
    /// Test-only: receives every request's times. Nil in the app.
    var timingSink: ((RequestTiming) -> Void)?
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
        fieldWatch = FieldWatch(pause: timing.fieldCheck)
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

    /// How the last request for a suggestion in this app ended, for the "Not working here?" report.
    func lastTry(in bundleID: String) -> SuggestionTry? { lastTries[bundleID] }

    /// How long the last requests in this app took, for the same report. nil when there were none, or the app is blocked.
    func timings(in bundleID: String) -> RequestTimings? {
        preferences.isBlocked(bundleID: bundleID) ? nil : timings[bundleID]
    }

    /// Files the times of the request that just ended, or that the next key overtook.
    private func keepTiming() {
        guard let done = stopwatch else { return }
        stopwatch = nil
        guard let bundleID = done.bundleID else { return }
        timings[bundleID, default: RequestTimings()].add(done.timing)
        timingSink?(done.timing)
    }

    /// Kept for the app in front, which is the one a report is about; its field can belong to another process (Teams).
    /// Nothing is kept of a blocked site.
    private func note(_ outcome: SuggestionTry.Outcome) {
        stopwatch?.noteOutcome(outcome)
        guard let app = focus.frontmostApp() else { return }
        lastTries[app.bundleID] = outcome == .rejected(.siteBlocked) ? nil : SuggestionTry(outcome: outcome, at: Date())
    }

    // MARK: Keys (inside the event tap)

    private func handle(_ key: KeyStroke) -> KeyDecision {
        // Any key is typing, also one that brings no request (typing through a suggestion): context waits for a pause.
        contextCache?.noteTyping()
        if key.isRepeat, key.keyCode == choiceKeyCode { return .swallow }
        choiceKeyCode = nil
        // Holding a letter opens the accents of macOS, which are picked with a number.
        let mayPickAccent = isLetterHeld
        isLetterHeld = key.isRepeat && key.characters?.allSatisfy(\.isLetter) == true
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
        let numbersType = mayPickAccent || Date().timeIntervalSince(choicesShownAt) < timing.choiceNumberGrace
        let plainChoice = numbersType ? nil : KeyClassifier.plainChoiceIndex(of: key)
        var plan = KeyPolicy.plan(for: intent, showing: showing, undoRequested: undoRequested, plainChoice: plainChoice)
        if bareChoicesField != nil {
            let index: Int? = switch intent {
            case .choice(let index): index
            case .text: plainChoice
            default: nil
            }
            if let index, choices.indices.contains(index), presenter.areChoicesVisible { plan = .acceptChoice(index) }
            if intent == .escape { declinesBareChoices = true }
        }
        expectsLineBreak = plan == .restart && intent == .other && KeyClassifier.endsLine(key)
        followRun(key, intent: intent, plan: plan)
        trackTyping(key, intent: intent, plan: plan)
        trackSentences(key, intent: intent, plan: plan)
        settleTypeOver(after: intent)

        switch plan {
        case .acceptNextWord, .acceptSentence, .acceptAll, .acceptChoice, .undo:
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
        case .acceptChoice(let index):
            choiceKeyCode = key.keyCode
            acceptChoice(index)
        case .advance(let typed):
            advance(by: typed)
        case .dismiss:
            if intent == .escape, showing != nil, let active {
                // Esc on a form field's About me offer or on the sign-off name: that field is left alone for the rest
                // of the session.
                if let kind = active.aboutMe?.declinedKind { declineAboutMe(kind, in: active.field) }
                if let word = active.typoWord {
                    declinedTypos.insert(word.lowercased())
                    vocabulary.unsuppress(word)
                }
                // Esc on a completion: it does not come back here.
                if !active.replacesTypedText {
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
                               isAtLineEnd: !active.isFieldStale && active.field.isKnownToBeAtLineEnd,
                               choiceCount: presenter.areChoicesVisible ? choices.count : 0)
    }

    /// What an accept puts in joins the run where it is inserted.
    private func followRun(_ key: KeyStroke, intent: KeyIntent, plan: KeyPlan) {
        switch (intent, plan) {
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .acceptChoice), (.escape, .dismiss):
            break
        case (.text(let typed), .advance), (.text(let typed), .restart):
            typedRun.type(typed)
        case (.deleteBackward, .restart) where !KeyClassifier.deletesMoreThanOneCharacter(key):
            typedRun.deleteBackward()
        default:
            typedRun.reset()
        }
    }

    private func trackTyping(_ key: KeyStroke, intent: KeyIntent, plan: KeyPlan) {
        switch (intent, plan) {
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .acceptChoice), (_, .undo):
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
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .acceptChoice), (_, .undo):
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
        dropChoices()
        guard active?.progress.consumeTyped(typed) == true, let active else { return }
        if active.progress.remaining.isEmpty {
            endSession()
            expectedTail = typed
            scheduleChainedRequest(after: active)
        } else if answersSlowly {
            // The text cannot follow the caret without a read for every key. It goes, rather than stay at the old place,
            // and a new request brings one back once the user stops.
            endSession()
            expectedTail = typed
            scheduleRequest()
        } else {
            self.active?.isFieldStale = true
            scheduleRefresh(checksTypos: true)
        }
    }

    /// How much of a completion one accept takes: a word (Tab, ⌥→), up to the sentence end (→) or all of it (`).
    private enum AcceptAmount { case word, sentence, all }

    private func accept(_ amount: AcceptAmount) {
        guard let current = active else { return }
        dropChoices()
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
            var chunk: String
            switch amount {
            case .word: chunk = progress.takeNextChunk()
            case .all: chunk = progress.takeRest()
            // An About me detail is one fact: → never cuts it at an abbreviation's full stop ("Bahnhofstr. 12").
            case .sentence: chunk = current.aboutMe != nil ? progress.takeRest() : progress.takeThroughSentenceEnd()
            }
            guard !chunk.isEmpty else { return }
            if progress.remaining.isEmpty, TextRules.needsSpace(between: chunk, and: field.textAfterCaret) {
                progress.appendTakenSpace()
                chunk += " "
            }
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
        typedRun.reset()
        lastReadTime = 0
        slowReads = 0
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
            typedRun.reset()
            sentenceTracker.abandon()
            forgetUndo()
            if active?.id == suggestionID { endSession() }
            return
        }
        stats.recordAccepted(words: WordChunker.wordCount(chunk), keystrokesSaved: max(0, chunk.count - 1), app: field.appName)

        typedRun.type(chunk)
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
        typedRun.reset()
        typedRun.type(fix.corrected)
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
        watchField(updated)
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
    /// - Parameter checksTypos: The user is typing along with the suggestion, and a word they finish that way may still be
    ///   misspelled: the suggestion continued what was there. Not after an accept, where the next Tab would take the fix.
    private func scheduleRefresh(checksTypos: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in await self?.refreshActiveSuggestion(checksTypos: checksTypos) }
    }

    private func refreshActiveSuggestion(checksTypos: Bool) async {
        guard await pause(timing.settle) else { return }
        for attempt in 0...timing.resyncAttempts {
            guard let current = active else { return }
            if let field = timed(focus.snapshot), field.pid == current.field.pid,
               TextRules.text(field.textBeforeCaret, endsWith: current.expectedPrefixTail) {
                if checksTypos, current.kind == .completion, current.aboutMe == nil, let match = typo(in: field) {
                    endSession()
                    return showTypo(match, in: field)
                }
                active?.field = field
                active?.isFieldStale = false
                presenter.update(remainingText: String(current.progress.remaining), for: field)
                watchField(field)
                scheduleChoices()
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
        stopwatch = RequestStopwatch()
        requestTask = Task { [weak self] in
            await self?.runRequest(generation: generation, extraDelay: extraDelay)
            if self?.isCurrent(generation) == true {
                self?.dropHeadStart()
                self?.keepTiming()
            }
        }
    }

    private func cancelPendingWork() {
        keepTiming()
        generation &+= 1
        requestTask?.cancel()
        requestTask = nil
        dropHeadStart()
    }

    private func isCurrent(_ generation: Int) -> Bool {
        generation == self.generation && !Task.isCancelled
    }

    private func runRequest(generation: Int, extraDelay: Duration = .zero) async {
        let settle = answersSlowly ? max(timing.settle, timing.slowSettle) : timing.settle
        let settleStart = ContinuousClock.now + .milliseconds(preferences.effectiveTriggerDelayMs) + extraDelay
        for early in timing.earlyLooks where early < settle && mayLookEarly {
            guard await pause(until: settleStart + early), isCurrent(generation) else { return }
            if lookEarly(generation: generation) { break }
        }
        guard await pause(until: settleStart + settle), isCurrent(generation) else { return }

        // Cheap check first, so blocked apps (terminals) are never even read.
        if let app = focus.frontmostApp(), app.bundleID == Brand.bundleID || preferences.isBlocked(bundleID: app.bundleID) {
            pendingTypedWords.removeAll()
            pendingSentences.removeAll()
            forgetTurnedDown()
            timings[app.bundleID] = nil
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
            note(.rejected(rejection))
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

        // Before the link rule: "1.5/3=" looks like one.
        if showQuickMath(for: field) { flushSentences(); return }

        if let rejection = RequestGate.suggestionRejection(for: field) {
            // A half-typed email ("alex.muster@ex") is exactly what the link rule turns down.
            if rejection == .linkOrAddress, purpose == .unknown, showAboutMeText(in: field, facts: facts) {
                flushSentences()
                return
            }
            flushSentences()
            logger.debug("No suggestion: \(rejection.rawValue, privacy: .public)")
            note(.rejected(rejection))
            // The first sentence after an app started: the user may pause before its text boxes are there.
            if rejection == .noCaret, focus.isCaretComing {
                // The wait for them says nothing about how fast suggestions are.
                keepTiming()
                if await pause(timing.caretComing), isCurrent(generation) { await runRequest(generation: generation) }
            }
            return
        }

        // A text shortcut is known for sure: offer it first, even with no model loaded.
        if showShortcut(for: field) { flushSentences(); return }
        // So is the user's own detail after "my email is", or the rest of their email: no model either.
        if purpose == .unknown, showAboutMeText(in: field, facts: facts) { flushSentences(); return }
        // And their name on the line after "Best regards," in mail, a line start the model is never asked at.
        if purpose == .unknown, showSignOffName(in: field, facts: facts) { flushSentences(); return }
        if let match = typo(in: field) {
            // The sentences wait: accepting the fix changes the one just finished ("… tomorow. " → "… tomorrow. "),
            // and the misspelled version must not count towards learning it.
            showTypo(match, in: field)
            return
        }
        flushSentences()
        // A learned phrase is known for sure: offer it at once, even with no model loaded.
        if showPhrase(for: field) { return }
        if showEmoji(for: field) { return }
        // Where the model mostly guesses (a line start, finished text, a single word), it is not asked.
        if let rejection = RequestGate.modelRejection(for: field) {
            logger.debug("No model suggestion: \(rejection.rawValue, privacy: .public)")
            note(.rejected(rejection))
            return
        }
        await streamCompletion(for: field, generation: generation)
    }

    // MARK: Head start

    /// Only for the built-in model: a request too many costs a local server or Apple Intelligence more.
    private var mayLookEarly: Bool {
        guard typedRun.canProveArrival, lastReadTime <= timing.earlyLookLimit, modelCanStartEarly,
              let app = focus.frontmostApp() else { return false }
        return app.bundleID != Brand.bundleID && !preferences.isBlocked(bundleID: app.bundleID)
    }

    /// Reads the field before the usual wait is over and, when it certainly shows the typed text and the model would be
    /// asked there, asks it already. True when there is no point in another early look. Everything else (word counts,
    /// typo fixes, what shows and where) is left to the usual read, so an app that changes the text a moment later
    /// (autocorrect, a completion in an address bar) is treated as ever.
    private func lookEarly(generation: Int) -> Bool {
        guard let field = readField(early: true), !field.isSecure else { return true }
        guard typedRun.hasArrived(in: field.textBeforeCaret), field.caretRect != nil else { return false }
        guard RequestGate.eligibility(of: field, preferences: preferences) == nil,
              RequestGate.suggestionRejection(for: field) == nil, RequestGate.modelRejection(for: field) == nil else { return true }
        if case .asks = aboutMePurpose(of: field, facts: AboutMeFacts(preferences: preferences)) { return true }
        guard let backend = readyBackend(), backend.kind == .llama else { return true }
        // On its own: the first context in a field can take a while, and the usual read does not wait for this one.
        headStartTask = Task { [weak self] in
            guard let self else { return }
            let context = await self.contextIfEnabled(for: field)
            // Asked again, as in `streamCompletion`: a Shortcuts rewrite may have taken the model, and this would stop it.
            guard self.isCurrent(generation), self.readyBackend() === backend else { return }
            let request = self.completionRequest(for: field, context: context, backend: backend)
            self.headStart = HeadStart(request: request, backend: backend, stream: backend.complete(request))
        }
        return true
    }

    /// The model to ask, when one is ready. Only for a field that may get a suggestion: asking keeps the model in memory,
    /// and loads it again after it was unloaded for being idle (`InferenceService.backend`). Typing in a terminal or a
    /// password field must do neither.
    private func readyBackend() -> CompletionBackend? {
        let ready = backend().flatMap { $0.isReady ? $0 : nil }
        modelCanStartEarly = ready?.kind == .llama
        return ready
    }

    /// The early answer when it was asked for with exactly this request; any other one is stopped.
    private func takeHeadStart(for request: CompletionRequest, from backend: CompletionBackend) -> AsyncThrowingStream<String, Error>? {
        defer { dropHeadStart() }
        guard let headStart, headStart.backend === backend, headStart.request == request else { return nil }
        return headStart.stream
    }

    /// Letting go of a stream nobody reads stops its request.
    private func dropHeadStart() {
        headStartTask?.cancel()
        headStartTask = nil
        headStart = nil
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

    /// An emoji after a finished sentence, through the same path as a model's suggestion. False when none fits.
    private func showEmoji(for field: FieldSnapshot) -> Bool {
        guard preferences.suggestEmoji,
              let emoji = EmojiSuggester.suggestion(
                  prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                  style: preferences.writingStyle(forBundleID: field.appBundleID, host: field.browserHost)),
              showCompletion(emoji, requestedFor: field) != nil else { return false }
        recordShownIfNeeded()
        return true
    }

    /// The answer to a calculation that ends in "=", through the same path as a model's suggestion. False when there is none.
    private func showQuickMath(for field: FieldSnapshot) -> Bool {
        guard preferences.quickMath, RequestGate.caretRejection(for: field) == nil,
              let answer = QuickMath.suggestion(prefix: field.textBeforeCaret, suffix: field.textAfterCaret) else { return false }
        // Turned down right after the "=": a space does not bring it back.
        useRejections(of: field)
        guard field.textBeforeCaret.last != " "
                || rejections.verdict(on: answer, after: String(field.textBeforeCaret.dropLast())) != .turnedDown,
              showCompletion(answer, requestedFor: field) != nil else { return false }
        recordShownIfNeeded()
        return true
    }

    private var maxSuggestionWords: Int { preferences.effectiveSuggestionLength }
    /// A learned phrase is the writer's own text, not a guess: it may run longer than a model suggestion.
    static let minimumPhraseWords = 6

    /// A snapshot that already contains the last keystroke, or nil if the field never caught up.
    private func settledSnapshot(generation: Int) async -> FieldSnapshot? {
        for attempt in 0...timing.resyncAttempts {
            guard isCurrent(generation) else { return nil }
            guard let field = readField() else {
                logger.debug("No suggestion: no text box could be read")
                note(.unreadable)
                return nil
            }
            // Secure fields and blocked sites are never read, so the typed text never shows up in them. Hand the snapshot
            // over at once so the eligibility check turns it down and drops what was typed there.
            guard RequestGate.eligibility(of: field, preferences: preferences) == nil else {
                stopwatch = nil
                return field
            }
            stopwatch?.bundleID = focus.frontmostApp()?.bundleID
            guard isBehind(field) else {
                stopwatch?.noteSettled()
                // The app changed what was typed (autocorrect, a dead key): nothing to compare the next keys with.
                if !TextRules.text(field.textBeforeCaret, endsWith: typedRun.text) { typedRun.reset() }
                return field
            }
            if attempt < timing.resyncAttempts {
                guard await pause(timing.resync), isCurrent(generation) else { return nil }
                stopwatch?.noteReread()
            }
        }
        logger.debug("No suggestion: the field did not show the typed text in time")
        note(.typedTextMissing)
        return nil
    }

    /// Reads the field for the running request, and times it.
    private func readField(early: Bool = false) -> FieldSnapshot? {
        let start = RequestStopwatch.now()
        defer { stopwatch?.noteRead(since: start) }
        return timed(early ? focus.earlySnapshot : focus.snapshot)
    }

    private func timed(_ read: () -> FieldSnapshot?) -> FieldSnapshot? {
        let start = RequestStopwatch.now()
        defer {
            lastReadTime = RequestStopwatch.now() - start
            slowReads = lastReadTime > timing.slowRead ? slowReads + 1 : 0
        }
        return read()
    }

    /// Reads are so slow in this app that they hold up the next keys: none while the user types on (`Timing.slowRead`).
    private var answersSlowly: Bool { slowReads >= 2 }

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

    private func typo(in field: FieldSnapshot) -> TypoMatch? {
        guard preferences.fixTypos else { return nil }
        let language = languageDetector.language(for: field)
        return typoDetector.fix(prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                vocabulary: vocabulary.words + phrases.terms, declined: declinedTypos,
                                language: language, isLanguageSure: languageDetector.isSure,
                                swissSpelling: preferences.swissSpelling,
                                britishSpelling: preferences.britishSpelling && !BritishSpelling.isCodeEditor(bundleID: field.appBundleID)
                                    && BritishSpelling.mayBeEnglish(language, prefix: field.textBeforeCaret))
    }

    private func showTypo(_ match: TypoMatch, in field: FieldSnapshot) {
        let suggestion = Suggestion(kind: .typo(match.fix), text: match.fix.corrected)
        active = ActiveSuggestion(
            id: suggestion.id, kind: suggestion.kind, progress: SuggestionProgress(text: match.fix.corrected), field: field,
            prefixTail: String(field.textBeforeCaret.suffix(TextRules.comparisonLength)),
            typoWord: match.word, isShownRecorded: true
        )
        presenter.show(suggestion, for: field)
        watchField(field)
        stopwatch?.noteShown()
        note(.shown)
        stats.recordTypoOffered(app: field.appName)
        vocabulary.noteLikelyTypo(match.word)
    }

    private func streamCompletion(for field: FieldSnapshot, generation: Int) async {
        guard readyBackend() != nil else { return noteNoModel() }
        let contextStart = RequestStopwatch.now()
        let context = await contextIfEnabled(for: field)
        guard isCurrent(generation) else { return }
        // Asked again: a Shortcuts rewrite may have taken the model while the context came in.
        guard let backend = readyBackend() else { return noteNoModel() }
        stopwatch?.noteContext(since: contextStart)
        note(.waitingForModel)

        let request = completionRequest(for: field, context: context, backend: backend)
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
        let asked = RequestStopwatch.now()
        do {
            for try await piece in takeHeadStart(for: request, from: backend) ?? backend.complete(request) {
                guard isCurrent(generation) else { return }
                stopwatch?.notePiece(since: asked)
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
                        note(.nothingToShow)
                        return
                    }
                }
                if joinsTypedWord { text = String(text.drop(while: \.isWhitespace)) }
                if !checkedFirstWord {
                    guard finishesARealWord(text, request: request) else {
                        logger.debug("No suggestion: it would not finish the typed word into a known one")
                        note(.nothingToShow)
                        return
                    }
                    checkedFirstWord = true
                }
                text = british(text, request: request, bundleID: field.appBundleID)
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
            if suggestionID == nil, isCurrent(generation) {
                note(.failed)
                if held == nil { return }
            }
        }
        guard isCurrent(generation) else { return }
        if suggestionID == nil, held == nil {
            note(.nothingToShow)
            if !isBelowFloor { scheduleBareChoices(for: field, request: request) }
        }
        if suggestionID == nil, held == nil, isBelowFloor {
            logger.debug("No suggestion: it only finishes the typed word, by too little")
        }
        // The stream ended on only the start of what was turned down ("the" of "the cat"): that is another suggestion.
        if suggestionID == nil, let held { suggestionID = showCompletion(held, requestedFor: field) }
        guard let suggestionID, active?.id == suggestionID else { return }
        recordShownIfNeeded()
        choiceRequest = request
        scheduleChoices()
    }

    private func noteNoModel() {
        logger.debug("No suggestion: no model is ready")
        note(.modelNotReady)
    }

    private func completionRequest(for field: FieldSnapshot, context: String?, backend: CompletionBackend) -> CompletionRequest {
        var request = CompletionRequest(
            prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
            context: backend.readsTextBelowCaret ? ContextAssembler.adding(textBelowCaret: field.textAfterCaret, to: context) : context,
            vocabulary: vocabulary.words, phrases: phrases.phrases, maxWords: maxSuggestionWords, appName: field.appName,
            writerName: preferences.userName, writingStyle: preferences.writingStyle(forBundleID: field.appBundleID, host: field.browserHost)
        )
        request.language = languageDetector.language(for: field)
        request.swissSpelling = preferences.swissSpelling
        request.instructions = preferences.writingInstructions(forBundleID: field.appBundleID)
        // Only for the content rules: the details never go into a prompt.
        request.ownFacts = AboutMeFacts(preferences: preferences).guardExemptions
        return request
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
        var context: String?
        if preferences.readsScreen || preferences.useWebPageContext {
            context = await contextCache?.context(for: field)
        }
        // Keep copied text out of the field cache so changing the clipboard or switching it off takes effect immediately.
        guard !Task.isCancelled, let clipboard = preferences.clipboardContext,
              RequestGate.eligibility(of: field, preferences: preferences) == nil,
              let excerpt = await clipboard.excerpt(), preferences.clipboardContext === clipboard
        else { return context }
        return [excerpt, context].compactMap { $0 }.joined(separator: "\n")
    }

    /// Shows the first useful text, unless the field changed while the model was thinking.
    /// About me details are shown exactly as stored (never respelled), and a form field's only in that same field.
    private func showCompletion(_ text: String, requestedFor field: FieldSnapshot, phrase: String? = nil,
                                aboutMe: AboutMeOffer? = nil) -> UUID? {
        let text = aboutMe == nil ? spelled(text) : text
        guard let current = readField(), current.pid == field.pid, current.caretRect != nil,
              TextRules.sameEnding(current.textBeforeCaret, field.textBeforeCaret),
              aboutMe?.formField == nil || CFEqual(current.element, field.element) else {
            logger.debug("Dropped a suggestion for text that has changed")
            note(.fieldChanged)
            return nil
        }
        useRejections(of: current)
        if rejections.verdict(on: text, after: current.textBeforeCaret) == .turnedDown {
            logger.debug("No suggestion: the user turned it down here")
            note(.turnedDown)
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
        watchField(current)
        stopwatch?.noteShown()
        note(.shown)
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

    // MARK: Word choices

    /// Lists other next words once the user pauses at a suggestion from the model.
    private func scheduleChoices() {
        choicesTask?.cancel()
        guard preferences.showWordChoices, choiceRequest != nil else { return }
        choicesTask = Task { [weak self] in await self?.runChoices() }
    }

    private func runChoices() async {
        guard await pause(timing.choicePause), let current = active, !current.isFieldStale, var request = choiceRequest,
              let backend = backend(), backend.isReady else { return }
        request.prefix = current.field.textBeforeCaret
        request.suffix = current.field.textAfterCaret
        var words: [String] = []
        do {
            for try await word in backend.wordChoices(request, minChance: 0) { words.append(word) }
        } catch {
            if !(error is CancellationError) { logger.error("Word choices failed: \(error.localizedDescription)") }
            return
        }
        guard !Task.isCancelled, active?.id == current.id else { return }
        let list = wordChoices(from: words, startingWith: String(WordChunker.nextChunk(of: current.progress.remaining)), request: request,
                               bundleID: current.field.appBundleID)
        guard list.count > 1, presenter.showChoices(list.map(\.label)) else { return }
        choices = list
        choicesShownAt = Date()
    }

    /// The chance that one of the listed words is right, for a list without a suggestion. With the plain Gemma 4 E2B the
    /// typed word was on 62 % of the lists at 0.5, and a list came up in 60 % of the places without a suggestion
    /// (0.4: 60 % and 81 %).
    private static let bareChoicesChance: Float = 0.5

    /// The model was not sure enough of one word to suggest it. When a few words cover most of what may come ("Wir treffen
    /// uns am"), a pause lists them. Not at a sentence start or mid-line, where they are guesses.
    private func scheduleBareChoices(for field: FieldSnapshot, request: CompletionRequest) {
        useRejections(of: field)
        let position = CaretPosition.classify(prefix: request.prefix, suffix: request.suffix)
        guard preferences.showWordChoices, !declinesBareChoices, !position.midLine, position.kind != .sentenceStart else { return }
        choicesTask?.cancel()
        choicesTask = Task { [weak self] in await self?.runBareChoices(for: field, request: request) }
    }

    private func runBareChoices(for field: FieldSnapshot, request: CompletionRequest) async {
        guard await pause(timing.bareChoicePause), active == nil, let backend = backend(), backend.isReady else { return }
        var words: [String] = []
        do {
            for try await word in backend.wordChoices(request, minChance: Self.bareChoicesChance) { words.append(word) }
        } catch {
            if !(error is CancellationError) { logger.error("Word choices failed: \(error.localizedDescription)") }
            return
        }
        let list = wordChoices(from: words, startingWith: nil, request: request, bundleID: field.appBundleID)
        guard list.count > 1, !Task.isCancelled, active == nil, let current = readField(), current.pid == field.pid,
              CFEqual(current.element, field.element), TextRules.sameEnding(current.textBeforeCaret, field.textBeforeCaret),
              presenter.showChoices(list.map(\.label), for: current) else { return }
        choices = list
        choicesShownAt = Date()
        bareChoicesField = current
        watchField(current)
    }

    /// The suggestion's own next word if there is one, then the model's other words, without ones the user turned down here.
    private func wordChoices(from words: [String], startingWith first: String?, request: CompletionRequest,
                             bundleID: String) -> [WordChoice] {
        func choice(_ text: String) -> WordChoice {
            let start = text.first?.isWhitespace == true ? "" : Self.typedWord(before: request.prefix)
            return WordChoice(text: text, label: (start + text).trimmingCharacters(in: .whitespaces))
        }
        // A number that is suggested or half typed ("at 1", "10:") is likely typed: its digit must not take a row.
        if first?.first(where: { !$0.isWhitespace })?.isNumber == true
            || request.prefix.reversed().prefix(while: { !$0.isWhitespace }).contains(where: \.isNumber) { return [] }
        // "e-mail" and "email" are one word.
        func key(_ choice: WordChoice) -> String { SuggestionGuard.normalized(choice.label).filter(\.isLetter) }
        var list = first.map { [choice($0)] } ?? []
        for word in words where list.count < WordChoiceSearch.maxWords {
            guard let text = CompletionCleaner.clean(spelled(word), prefix: request.prefix, suffix: request.suffix)?.text,
                  finishesARealWord(text, request: request),
                  rejections.verdict(on: text, after: request.prefix) != .turnedDown else { continue }
            let next = choice(british(text, request: request, bundleID: bundleID))
            if !list.contains(where: { key($0) == key(next) }) {
                list.append(next)
            }
        }
        return list
    }

    /// Every key that changes what shows comes through here, so the field is never looked at while the user types.
    private func dropChoices() {
        fieldWatch.stop()
        choicesTask?.cancel()
        choicesTask = nil
        guard !choices.isEmpty else { return }
        choices = []
        bareChoicesField = nil
        presenter.showChoices([])
    }

    /// The first choice is the suggestion's next word, so the rest of it stays. Another word takes the suggestion's
    /// place and is accepted whole, through the same path (undo, statistics, learning, the next request).
    private func acceptChoice(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        if let field = bareChoicesField {
            active = ActiveSuggestion(
                id: UUID(), kind: .completion, progress: SuggestionProgress(text: choices[index].text), field: field,
                prefixTail: String(field.textBeforeCaret.suffix(TextRules.comparisonLength)),
                prefixIsWholeText: field.textBeforeCaret.count <= TextRules.comparisonLength, typoWord: nil, isShownRecorded: false
            )
            return accept(.word)
        }
        guard let current = active else { return }
        if index > 0 {
            let consumed = String(current.progress.consumed)
            var progress = SuggestionProgress(text: consumed + choices[index].text)
            _ = progress.consumeTyped(consumed)
            active = ActiveSuggestion(
                id: UUID(), kind: .completion, progress: progress, field: current.field, prefixTail: current.prefixTail,
                prefixIsWholeText: current.prefixIsWholeText, typoWord: nil, isShownRecorded: true
            )
        }
        accept(.word)
    }

    // MARK: Turned down

    /// Points `rejections` at `field`, forgetting what was turned down in another one.
    private func useRejections(of field: FieldSnapshot) {
        if let known = rejectionsField, known.pid == field.pid, CFEqual(known.element, field.element) { return }
        rejections = SuggestionRejections()
        declinesBareChoices = false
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
        case .deleteBackward, .shortcut, .choice:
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

    /// British spelling, only for what the model writes in English: a learned phrase is the user's own spelling.
    private func british(_ text: String, request: CompletionRequest, bundleID: String) -> String {
        guard preferences.britishSpelling, !BritishSpelling.isCodeEditor(bundleID: bundleID),
              BritishSpelling.mayBeEnglish(request.language, prefix: request.prefix) else { return text }
        return BritishSpelling.applied(to: text, after: request.prefix, keeping: request.vocabulary)
    }

    // MARK: Session

    /// Takes what shows for `field` away once its window is gone. Only a quick look (no text, no caret), and any text field
    /// of the same app counts: some apps swap a field's element while it is in use, and another window tells by itself.
    private func watchField(_ field: FieldSnapshot) {
        let pid = AXElement(raw: field.element).pid
        fieldWatch.start(isThere: { [weak self] in
            guard let glance = self?.focus.glance() else { return false }
            return AXElement(raw: glance.element).pid == pid
        }, onGone: { [weak self] in self?.caretMayHaveMoved() })
    }

    /// Hides the suggestion. A typo fix that went away twice without being accepted is not offered again this session: a
    /// fast typist is past the first one before seeing it.
    private func endSession(declined: Bool = true) {
        refreshTask?.cancel()
        refreshTask = nil
        dropChoices()
        choiceRequest = nil
        guard active != nil else { return }
        recordShownIfNeeded()
        if declined, let word = active?.typoWord?.lowercased() {
            typoPasses[word, default: 0] += 1
            if typoPasses[word, default: 0] >= Self.typoPassesToDecline { declinedTypos.insert(word) }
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

    private func pause(_ duration: Duration) async -> Bool { await pause(until: .now + duration) }

    private func pause(until deadline: ContinuousClock.Instant) async -> Bool {
        do {
            try await Task.sleep(until: deadline, clock: .continuous)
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
        watchField(field)
        stopwatch?.noteShown()
        note(.shown)
        stats.recordSuggestionShown(words: WordChunker.wordCount(expansion.text), app: field.appName)
        return true
    }

    /// Deletes the typed trigger and inserts the expansion. Text with line breaks is pasted (see
    /// `InsertionMethodMemory`), so a Return in it never sends a chat message.
    /// The model is not asked right after: an expansion (an address, bank details) is often the end of what the
    /// user writes, so the next suggestion waits for the next key they type.
    private func applyShortcut(_ expansion: ShortcutExpansion, in field: FieldSnapshot) {
        guard inserter.deleteBackward(expansion.trigger.count, in: field) else {
            logger.error("Could not expand a text shortcut")
            forgetUndo()
            return
        }
        guard inserter.insert(expansion.text, into: field) else {
            logger.error("Could not expand a text shortcut; putting the trigger back")
            inserter.insert(expansion.trigger, into: field)
            forgetUndo()
            return
        }
        let edit = AcceptedEdit.shortcut(expansion)
        stats.recordAccepted(words: edit.wordCount, keystrokesSaved: edit.keystrokesSaved, app: field.appName)
        expectedTail = nil
    }
}
