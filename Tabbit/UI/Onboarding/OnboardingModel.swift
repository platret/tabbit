import AppKit
import KeyboardShortcuts
import Observation
import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, name, permissions, model, personalize, tryIt, done

    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }

    /// The step's name in the progress dots' tooltips and VoiceOver labels ("Go to Practice", "Your name, step 2 of 6").
    var title: String {
        switch self {
        case .welcome: return tr("Welcome")
        case .name: return tr("Your name")
        case .permissions: return tr("Permissions")
        case .model: return tr("Brain")
        case .personalize: return tr("Make it yours")
        case .tryIt: return tr("Practice")
        case .done: return tr("All set")
        }
    }
}

/// The model the onboarding offers to download: the recommended local one, else the first local one.
enum OnboardingModelChoice {
    static func recommended(in catalog: [ModelEntry]) -> ModelEntry? {
        let local = catalog.filter { $0.provider == .llama }
        return local.first(where: \.recommended) ?? local.first
    }

    /// What the tour offers to download on this Mac, the recommended one first.
    static func offered(in catalog: [ModelEntry], advice: ModelAdvice, appleIsAvailable: Bool) -> [ModelEntry] {
        let first = catalog.first { $0.id == advice.recommendedID } ?? recommended(in: catalog)
        let other = advice.biggerID ?? advice.lighterID(appleIsAvailable: appleIsAvailable)
        return [first, catalog.first { $0.id == other }].compactMap { $0 }
    }
}

/// What the "Make it yours" step offers to learn from your own writing.
enum LearningKind: CaseIterable {
    /// Names, acronyms and other words a dictionary does not know (`Preferences.learnVocabulary`).
    case words
    /// Sentences you type again and again (`Preferences.learnPhrases`).
    case phrases

    /// The switch's name, as Settings shows it too.
    var title: String {
        switch self {
        case .words: return tr("Learn names and acronyms")
        case .phrases: return tr("Learn my phrases")
        }
    }
}

/// Where a relaunched tour opens: the saved step (never the finale, which is only reached by finishing) and
/// how far the progress dots reach.
struct OnboardingResumePoint: Equatable {
    var step: OnboardingStep
    var furthest: OnboardingStep

    init(step: OnboardingStep, furthest: OnboardingStep) {
        self.step = step
        self.furthest = furthest
    }

    /// nil starts from the top: nothing saved, progress from another tour version, or nothing past the welcome.
    init?(_ progress: TourProgress?, currentVersion: Int = Preferences.currentOnboardingVersion) {
        guard let progress, progress.version == currentVersion else { return nil }
        let last = OnboardingStep.done.rawValue - 1
        let step = min(max(progress.step, OnboardingStep.welcome.rawValue), last)
        let furthest = min(max(progress.furthest, step), last)
        guard furthest > OnboardingStep.welcome.rawValue,
              let resumeStep = OnboardingStep(rawValue: step),
              let resumeFurthest = OnboardingStep(rawValue: furthest) else { return nil }
        self.step = resumeStep
        self.furthest = resumeFurthest
    }

    var progress: TourProgress { TourProgress(step: step.rawValue, furthest: furthest.rawValue) }
}

/// What the bunny says in its speech bubble: an optional big first line and a sentence.
struct BubbleLine: Hashable {
    /// A sentence that demonstrates a suggestion: `typed`, then `ghost` as grey ghost text that gets accepted,
    /// then `then`.
    struct Demo: Hashable {
        var typed: String
        var ghost: String
        var then: String
    }

    var title: String?
    /// The whole sentence (what VoiceOver reads, and what is drawn unless there is a demo).
    var text: String
    var demo: Demo?

    init(title: String? = nil, text: String) {
        self.title = title
        self.text = text
    }

    init(title: String?, demo: Demo) {
        self.title = title
        self.text = demo.typed + demo.ghost + demo.then
        self.demo = demo
    }
}

/// Lets the global rewrite hotkey reach the onboarding playground. The hotkey is a system-wide shortcut, so
/// the onboarding window never sees its key press; `RewriteController` asks this bridge first.
@MainActor
final class OnboardingKeyBridge {
    static let shared = OnboardingKeyBridge()

    /// Set while the practice step is on screen; returns true when it used the key.
    var rewriteHandler: (() -> Bool)?

