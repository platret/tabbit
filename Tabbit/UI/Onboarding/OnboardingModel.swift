import AppKit
import KeyboardShortcuts
import Observation
import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, name, permissions, model, tryIt, done

    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }

    /// The word under the progress dots.
    var title: String {
        switch self {
        case .welcome: return "Hello"
        case .name: return "You"
        case .permissions: return "Permissions"
        case .model: return "Brain"
        case .tryIt: return "Practice"
        case .done: return "Ready"
        }
    }
}

/// The model the onboarding offers to download: the recommended local one, else the first local one.
enum OnboardingModelChoice {
    static func recommended(in catalog: [ModelEntry]) -> ModelEntry? {
        let local = catalog.filter { $0.provider == .llama }
        return local.first(where: \.recommended) ?? local.first
    }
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

    @ObservationIgnored private var reactionGeneration = 0
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    @ObservationIgnored private var cueCount = 0

    /// `completed` pre-ticks lessons (review renders show the real progress state). `name` is the user's name;
    /// nil reads the saved one (still renders and tests start without a name unless they pass one).
    init(step: OnboardingStep = .welcome, lesson: PlaygroundLesson = .word, completed: Set<PlaygroundLesson> = [],
         keys: PlaygroundKeys? = nil, name: String? = nil, isSnapshot: Bool = false) {
        let name = UserName.normalized(name ?? (isSnapshot ? "" : Preferences.shared.userName))
        self.step = step
        self.name = name
        self.nameDraft = isSnapshot ? name : Self.initialNameDraft(saved: name, accountFullName: NSFullUserName())
        self.script = PlaygroundScript(lesson: lesson, completed: completed,
                                       signOff: PlaygroundScript.signOffName(UserName.firstName(of: name)))
        self.keys = keys ?? Self.currentKeys()
        self.isSnapshot = isSnapshot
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
        guard let combo else { return "the rewrite key" }
        return KeyComboFormatter.capLabels(for: combo).joined()
    }

    // MARK: Steps

