import AppKit
import os

/// The suggestion loop: watches keys, asks the model after a pause, shows the result at the caret,
/// and inserts it word by word when the user accepts.
///
/// Keys are decided synchronously inside the event tap (`KeyPolicy`); everything slow — reading the field,
/// inserting text, talking to the model — happens afterwards on the main actor.
///
/// Split over the `CompletionEngine+….swift` files. What they share can't be `private`, but only they may use it.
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
    struct AboutMeOffer {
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

    struct ActiveSuggestion {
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
    struct TypeOver {
        let field: FieldSnapshot
        let text: String
        let prefix: String
        let prefixIsWholeText: Bool
    }

    /// One of the numbered next words.
    struct WordChoice {
        /// What goes into the field, with a leading space when it starts a new word.
        var text: String
        /// The whole word, also when `text` only finishes the typed one.
        var label: String
    }

    /// A model request that started before the field was read the usual way. It only counts when that read asks for
    /// exactly the same.
    struct HeadStart {
        let request: CompletionRequest
        let backend: CompletionBackend
        let stream: AsyncThrowingStream<String, Error>
    }

    static let maximumPendingWords = 64
    static let maximumPendingSentences = 8

    let preferences: Preferences
    private let keyMonitor: KeyMonitoring
    let focus: FocusReading
    let inserter: TextInserting
    let presenter: SuggestionPresenting
    let backend: () -> CompletionBackend?
    let contextCache: ContextCache?
    let stats: StatsRecording
    let vocabulary: VocabularyStore
    let phrases: PhraseStore
    let typoDetector: TypoDetector
    let languageDetector: LanguageDetector
    let timing: Timing
    let logger = Logger(subsystem: Brand.bundleID, category: "Engine")

    let fieldWatch: FieldWatch
    /// See `FieldWatch.isHeld`.
    var isHeld: () -> Bool {
        get { fieldWatch.isHeld }
        set { fieldWatch.isHeld = newValue }
    }

    var active: ActiveSuggestion?
    /// The numbered next words on screen. The first one is the suggestion's own next word.
    var choices: [WordChoice] = []
    var choicesTask: Task<Void, Never>?
    var choicesShownAt = Date.distantPast
    /// The key that took a numbered word, until another key press: held down, it neither types nor takes another word.
    var choiceKeyCode: UInt16?
    /// The last key was a letter held down, so macOS may be showing its accents.
    var isLetterHeld = false
    /// Set while `choices` are on screen without a suggestion.
    var bareChoicesField: FieldSnapshot?
    /// Esc on such a list: no more of them in this field.
    var declinesBareChoices = false
    /// What the model was asked for the suggestion on screen, so the choices reuse its cached prompt. Gone with the suggestion.
    var choiceRequest: CompletionRequest?
    /// Bumped whenever pending work becomes stale; async steps compare it before touching state.
    var generation = 0
    var requestTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    var wordTracker = TypedWordTracker()
    /// Words the user finished typing, counted once the next snapshot shows the field is eligible.
    var pendingTypedWords: [String] = []
    var sentenceTracker = TypedSentenceTracker()
    /// Sentences the user finished, offered to phrase learning once the next snapshot shows the field is eligible
    /// and nothing can still change them (a typo fix on offer, an accept the undo key could take back).
    var pendingSentences: [String] = []
    /// What was typed in one go up to now, to tell early whether the field shows it.
    var typedRun = TypedRun()
    var headStart: HeadStart?
    var headStartTask: Task<Void, Never>?
    /// False once the engine asked for a model and got none that is ready, or not the built-in one: early looks are then
    /// for nothing. Remembered, because asking has a price (`readyBackend`).
    var modelCanStartEarly = true
    /// How long the last read of the field took, in milliseconds, and how many in a row were slow (`Timing.slowRead`).
    var lastReadTime = 0.0
    var slowReads = 0
    /// Text the last keystroke or insertion puts before the caret; a request waits until the field shows it.
    var expectedTail: String?
    /// The last key was Return or Enter passing through: a request may wait for its line break (`isBehind`).
    var expectsLineBreak = false
    /// Lower-cased words whose typo fix the user does not want this session: Esc, or passed over `typoPassesToDecline` times.
    var declinedTypos: Set<String> = []
    private var typoPasses: [String: Int] = [:]
    private static let typoPassesToDecline = 2
    /// Accepts the undo key can take back; cleared by anything else the user does.
    var undoHistory: UndoHistory<ActiveSuggestion>
    /// Bumped whenever the undo history is forgotten; an undo still in flight stops before touching the field.
    var undoGeneration = 0
    /// The undo in flight. Each undo waits for the previous one, so quick presses walk back in order.
    var undoTask: Task<Void, Never>?
    /// Form fields (element and kind) whose About me offer the user turned down this session, with Esc or by undoing it,
    /// and fields where they turned down the name after a sign-off (as `.fullName`).
    var declinedAboutMe: [(element: AXUIElement, kind: FieldKind)] = []
    static let maximumDeclinedAboutMe = 32
    /// Completions the user turned down in the field they are in (`rejectionsField`). Forgotten in another field or
    /// app, and when Tabbit pauses or stops (`forgetTurnedDown`).
    var rejections = SuggestionRejections()
    var rejectionsField: (pid: pid_t, element: AXUIElement, bundleID: String)?
    /// How the last request in each app ended, by bundle ID. Only in memory.
    private var lastTries: [String: SuggestionTry] = [:]
    /// Times the request that is running; every new one starts its own. A request checks `isCurrent` after every wait,
    /// so one that was overtaken never writes into the next one's.
    var stopwatch: RequestStopwatch?
    /// How long the last requests in each app took, by bundle ID. Only in memory.
    private var timings: [String: RequestTimings] = [:]
    /// Test-only: receives every request's times. Nil in the app.
    var timingSink: ((RequestTiming) -> Void)?
    /// The suggestion the last key typed over, until the next key shows whether the user kept what they typed.
    var pendingTypeOver: TypeOver?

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
    func note(_ outcome: SuggestionTry.Outcome) {
        stopwatch?.noteOutcome(outcome)
        guard let app = focus.frontmostApp() else { return }
        lastTries[app.bundleID] = outcome == .rejected(.siteBlocked) ? nil : SuggestionTry(outcome: outcome, at: Date())
    }

    /// After typing or inserting, re-reads the field so the rest of the suggestion follows the caret.
    /// - Parameter checksTypos: The user is typing along with the suggestion, and a word they finish that way may still be
    ///   misspelled: the suggestion continued what was there. Not after an accept, where the next Tab would take the fix.
    func scheduleRefresh(checksTypos: Bool = false) {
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
    func scheduleChainedRequest(after suggestion: ActiveSuggestion) {
        guard suggestion.aboutMe?.isSignOff != true, let last = suggestion.progress.text.last,
              !CaretPosition.sentenceEnders.contains(last) else { return }
        scheduleRequest()
    }

    /// `movingFocus`: Tab or Shift-Tab passed through, so focus may be on its way to another field. The field is then
    /// read a little later (`Timing.focusSettle`), but only while About me has something to offer.
    func scheduleRequest(movingFocus: Bool = false) {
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

    func cancelPendingWork() {
        keepTiming()
        generation &+= 1
        requestTask?.cancel()
        requestTask = nil
        dropHeadStart()
    }

    func isCurrent(_ generation: Int) -> Bool {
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
    func readField(early: Bool = false) -> FieldSnapshot? {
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
    var answersSlowly: Bool { slowReads >= 2 }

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
    func dropPendingText() {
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

    // MARK: Turned down

    /// Points `rejections` at `field`, forgetting what was turned down in another one.
    func useRejections(of field: FieldSnapshot) {
        if let known = rejectionsField, known.pid == field.pid, CFEqual(known.element, field.element) { return }
        rejections = SuggestionRejections()
        declinesBareChoices = false
        rejectionsField = (field.pid, field.element, field.appBundleID)
    }

    /// The user left the field (another app, a blocked one) or Tabbit paused or stopped: nothing of what they turned
    /// down is kept.
    func forgetTurnedDown() {
        rejections = SuggestionRejections()
        rejectionsField = nil
        pendingTypeOver = nil
    }

    func turnDown(_ text: String, after prefix: String, prefixIsWholeText: Bool, in field: FieldSnapshot) {
        useRejections(of: field)
        rejections.turnDown(text, after: prefix, prefixIsWholeText: prefixIsWholeText)
    }

    /// The key after a type-over decides it: a Delete or a shortcut (⌘Z) takes the typed text back, so it was a slip
    /// and does not count. Anything else keeps it, and it counts towards turning that continuation down.
    func settleTypeOver(after intent: KeyIntent) {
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

    // MARK: Session

    /// Takes what shows for `field` away once its window is gone. Only a quick look (no text, no caret), and any text field
    /// of the same app counts: some apps swap a field's element while it is in use, and another window tells by itself.
    func watchField(_ field: FieldSnapshot) {
        let pid = AXElement(raw: field.element).pid
        fieldWatch.start(isThere: { [weak self] in
            guard let glance = self?.focus.glance() else { return false }
            return AXElement(raw: glance.element).pid == pid
        }, onGone: { [weak self] in self?.caretMayHaveMoved() })
    }

    /// Hides the suggestion. A typo fix that went away twice without being accepted is not offered again this session: a
    /// fast typist is past the first one before seeing it.
    func endSession(declined: Bool = true) {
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
    func recordShownIfNeeded() {
        guard let current = active, !current.isShownRecorded else { return }
        active?.isShownRecorded = true
        stats.recordSuggestionShown(words: WordChunker.wordCount(current.progress.text), app: current.field.appName)
    }

    func pause(_ duration: Duration) async -> Bool { await pause(until: .now + duration) }

    func pause(until deadline: ContinuousClock.Instant) async -> Bool {
        do {
            try await Task.sleep(until: deadline, clock: .continuous)
            return true
        } catch {
            return false
        }
    }
}