    /// Called by the rewrite controller before it rewrites the frontmost app's selection.
    func handleRewriteKey() -> Bool {
        guard let rewriteHandler,
              NSApp.keyWindow?.identifier?.rawValue == WindowID.onboarding else { return false }
        return rewriteHandler()
    }
}

/// State of the onboarding: the step, the practice script and what the bunny feels and says.
@MainActor
@Observable
final class OnboardingModel {
    private(set) var step: OnboardingStep
    /// The direction the user moved last (for the slide transition).
    private(set) var forward = true
    /// The furthest step reached so far: the progress dots let you jump back to any step up to here.
    private(set) var furthest: OnboardingStep
    private(set) var script: PlaygroundScript
    private(set) var keys: PlaygroundKeys
    /// A short-lived mood after something happened (a grant, an accept, an undo).
    private(set) var reaction: BunnyMood?
    /// A short-lived line after something happened; nil shows the step's own line.
    private(set) var reactionLine: BubbleLine?
    /// One-shot gesture for the bunny.
    private(set) var cue: BunnyCue?
    /// Where the pointer is, as a gaze from the bunny (only on the roomy steps).
    var pointerGaze: BunnyGaze?
    /// The keycap currently pressed down, for the physical press.
    private(set) var pressedKey: KeyCombo?
    /// Goes up when a key the lesson does not use was pressed (the hint wiggles).
    private(set) var nudges = 0
    /// Goes up on every success in the practice field (the field glows, the trackpad ticks).
    private(set) var successes = 0
    /// Draws a still frame for review renders: no typing, no blinking, no timers.
    let isSnapshot: Bool
    /// Review renders only: draws the Brain step as if the recommended model were in this state.
    var modelStateOverride: ModelInstallState?
    /// Review renders only: the permissions drawn as granted (nil reads the real ones).
    var grantedOverride: Set<PermissionKind>?
    /// The text in the name field. Starts as the saved name, else a guess from the Mac account's full name.
    var nameDraft: String
    /// The name the user gave (or had saved before); empty when they skipped. The view stores it in Preferences.
    private(set) var name: String
    /// True from Continue on the name step until the next step shows (the bunny is saying hello).
    private(set) var isGreeting = false
    /// Review renders only: draws the page partway through arriving from `from` (0 just left, 1 settled).
    var transitionFrameOverride: (from: OnboardingStep, progress: CGFloat)?
    /// Review renders only: draws the finale's carrot burst at this many seconds in.
    var celebrationFrameOverride: Double?
    /// Review renders only: draws the permissions step as if Tabbit needed a restart (nil reads the real state).
    var restartOverride: Bool?
    /// Review renders only: what the last page says is still missing.
    var gapsOverride: [SetupGap]?
    /// True after the last page sent the user back to a step to finish it: Continue then returns to the last page.
    private(set) var isFixing = false
    /// True when this tour picked up where an earlier launch left off (the bunny says welcome back).
    private(set) var isResumed = false
    /// Called on every step change with the step and the furthest one reached, to save them for a relaunch.
    @ObservationIgnored var onProgress: ((OnboardingStep, OnboardingStep) -> Void)?
    /// Called for the tour's sound moments. The window controller plays them (`TourSounds`); tests and review
    /// renders leave it nil and stay silent.
    @ObservationIgnored var onSound: ((TourSoundEvent) -> Void)?
    /// Where the "Make it yours" switches read and write. nil for review renders, previews and bare test
    /// models: they show `draftLearning` and write nothing.
    @ObservationIgnored private(set) var learningPreferences: Preferences?
    /// True when someone is setting Tabbit up for the first time (the tour was unfinished when the app opened
    /// it). Only then does "Learn my phrases" start on; a finished tour shown again keeps the choice made.
    @ObservationIgnored private(set) var isFirstRun = false
    /// The "Make it yours" switches on a model with no preferences behind it: both on, as a new user sees them.
    var draftLearning: Set<LearningKind> = [.words, .phrases]
    /// macOS's own grey suggestions, behind the third "Make it yours" switch. nil for review renders, previews and
    /// bare test models: they show `draftPredictionsOff` and never touch the Mac's setting.
    @ObservationIgnored private(set) var systemPredictions: SystemPredictions?
    var draftPredictionsOff = false