    func go(to newStep: OnboardingStep) {
        guard newStep != step else { return }
        forward = newStep.rawValue > step.rawValue
        advanceTask?.cancel()
        clearReaction()
        isGreeting = false
        keys = isSnapshot ? keys : Self.currentKeys()
        if newStep == .tryIt { script.start(script.isFinished ? .word : script.lesson) }
        step = newStep
        if newStep == .name && !isSnapshot {
            // An ear perks up: listening. (The wave belongs to "Nice to meet you", not to the question.)
            play(.twitch)
        }
        if newStep == .done && !isSnapshot {
            // The moment of success: a hop with ^ ^ eyes, then a pleased look up at the menu bar.
            flash(.excited, for: 1.2)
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

    /// Continue is on when there is a name to keep, or a saved one to clear.
    var canSubmitName: Bool { !UserName.normalized(nameDraft).isEmpty || !name.isEmpty }

    /// How long the bunny's hello stays before the step moves on: long enough to read the line after it typed
    /// itself out, longer with VoiceOver so the announcement can finish.
    static func greetingSeconds(voiceOver: Bool) -> Double { voiceOver ? 4.0 : 2.1 }

    /// What the bunny says once it knows your name.
    static func greeting(firstName: String) -> BubbleLine {
        BubbleLine(title: "Nice to meet you, \(firstName)!", text: "Let’s get you set up.")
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
                say(BubbleLine(title: "Nice!", text: "One word at a time. That’s the whole trick."), mood: .happy())
                advanceSoon()
            }
        case .acceptedLine:
            MascotClap.shared.clap()
            if script.lesson == .line {
                say(BubbleLine(title: "Whoosh.", text: "The whole rest of the line in one key."), mood: .excited)
                advanceSoon()
            }
        case .undone:
            // The user did it right: a quick wince for the take-back, then pleased.
            MascotClap.shared.oops()
            play(.wince)
            // Still renders have no timers: they show the state that lasts (pleased), not the 0.5 s wince.
            say(BubbleLine(title: "Taken back.", text: "It’s grey again, so you can still take it."),
                mood: isSnapshot ? .happy() : .oops)
            after(0.5) { [weak self] in self?.flash(.happy(), for: 1.9) }
            if script.lesson == .undo { advanceSoon(delay: 2.6) }
        case .fixedTypo:
            MascotClap.shared.clap()
            say(BubbleLine(title: "Spelled right.", text: "I won’t tell anyone."), mood: .excited)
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
        guard !isSnapshot else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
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
    func mood(downloading: Bool, modelReady: Bool, permissionsGranted: Bool) -> BunnyMood {
        if let reaction { return reaction }
        switch step {
        case .welcome:
            if let pointerGaze { return .curious(pointerGaze) }
            return .hello
        case .name:
            // looking over at the name field
            return .curious(Self.nameFieldGaze)
        case .permissions:
            return permissionsGranted ? .happy() : .curious(.downRight)
        case .model:
            if downloading { return .munching }
            return modelReady ? .happy() : .curious(.down)
        case .tryIt:
            return script.tonesOpen ? .curious(.down) : .curious(.downRight)
        case .done:
            // pleased, looking up at its icon in the menu bar
            return .happy(.upRight)
        }
    }

    /// Where the name field is, seen from the bunny on the name step.
    static let nameFieldGaze = BunnyGaze(x: 0.85, y: 0.4)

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
    func line(permissionsGranted: Bool, downloading: Bool, modelReady: Bool) -> BubbleLine {
        if let reactionLine { return reactionLine }
        switch step {
        case .welcome:
            return BubbleLine(title: "Hi, I’m \(Brand.name)!",
                              demo: .init(typed: "I finish your sentences right where you",
                                          ghost: " type, in any app.", then: " Want to see how?"))
        case .name:
            return BubbleLine(title: "What should I call you?",
                              text: "So I can say hi, and finish your sign-offs.")
        case .permissions:
            if permissionsGranted {
                return BubbleLine(title: firstName.isEmpty ? "Both on. Thank you!" : "Both on. Thanks, \(firstName)!",
                                  text: "Now I can see where you’re typing.")
            }
            return BubbleLine(title: nil,
                              text: "First, two switches in System Settings, so I can see where you type. I\u{00A0}never keep what you write.")
        case .model:
            if downloading {
                return BubbleLine(text: "Munching on my brain… Keep going, it finishes in the background.")
            }
            if modelReady {
                return BubbleLine(text: "Brain installed. I feel smarter already.")
            }
            return BubbleLine(text: "Now give me a brain. It runs right here on your Mac, so your words never leave it.")
        case .tryIt:
            return lessonLine
        case .done:
            return BubbleLine(title: "That’s me up there!",
                              text: "I live in your menu bar. Click me to pause, or to change any of this.")
        }
    }

    /// Context for each lesson. The key itself is shown once, as a keycap in the hint row under the field,
    /// never spelled out in prose (a bare "<" in a sentence reads like a typo).
    private var lessonLine: BubbleLine {
        switch script.lesson {
        case .word:
            return BubbleLine(text: "See the grey words? That’s my guess for what comes next.")
        case .line:
            if script.signOff != nil {
                return BubbleLine(text: "Like the whole guess, sign-off and all? Take the rest of the line in one go.")
            }
            return BubbleLine(text: "Like the whole guess? You can take the rest of the line in one go.")
        case .undo:
            return BubbleLine(text: "Changed your mind? Right after you take something, you can give it back.")
        case .typo:
            return BubbleLine(text: "I catch typos too. See the dotted word? My fix is waiting right after it.")
        case .tone:
            if script.tonesOpen {
                return BubbleLine(text: "Pick a style: click one or press its number.")
            }
            if let tone = script.pickedTone {
                return BubbleLine(title: "Same message, new voice.",
                                  text: "That was \(tone.title.lowercased()). Try another, or carry on when you like.")
            }
            if keys.rewrite == nil {
                return BubbleLine(text: "I picked a sentence for you. Click Rewrite to try another tone.")
            }
            return BubbleLine(text: "I picked a sentence for you. Let’s say it another way.")
        }
    }
}