    /// The language of the app's own texts, for the menu on the first step. The practice field starts over with it.
    var appLanguage: AppLanguage {
        get { learningPreferences?.appLanguage ?? .english }
        set {
            learningPreferences?.appLanguage = newValue
            script.start(script.lesson)
        }
    }

    /// This Mac's memory, for the Brain step. Review renders set their own.
    var modelAdvice = ModelAdvice.current
    @ObservationIgnored private var hasGreetedReturn = false

    @ObservationIgnored private var reactionGeneration = 0
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    @ObservationIgnored private var cueCount = 0
    /// When the bunny last flicked an ear at the typing, so a fast typist does not make it flap.
    @ObservationIgnored private var lastTypingPerk: TimeInterval = -.infinity
    @ObservationIgnored private var typingPerks = 0

    /// `completed` pre-ticks lessons (review renders show the real progress state). `name` is the user's name;
    /// nil reads the saved one (still renders and tests start without a name unless they pass one).
    /// `furthest` is how far the dots reach (at least `step`; a resumed tour passes what it had reached).
    init(step: OnboardingStep = .welcome, furthest: OnboardingStep? = nil, lesson: PlaygroundLesson = .word,
         completed: Set<PlaygroundLesson> = [], keys: PlaygroundKeys? = nil, name: String? = nil,
         isSnapshot: Bool = false) {
        let name = UserName.normalized(name ?? (isSnapshot ? "" : Preferences.shared.userName))
        self.step = step
        self.furthest = furthest.map { $0.rawValue > step.rawValue ? $0 : step } ?? step
        self.name = name
        self.nameDraft = isSnapshot ? name : Self.initialNameDraft(saved: name, accountFullName: NSFullUserName())
        self.script = PlaygroundScript(lesson: lesson, completed: completed,
                                       signOff: PlaygroundScript.signOffName(UserName.firstName(of: name)))
        self.keys = keys ?? Self.currentKeys()
        self.isSnapshot = isSnapshot
    }

    /// The tour as the app opens it. While it is unfinished it opens at the step an earlier launch saved (macOS's
    /// "Quit & Reopen" after a permission, or Restart Tabbit) and saves every move for the next launch.
    /// A tour shown again after finishing starts from the top and saves nothing.
    static func forApp(preferences: Preferences? = nil, keys: PlaygroundKeys? = nil,
                       systemPredictions: SystemPredictions? = nil) -> OnboardingModel {
        let preferences = preferences ?? .shared
        let resume = preferences.hasCompletedOnboarding ? nil : OnboardingResumePoint(preferences.tourProgress)
        let model = OnboardingModel(step: resume?.step ?? .welcome, furthest: resume?.furthest, keys: keys,
                                    name: preferences.userName)
        model.isResumed = resume != nil
        // Restarted for a permission while fixing something from the last page.
        model.isFixing = resume != nil && (preferences.tourProgress?.furthest ?? 0) >= OnboardingStep.done.rawValue
        model.learningPreferences = preferences
        model.systemPredictions = systemPredictions
        model.isFirstRun = !preferences.hasCompletedOnboarding
        model.onProgress = { [weak preferences] step, furthest in
            guard let preferences, !preferences.hasCompletedOnboarding, step != .done else { return }
            preferences.tourProgress = OnboardingResumePoint(step: step, furthest: furthest).progress
        }
        return model
    }

    /// What the name field starts with: the saved name, else a guess from the Mac account's full name.
    static func initialNameDraft(saved: String, accountFullName: String) -> String {
        saved.isEmpty ? UserName.suggestion(fromFullName: accountFullName) ?? "" : saved
    }

    /// The first word of the name, for the bunny's lines. Empty without a name.
    var firstName: String { UserName.firstName(of: name) }

    /// The user's real bindings: accept keys and undo from Preferences, rewrite from the global shortcut.
    static func currentKeys() -> PlaygroundKeys {
        let preferences = Preferences.shared
        let rewrite = KeyboardShortcuts.getShortcut(for: .rewriteSelection).map {
            KeyCombo(keyCode: UInt16($0.carbonKeyCode),
                     modifiers: $0.modifiers.intersection(.deviceIndependentFlagsMask).rawValue)
        }
        return PlaygroundKeys(acceptWord: preferences.acceptWordKey, acceptAll: preferences.acceptAllKey,
                              undo: preferences.undoKey, rewrite: rewrite)
    }

    /// Key labels as one string for the bubble, e.g. "Tab", "<" or "⌥<".
    func label(_ combo: KeyCombo?) -> String {
        guard let combo else { return tr("the rewrite key") }
        return KeyComboFormatter.capLabels(for: combo).joined()
    }

    // MARK: Steps

    /// Where Continue leads.
    var nextStep: OnboardingStep? { isFixing && step != .done ? .done : step.next }

    /// From the last page back to the step that fixes what is missing.
    func fix(_ gap: OnboardingStep) {
        isFixing = true
        go(to: gap)
    }

    /// Everything works now: the finale, also when the last missing piece arrives while the last page is up.
    func celebrateReady() {
        onSound?(.finale)
        guard !isSnapshot else { return }
        // Two hops with ^ ^ eyes (and the carrot burst), then a pleased look up at the menu bar.
        flash(.excited, for: 1.4)
    }

    /// `isReady`: whether Tabbit has all it needs, for the last page. Without it there is nothing to celebrate yet.
    func go(to newStep: OnboardingStep, isReady: Bool = true) {
        guard newStep != step else { return }
        let oldStep = step
        forward = newStep.rawValue > step.rawValue
        advanceTask?.cancel()
        clearReaction()
        isGreeting = false
        keys = isSnapshot ? keys : Self.currentKeys()
        if newStep == .tryIt { script.start(script.isFinished ? .word : script.lesson) }
        let reachedBefore = newStep.rawValue <= furthest.rawValue
        step = newStep
        if newStep.rawValue > furthest.rawValue { furthest = newStep }
        if newStep == .personalize { seedPhraseLearning(reachedBefore: reachedBefore) }
        onProgress?(step, furthest)
        if newStep == .done {
            isFixing = false
            if isReady { return celebrateReady() }
        }
        // Moving on gets a very soft tick; arriving at the end gets the finale. Going back is silent.
        if forward { onSound?(.stepForward) }
        guard !isSnapshot else { return }
        switch newStep {
        case .name:
            // It hops over to its new spot, then an ear perks up: listening. (The wave belongs to
            // "Nice to meet you", not to the question.)
            play(Self.travels(from: oldStep, to: newStep) ? .hop : .bounce)
            after(0.55) { [weak self] in
                guard self?.step == .name else { return }
                self?.play(.twitch)
            }
        default:
            // Travelling to a new spot is a hop; staying put (the corner steps) is a small nod.
            play(Self.travels(from: oldStep, to: newStep) ? .hop : .bounce)
        }
    }

    /// True when the bunny stands somewhere else on `to` than on `from` (it hops there).
    static func travels(from: OnboardingStep, to: OnboardingStep) -> Bool {
        OnboardingStage.for(from).bunnyCenter != OnboardingStage.for(to).bunnyCenter
    }

    /// Sets the slide direction for a move to `target` ahead of the move itself. Returns true when it changed:
    /// the page on screen then needs one redraw with its new way out before it leaves, or it would exit toward
    /// the side it used last time.
    @discardableResult
    func aim(at target: OnboardingStep) -> Bool {
        let isForward = target.rawValue > step.rawValue
        guard target != step, isForward != forward else { return false }
        forward = isForward
        return true
    }

    /// The progress dots can take you to any step you already reached, except the one you are on. Like Back and
    /// Escape, they stay put on the last step: the tour is finished by then.
    func canJump(to target: OnboardingStep) -> Bool {
        step != .done && target != step && target.rawValue <= furthest.rawValue
    }

    // MARK: Make it yours

    /// Whether arriving at "Make it yours" turns "Learn my phrases" on. Only on someone's first set-up, and
    /// only the first time they get there: once they have seen the switch, what it shows is their choice, even
    /// after a relaunch (the furthest step is saved with the tour). People who set Tabbit up before phrases
    /// existed never pass here as a first run, so their phrase learning stays off until they turn it on.
    static func phraseLearningStartsOn(firstRun: Bool, reachedBefore: Bool) -> Bool {
        firstRun && !reachedBefore
    }

    private func seedPhraseLearning(reachedBefore: Bool) {
        guard !isSnapshot, let learningPreferences,
              Self.phraseLearningStartsOn(firstRun: isFirstRun, reachedBefore: reachedBefore) else { return }
        learningPreferences.learnPhrases = true
    }

    /// Whether the switch for `kind` is on: the saved preference, or the draft on a model without one.
    func learns(_ kind: LearningKind) -> Bool {
        guard let learningPreferences else { return draftLearning.contains(kind) }
        switch kind {
        case .words: return learningPreferences.learnVocabulary
        case .phrases: return learningPreferences.learnPhrases
        }
    }

    /// Whether macOS's own grey suggestions are off.
    var systemPredictionsOff: Bool { systemPredictions?.areOff ?? draftPredictionsOff }

    /// The user's choice only: the tour never flips this by itself, since it changes a macOS setting.
    func toggleSystemPredictions() {
        let off = !systemPredictionsOff
        if let systemPredictions { systemPredictions.setOff(off) } else { draftPredictionsOff = off }
        guard !isSnapshot, off else { return }
        play(.bounce)
    }

    /// Flips a "Make it yours" switch and saves it at once, so the choice survives a relaunch. The bunny
    /// perks up when it may learn something, and flicks an ear when it may not.
    func toggleLearning(_ kind: LearningKind) {
        let isOn = !learns(kind)
        if let learningPreferences {
            switch kind {
            case .words: learningPreferences.learnVocabulary = isOn
            case .phrases: learningPreferences.learnPhrases = isOn
            }
        } else if isOn {
            draftLearning.insert(kind)
        } else {
            draftLearning.remove(kind)
        }
        guard !isSnapshot else { return }
        if isOn {
            play(.bounce)
            flash(.happy(.down), for: 1.2)
        } else {
            play(.twitch)
        }
    }

    // MARK: Name

    /// What Continue (or Return) on the name step did.
    enum NameSubmission: Equatable {
        /// A name to store; the bunny says hello to it, the step moves on after `greetingSeconds`.
        case named(String)
        /// The field was cleared over a name saved earlier: forget it and move on.
        case cleared
        /// Blank field, nothing saved: nothing happens (the bunny's ear twitches), like the disabled button.
        case blank
        /// Not on the name step, or already greeting.
        case ignored
    }

    /// The bunny follows your typing: a smile when a name appears, an ear back when the field is emptied, and
    /// an ear flick now and then while you type (at most every 0.6 s). Returns the gesture it played.
    @discardableResult
    func noticeNameTyping(from old: String, to new: String,
                          now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> BunnyGesture? {
        guard step == .name, !isGreeting, old != new else { return nil }
        let gesture: BunnyGesture
        if old.isEmpty != new.isEmpty {
            gesture = new.isEmpty ? .twitch : .smile
        } else {
            guard now - lastTypingPerk >= 0.6 else { return nil }
            typingPerks &+= 1
            gesture = typingPerks % 2 == 0 ? .twitchLeft : .twitch
        }
        lastTypingPerk = now
        play(gesture)
        return gesture
    }

    /// What the bunny says when the tour picks up after a relaunch.
    static func welcomeBack(firstName: String) -> BubbleLine {
        BubbleLine(title: firstName.isEmpty ? tr("Welcome back!") : tr("Welcome back, \(firstName)!"),
                   text: tr("Let’s pick up where we left off."))
    }

    /// A resumed tour opens with a wave and a welcome back, once. Returns true when it greeted.
    @discardableResult
    func greetOnReturn() -> Bool {
        guard isResumed, !hasGreetedReturn else { return false }
        hasGreetedReturn = true
        say(Self.welcomeBack(firstName: firstName), mood: .hello, for: 3.2)
        play(.bounce)
        return true
    }

    /// Review renders and tests: marks the tour as picked up after a relaunch.
    func markResumed() { isResumed = true }

    /// Continue is on when there is a name to keep, or a saved one to clear.
    var canSubmitName: Bool { !UserName.normalized(nameDraft).isEmpty || !name.isEmpty }

    /// How long the bunny's hello stays before the step moves on: long enough to read the line after it typed
    /// itself out, longer with VoiceOver so the announcement can finish.
    static func greetingSeconds(voiceOver: Bool) -> Double { voiceOver ? 4.0 : 2.1 }

    /// What the bunny says once it knows your name.
    static func greeting(firstName: String) -> BubbleLine {
        BubbleLine(title: tr("Nice to meet you, \(firstName)!"), text: tr("Let’s get you set up."))
    }

    /// Continue on the name step. With a typed name the bunny says hello to it (and VoiceOver announces it).
    func submitName(voiceOver: Bool = false) -> NameSubmission {
        guard step == .name, !isGreeting else { return .ignored }
        let typed = UserName.normalized(nameDraft)
        guard !typed.isEmpty else {
            guard !name.isEmpty else {
                play(.twitch)
                return .blank
            }
            name = ""
            nameDraft = ""
            script.sign(as: nil)
            return .cleared
        }
        name = typed
        nameDraft = typed
        script.sign(as: PlaygroundScript.signOffName(firstName))
        isGreeting = true
        let line = Self.greeting(firstName: firstName)
        // .hello waves and smiles on its way in; the clap and hop stay tied to taking a suggestion.
        // The line stays a little past the step change, so it never vanishes before the slide.
        say(line, mood: .hello, for: Self.greetingSeconds(voiceOver: voiceOver) + 0.3)
        if !isSnapshot, let app = NSApp {
            NSAccessibility.post(
                element: app.keyWindow ?? app as Any,
                notification: .announcementRequested,
                userInfo: [.announcement: "\(line.title ?? "") \(line.text)",
                           .priority: NSAccessibilityPriorityLevel.high.rawValue]
            )
        }
        return .named(typed)
    }

    func start(_ lesson: PlaygroundLesson) {
        advanceTask?.cancel()
        clearReaction()
        script.start(lesson)
        if !isSnapshot { play(.blink) }
    }

    // MARK: Practice keys

    /// A key press in the onboarding window while practising. Returns true when the playground used it
    /// (the key is then swallowed, so Tab does not move the focus).
    func handleKey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard step == .tryIt else { return false }
        let event = script.handle(keyCode: keyCode, modifiers: modifiers, keys: keys)
        // Return belongs to the buttons (Next lesson, Continue): not a wrong key to wiggle at.
        if event == .ignored && (keyCode == 36 || keyCode == 76) { return false }
        press(KeyCombo(keyCode: keyCode, modifiers: modifiers.intersection([.command, .control, .option, .shift]).rawValue))
        react(to: event)
        return event != .ignored
    }

    /// The global rewrite hotkey, forwarded by `OnboardingKeyBridge`.
    func handleRewriteHotkey() -> Bool {
        guard step == .tryIt, script.lesson == .tone else { return false }
        if let rewrite = keys.rewrite { press(rewrite) }
        if script.tonesOpen {
            _ = script.handle(keyCode: 53, modifiers: [], keys: keys)
            react(to: .closedTones)
        } else {
            react(to: script.openTones())
        }
        return true
    }

    func openTones() { react(to: script.openTones()) }

    func pick(_ tone: RewriteTone) { react(to: script.pick(tone)) }

    func reselect() { script.reselect() }

    private func press(_ combo: KeyCombo) {
        pressedKey = combo
        guard !isSnapshot else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            if self?.pressedKey == combo { self?.pressedKey = nil }
        }
    }

    private func react(to event: PlaygroundEvent) {
        switch event {
        case .acceptedWord, .acceptedLine, .fixedTypo, .rewrote:
            celebrate()
        case .undone, .openedTones, .closedTones, .ignored:
            break
        }
        switch event {
        case .acceptedWord(let lessonDone):
            MascotClap.shared.clap()
            if lessonDone && script.lesson == .word {
                say(BubbleLine(title: tr("Nice!"), text: tr("One word at a time. That’s the whole trick.")), mood: .happy())
                advanceSoon()
            }
        case .acceptedLine:
            MascotClap.shared.clap()
            if script.lesson == .line {
                say(BubbleLine(title: tr("Whoosh."), text: tr("The whole rest of the line in one key.")), mood: .excited)
                advanceSoon()
            }
        case .undone:
            // The user did it right: a quick wince for the take-back, then pleased.
            MascotClap.shared.oops()
            play(.wince)
            // Still renders have no timers: they show the state that lasts (pleased), not the 0.5 s wince.
            say(BubbleLine(title: tr("Taken back."), text: tr("Got it. I won’t offer that there again.")),
                mood: isSnapshot ? .happy() : .oops)
            after(0.5) { [weak self] in self?.flash(.happy(), for: 1.9) }
            if script.lesson == .undo { advanceSoon(delay: 2.6) }
        case .fixedTypo:
            MascotClap.shared.clap()
            say(BubbleLine(title: tr("Spelled right."), text: tr("I won’t tell anyone.")), mood: .excited)
            advanceSoon()
        case .openedTones:
            clearReaction()
            play(.bounce)
        case .closedTones:
            clearReaction()
        case .rewrote:
            clearReaction()
            play(.hop)
            flash(.excited, for: 1.8)
        case .ignored:
            nudges &+= 1
            play(.twitch)
        }
    }

    /// The field glows and a Force Touch trackpad gives a light tick.
    private func celebrate() {
        successes &+= 1
        onSound?(.practiceSuccess)
        guard !isSnapshot else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    /// A permission just turned on while the tour shows the permissions step: a hop, a bright look and a chime.
    func celebrateGrant() {
        guard step == .permissions else { return }
        onSound?(.permissionGranted)
        play(.hop)
        flash(.excited, for: 1.8)
    }

    /// Moves to the next lesson after the bunny had its moment.
    private func advanceSoon(delay: Double = 1.9) {
        advanceTask?.cancel()
        guard !isSnapshot, let next = script.lesson.next else { return }
        let lesson = script.lesson
        advanceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.step == .tryIt, self.script.lesson == lesson else { return }
            let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            withAnimation(calm ? nil : .spring(response: 0.45, dampingFraction: 0.82)) { self.start(next) }
        }
    }

    // MARK: Bunny

    /// The mood the bunny shows now: a fresh reaction, else the pointer, else the step's own mood.
    func mood(downloading: Bool, modelReady: Bool, permissionsGranted: Bool,
              waitingOn: PermissionKind? = nil, isReady: Bool = true) -> BunnyMood {
        if let reaction { return reaction }
        switch step {
        case .welcome:
            if let pointerGaze { return .curious(pointerGaze) }
            return .hello
        case .name:
            // looking over at the name field, its eyes following the text as it grows
            return .curious(Self.nameGaze(for: nameDraft))
        case .permissions:
            // hopeful, eyes on the switch it is waiting for
            guard !permissionsGranted else { return .happy() }
            switch waitingOn {
            case .accessibility: return .curious(BunnyGaze(x: 0.375, y: 1))
            case .inputMonitoring: return .curious(BunnyGaze(x: 1, y: 0.625))
            default: return .curious(.downRight)
            }
        case .model:
            if downloading { return .munching }
            return modelReady ? .happy() : .curious(.down)
        case .personalize:
            // looking down at the two switches, pleased while it may learn something
            return LearningKind.allCases.contains(where: learns) ? .happy(.down) : .curious(.down)
        case .tryIt:
            return script.tonesOpen ? .curious(.down) : .curious(.downRight)
        case .done:
            // over at what is missing; else pleased, looking up at its icon in the menu bar
            guard isReady else { return .curious(.left) }
            return .happy(.upRight)
        }
    }

    /// Where the name field is, seen from the bunny on the name step.
    static let nameFieldGaze = BunnyGaze(x: 0.5, y: 0.375)

    /// The bunny reads along as you type: its eyes move right with the end of the name (in eighths, so the
    /// drawing cache stays small).
    static func nameGaze(for draft: String) -> BunnyGaze {
        let reach = min(Double(draft.count), 12) / 12
        let x = ((Double(nameFieldGaze.x) + (1 - Double(nameFieldGaze.x)) * reach) * 8).rounded() / 8
        return BunnyGaze(x: x, y: nameFieldGaze.y)
    }

    /// Shows a mood for a moment (a grant, a download finishing); a reaction line on screen stays with it.
    func flash(_ mood: BunnyMood, for seconds: Double = 1.6) {
        show(mood: mood, line: reactionLine, for: seconds)
    }

    /// Says a line for a moment, optionally with a mood.
    func say(_ line: BubbleLine, mood: BunnyMood? = nil, for seconds: Double = 2.4) {
        show(mood: mood, line: line, for: seconds)
    }

    private func show(mood: BunnyMood?, line: BubbleLine?, for seconds: Double) {
        reactionGeneration &+= 1
        let generation = reactionGeneration
        reaction = mood
        reactionLine = line
        after(seconds) { [weak self] in
            guard let self, self.reactionGeneration == generation else { return }
            self.reaction = nil
            self.reactionLine = nil
        }
    }

    func play(_ gesture: BunnyGesture) {
        cueCount &+= 1
        cue = BunnyCue(gesture, id: cueCount)
    }

    private func clearReaction() {
        reactionGeneration &+= 1
        reaction = nil
        reactionLine = nil
    }

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        guard !isSnapshot else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
            work()
        }
    }

    // MARK: Lines

    /// What the bunny says on the current step (a reaction line wins while it lasts).
    func line(permissionsGranted: Bool, downloading: Bool, modelReady: Bool, needsRestart: Bool = false,
              modelFailed: Bool = false, isReady: Bool = true) -> BubbleLine {
        if let reactionLine { return reactionLine }
        switch step {
        case .welcome:
            return BubbleLine(title: tr("Hi, I’m \(Brand.name)!"),
                              demo: .init(typed: tr("I finish your sentences right where you"),
                                          ghost: tr(" type, in any app."), then: tr(" Want to see how?")))
        case .name:
            return BubbleLine(title: tr("What should I call you?"),
                              text: tr("So I can say hi, and finish your sign-offs."))
        case .permissions:
            if permissionsGranted && needsRestart {
                return BubbleLine(title: tr("One quick restart."),
                                  text: tr("macOS needs me to restart before those two switches work. I’ll come right back to this step."))
            }
            if permissionsGranted {
                return BubbleLine(title: firstName.isEmpty ? tr("Both on. Thank you!") : tr("Both on. Thanks, \(firstName)!"),
                                  text: tr("Now I can see where you’re typing."))
            }
            // Not "I never keep what you write": learned words and phrases are kept, on this Mac.
            return BubbleLine(title: nil,
                              text: tr("First, two switches in System Settings, so I can see where you type. What you write stays on your\u{00A0}Mac."))
        case .model:
            if downloading && modelReady {
                return BubbleLine(text: tr("Munching on a new brain… The old one keeps working until it’s done."))
            }
            if downloading {
                return BubbleLine(text: tr("Munching on my brain… Keep going, it finishes in the background."))
            }
            if modelReady {
                return BubbleLine(text: tr("Brain installed. I feel smarter already."))
            }
            if modelFailed {
                return BubbleLine(text: tr("My brain got stuck on the way. The reason is right below."))
            }
            return BubbleLine(text: tr("Now give me a brain. It runs right here on your Mac, so your words never leave it."))
        case .personalize:
            if !LearningKind.allCases.contains(where: learns) {
                return BubbleLine(title: tr("Make it yours."),
                                  text: tr("No problem. I’ll stick to what I know, and you can change this in Settings."))
            }
            return BubbleLine(title: tr("Make it yours."),
                              text: tr("I can learn the names and phrases you use often, so my guesses sound like you."))
        case .tryIt:
            return lessonLine
        case .done:
            guard isReady else {
                return BubbleLine(title: tr("I can’t wait to help."),
                                  text: tr("I live up there in your menu bar. Click me any time to finish this."))
            }
            return BubbleLine(title: tr("That’s me up there!"),
                              text: tr("I live in your menu bar. Click me to pause, or to change any of this."))
        }
    }

    /// Context for each lesson. The key itself is shown once, as a keycap in the hint row under the field,
    /// never spelled out in prose (a bare "<" in a sentence reads like a typo).
    private var lessonLine: BubbleLine {
        switch script.lesson {
        case .word:
            return BubbleLine(text: tr("See the grey words? That’s my guess for what comes next."))
        case .line:
            if script.signOff != nil {
                return BubbleLine(text: tr("Like the whole guess, sign-off and all? Take the rest of the line in one go."))
            }
            return BubbleLine(text: tr("Like the whole guess? You can take the rest of the line in one go."))
        case .undo:
            return BubbleLine(text: tr("Changed your mind? Right after you take something, you can give it back."))
        case .typo:
            return BubbleLine(text: tr("I catch typos too. See the dotted word? My fix is waiting right after it."))
        case .tone:
            if script.tonesOpen {
                return BubbleLine(text: tr("Pick a style: click one or press its number."))
            }
            if let tone = script.pickedTone {
                return BubbleLine(title: tr("Same message, new voice."),
                                  text: tr("That was \(AppTexts.shared.language == .english ? tone.title.lowercased() : tone.title). Try another, or carry on when you like."))
            }
            if keys.rewrite == nil {
                return BubbleLine(text: tr("I picked a sentence for you. Click Rewrite to try another tone."))
            }
            return BubbleLine(text: tr("I picked a sentence for you. Let’s say it another way."))
        }
    }
}
