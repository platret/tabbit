import AppKit
import SwiftUI

/// Where the bunny and its bubble stand on each step. The bunny is one view for the whole onboarding, so it
/// springs between these spots (and sizes) instead of being replaced.
struct OnboardingStage: Equatable {
    /// Side the bunny is drawn at; smaller steps scale it down.
    static let bunnySide: CGFloat = 190
    static let size = CGSize(width: 720, height: 520)

    var bunnyCenter: CGPoint
    var bunnyScale: CGFloat
    /// Top-left corner and width of the bubble.
    var bubbleOrigin: CGPoint
    var bubbleWidth: CGFloat
    var tail: BubbleTail
    var tailOffset: CGFloat
    var titleSize: CGFloat

    static func `for`(_ step: OnboardingStep) -> OnboardingStage {
        switch step {
        case .welcome:
            return OnboardingStage(bunnyCenter: CGPoint(x: 206, y: 226), bunnyScale: 1.14,
                                   bubbleOrigin: CGPoint(x: 352, y: 128), bubbleWidth: 322,
                                   tail: .leading, tailOffset: 92, titleSize: 34)
        case .name:
            // A step back from the hello: the bunny a little smaller, the question beside it, the field below.
            return OnboardingStage(bunnyCenter: CGPoint(x: 196, y: 236), bunnyScale: 0.98,
                                   bubbleOrigin: CGPoint(x: 332, y: 116), bubbleWidth: 350,
                                   tail: .leading, tailOffset: 70, titleSize: 26)
        case .permissions, .model, .personalize, .tryIt:
            return OnboardingStage(bunnyCenter: CGPoint(x: 90, y: 96), bunnyScale: 0.5,
                                   bubbleOrigin: CGPoint(x: 160, y: 52), bubbleWidth: 440,
                                   tail: .leading, tailOffset: 38, titleSize: 22)
        case .done:
            return OnboardingStage(bunnyCenter: CGPoint(x: 548, y: 206), bunnyScale: 0.7,
                                   bubbleOrigin: CGPoint(x: 410, y: 310), bubbleWidth: 276,
                                   tail: .top, tailOffset: 138, titleSize: 22)
        }
    }

    /// The bunny's drawn side on this step.
    var bunnySize: CGFloat { Self.bunnySide * bunnyScale }

    /// Partway from `a` to `b` (0 is `a`), for drawing a frame in the middle of a move. Like the live move,
    /// positions and sizes travel while the tail's side and the title size switch at once.
    static func interpolate(_ a: OnboardingStage, _ b: OnboardingStage, _ t: CGFloat) -> OnboardingStage {
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
        func mix(_ p: CGPoint, _ q: CGPoint) -> CGPoint { CGPoint(x: mix(p.x, q.x), y: mix(p.y, q.y)) }
        return OnboardingStage(bunnyCenter: mix(a.bunnyCenter, b.bunnyCenter), bunnyScale: mix(a.bunnyScale, b.bunnyScale),
                               bubbleOrigin: mix(a.bubbleOrigin, b.bubbleOrigin), bubbleWidth: mix(a.bubbleWidth, b.bubbleWidth),
                               tail: b.tail, tailOffset: mix(a.tailOffset, b.tailOffset),
                               titleSize: b.titleSize)
    }

    /// Where its feet are (the mark's bottom sits a little above the box's bottom).
    var floor: CGPoint { CGPoint(x: bunnyCenter.x + bunnySize * 0.01, y: bunnyCenter.y + bunnySize * 0.47) }
}

/// First run, made fun: the bunny greets you, asks your name, asks for its two permissions, gets a brain, asks
/// what it may learn from your writing, lets you practise every key in a scripted playground and shows where it
/// lives. It talks you through all of it.
struct OnboardingView: View {
    var onFinish: () -> Void = {}
    @State private var model: OnboardingModel

    private let permissions = PermissionsCenter.shared
    private let store = ModelStore.shared
    private let preferences = Preferences.shared
    @State private var keyMonitor: Any?
    /// False until the window first shows: the bunny then pops up from its shadow and its bubble follows.
    @State private var introduced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(model: OnboardingModel? = nil, onFinish: @escaping () -> Void = {}) {
        _model = State(initialValue: model ?? OnboardingModel())
        self.onFinish = onFinish
    }

    /// Where the bunny and bubble stand: the step's spot, or partway there in a review render of a move.
    private var stage: OnboardingStage {
        guard let frame = model.transitionFrameOverride else { return .for(model.step) }
        return .interpolate(.for(frame.from), .for(model.step), frame.progress)
    }

    private var isIntroduced: Bool { introduced || model.isSnapshot }

    var body: some View {
        ZStack(alignment: .topLeading) {
            OnboardingBackdrop(light: stage.bunnyCenter, radius: stage.bunnySize * 1.5,
                               floor: stage.floor, floorWidth: stage.bunnySize * 0.62)
                .animation(motionAnimation(OnboardingMotion.travel), value: model.step)

            pages

            if model.step == .done && isReady {
                celebration
            }

            bubble
            bunny

            footer
                .frame(width: OnboardingStage.size.width)
                .offset(y: OnboardingStage.size.height - 66)
        }
        .frame(width: OnboardingStage.size.width, height: OnboardingStage.size.height, alignment: .topLeading)
        .environment(\.onboardingSnapshot, model.isSnapshot)
        .onContinuousHover(coordinateSpace: .local) { phase in
            trackPointer(phase)
        }
        .onAppear {
            installKeys()
            guard !introduced else { return }
            if model.isResumed && !model.isSnapshot {
                // Back after a relaunch (often macOS's "Quit & Reopen" for a permission): read the switches at
                // once so fresh grants already show as on, and say welcome back.
                permissions.refresh()
                model.greetOnReturn()
            }
            withAnimation(motionAnimation(.spring(response: 0.55, dampingFraction: 0.62))) { introduced = true }
        }
        .onDisappear(perform: removeKeys)
        .onChange(of: permissions.accessibility) { _, granted in permissionChanged(granted) }
        .onChange(of: permissions.inputMonitoring) { _, granted in permissionChanged(granted) }
        .onChange(of: modelReady) { _, ready in
            guard ready, model.step == .model else { return }
            model.flash(.excited, for: 1.8)
            model.play(.hop)
        }
        .onChange(of: isReady) { _, ready in
            guard ready, model.step == .done else { return }
            preferences.hasCompletedOnboarding = true
            model.celebrateReady()
        }
        .ignoresSafeArea()
    }

    // MARK: Bunny and bubble

    private var bunny: some View {
        BunnyView(mood: model.mood(downloading: isDownloading, modelReady: modelReady,
                                   permissionsGranted: hasRequired, waitingOn: waitingOn, isReady: isReady),
                  size: OnboardingStage.bunnySide,
                  style: .standing,
                  motion: model.isSnapshot ? .still : .lively,
                  cue: model.cue)
            // First appearance: it springs up from its feet.
            .scaleEffect(isIntroduced ? 1 : 0.3, anchor: UnitPoint(x: 0.5, y: 0.97))
            .opacity(isIntroduced ? 1 : 0)
            .scaleEffect(stage.bunnyScale)
            .offset(x: stage.bunnyCenter.x - OnboardingStage.bunnySide / 2,
                    y: stage.bunnyCenter.y - OnboardingStage.bunnySide / 2)
            .animation(motionAnimation(OnboardingMotion.travel), value: model.step)
            .onTapGesture { model.play(.hop) }
            .onHover { inside in
                guard !model.isSnapshot else { return }
                (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
            }
            .accessibilityHidden(true)
    }

    /// The finale's carrot burst, thrown up from behind the bunny's head as it lands. The bunny's travel spring
    /// is within a few points of the Done spot after about 0.4 s, so the burst waits that long: earlier, the
    /// carrots would fly out of empty space ahead of the bunny.
    private var celebration: some View {
        let done = OnboardingStage.for(.done)
        return CelebrationBurst(origin: CGPoint(x: done.bunnyCenter.x, y: done.bunnyCenter.y - done.bunnySize * 0.2),
                                delay: 0.42, frameTime: model.celebrationFrameOverride)
            .frame(width: OnboardingStage.size.width, height: OnboardingStage.size.height)
            .transition(.identity)
    }

    private var bubble: some View {
        let line = model.line(permissionsGranted: hasRequired, downloading: isDownloading,
                              modelReady: modelReady, needsRestart: needsRestart,
                              modelFailed: modelFailed, isReady: isReady)
        return SpeechBubble(line: line, tail: stage.tail, tailOffset: stage.tailOffset, titleSize: stage.titleSize)
            .id(line)
            .transition(.asymmetric(
                insertion: reduceMotion ? .opacity : .scale(scale: 0.9, anchor: bubbleAnchor).combined(with: .opacity),
                removal: .opacity.animation(.easeOut(duration: 0.08))))
            .frame(width: stage.bubbleWidth, alignment: .topLeading)
            // Review render of a move: the new bubble partway through popping in, as it does live.
            .scaleEffect(model.transitionFrameOverride.map { 0.9 + 0.1 * $0.progress } ?? 1, anchor: bubbleAnchor)
            .opacity(model.transitionFrameOverride.map { Double(min(1, $0.progress * 1.5)) } ?? 1)
            // First appearance: the bubble pops out of the bunny a beat after it lands.
            .scaleEffect(isIntroduced || reduceMotion ? 1 : 0.6, anchor: bubbleAnchor)
            .opacity(isIntroduced ? 1 : 0)
            .animation(motionAnimation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.22)), value: introduced)
            .offset(x: stage.bubbleOrigin.x, y: stage.bubbleOrigin.y)
            // A step change always changes the line too; the step's travel sits closer to the bubble, so it wins
            // over the line's quicker spring. On the way to the finale its path crosses the bunny's: it trails a
            // beat, so the bunny lands first.
            .animation(motionAnimation(.spring(response: 0.62, dampingFraction: 0.8).delay(model.step == .done ? 0.12 : 0)),
                       value: model.step)
            // A new line on the same step (a reaction while practising): the quicker spring.
            .animation(motionAnimation(.spring(response: 0.42, dampingFraction: 0.72)), value: line)
    }

    private var bubbleAnchor: UnitPoint {
        switch stage.tail {
        case .leading: return .leading
        case .trailing: return .trailing
        case .top: return .top
        }
    }

    // MARK: Steps

    /// The step's page. A move slides the old page out and the new one in from the side you are heading to;
    /// a review render of a move draws both pages partway.
    @ViewBuilder
    private var pages: some View {
        if let frame = model.transitionFrameOverride {
            let forward = model.step.rawValue > frame.from.rawValue
            content(for: frame.from)
                .modifier(StepSlideModifier.leaving(progress: frame.progress, forward: forward))
            content(for: model.step)
                .modifier(StepSlideModifier.entering(progress: 1 - frame.progress, forward: forward))
        } else {
            content(for: model.step)
                .id(model.step)
                .transition(.onboardingStep(forward: model.forward, reduceMotion: reduceMotion))
        }
    }

    @ViewBuilder
    private func content(for step: OnboardingStep) -> some View {
        switch step {
        case .welcome: WelcomeContent(model: model)
        case .name: NameContent(model: model, onSubmit: submitName)
        case .permissions: PermissionsContent(permissions: permissions, grantedOverride: model.grantedOverride,
                                              restartOverride: model.restartOverride)
        case .model: BrainContent(stateOverride: model.modelStateOverride, advice: model.modelAdvice, isReady: modelReady)
        case .personalize: PersonalizeContent(model: model)
        case .tryIt: PlaygroundView(model: model)
        case .done: DoneContent(keys: model.keys, firstName: model.firstName, gaps: gaps, onFix: fix)
        }
    }

    private var footer: some View {
        HStack {
            if let previous = model.step.previous, model.step != .done {
                Button(tr("Back")) { move(to: previous) }
                    .buttonStyle(OnboardingQuietButtonStyle())
            }
            Spacer()
            if model.step == .name {
                HStack(spacing: 8) {
                    // While the bunny says hello, Skip steps aside rather than greying out.
                    Button(tr("Skip")) { advance() }
                        .buttonStyle(OnboardingQuietButtonStyle())
                        .opacity(model.isGreeting ? 0 : 1)
                        .allowsHitTesting(!model.isGreeting)
                        .accessibilityHidden(model.isGreeting)
                    // Return in the field submits too (the field handles it first). A second press while the
                    // bunny says hello is ignored by `submitName`, so the button keeps its colour meanwhile.
                    Button(tr("Continue"), action: submitName)
                        .buttonStyle(OnboardingPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canSubmitName)
                }
            } else if model.step == .permissions && !hasRequired {
                // The tiles carry the orange buttons; skipping is the quiet way out.
                Button(tr("Skip for now")) { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else if model.step == .permissions && needsRestart {
                // Restart Tabbit on the page is the orange action; going on without it stays possible.
                Button(tr("Continue")) { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else if model.step == .model && !(modelReady || isDownloading) {
                // The Download button on the row is the one orange action until a brain is on its way.
                Button(tr("Skip for now")) { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else if model.step == .tryIt && !model.script.isFinished {
                // No Return shortcut here: a stray Return while practising should not skip the lessons.
                Button(tr("Skip practice")) { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else if model.step == .done && !isReady {
                // The rows carry the orange button.
                Button(tr("Finish later")) { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else {
                Button(primaryTitle, action: advance)
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .overlay {
            StepProgress(current: model.step, furthest: model.furthest,
                         canJump: { model.canJump(to: $0) && !model.isGreeting },
                         select: { move(to: $0) })
        }
        .padding(.horizontal, 26)
        .frame(height: 66)
    }

    private var primaryTitle: String {
        switch model.step {
        case .welcome: return tr("Let’s go")
        case .name: return tr("Continue")
        case .permissions: return tr("Continue")
        case .model, .personalize, .tryIt: return tr("Continue")
        case .done: return tr("Start using \(Brand.name)")
        }
    }

    private func advance() {
        if let next = model.nextStep {
            move(to: next)
        } else {
            preferences.hasCompletedOnboarding = true
            onFinish()
        }
    }

    /// Continue (or Return) on the name step: store the name, let the bunny say hello to it, then move on.
    /// Clearing a name saved earlier forgets it; a blank field with nothing saved does nothing, like the
    /// disabled button.
    private func submitName() {
        let voiceOver = NSWorkspace.shared.isVoiceOverEnabled
        switch model.submitName(voiceOver: voiceOver) {
        case .named(let name):
            preferences.userName = name
            guard !model.isSnapshot else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(OnboardingModel.greetingSeconds(voiceOver: voiceOver) * 1_000_000_000))
                guard model.step == .name, model.isGreeting else { return }
                advance()
            }
        case .cleared:
            preferences.userName = ""
            advance()
        case .blank, .ignored:
            break
        }
    }

    /// Goes to `step` with the page slide. When the direction flips (Back after Continue, a dot behind you),
    /// the page on screen first takes its new way out, then the move happens on the next turn of the run loop;
    /// SwiftUI uses the exit a leaving view was last drawn with.
    private func move(to step: OnboardingStep) {
        move(to: step, animation: motionAnimation(OnboardingMotion.page))
    }

    private func move(to step: OnboardingStep, animation: Animation?) {
        guard step != model.step else { return }
        let model = model
        let isReady = isReady
        // With something missing the tour stays open for a relaunch, until "Finish later".
        if step == .done && isReady { preferences.hasCompletedOnboarding = true }
        if model.aim(at: step) && !model.isSnapshot {
            DispatchQueue.main.async {
                withAnimation(animation) { model.go(to: step, isReady: isReady) }
            }
        } else {
            withAnimation(animation) { model.go(to: step, isReady: isReady) }
        }
    }

    /// From the last page back to a step that is not finished. Heading back, so the page leaves the other way.
    private func fix(_ step: OnboardingStep) {
        let model = model
        model.aim(at: step)
        DispatchQueue.main.async {
            withAnimation(motionAnimation(OnboardingMotion.page)) { model.fix(step) }
        }
    }

    private func motionAnimation(_ animation: Animation) -> Animation? {
        reduceMotion || model.isSnapshot ? nil : animation
    }

    // MARK: State

    private var hasRequired: Bool {
        if let granted = model.grantedOverride { return granted.isSuperset(of: [.accessibility, .inputMonitoring]) }
        return permissions.hasRequired
    }

    /// Both switches are on but Tabbit has to restart to use them (the permissions step offers Restart Tabbit).
    private var needsRestart: Bool {
        if let restart = model.restartOverride { return restart }
        guard model.grantedOverride == nil else { return false }
        return permissions.needsRestart
    }

    /// What is still missing. Review renders never read this Mac's own state.
    private var gaps: [SetupGap] { model.gapsOverride ?? (model.isSnapshot ? [] : SetupGap.current()) }

    /// Tabbit works, or will by itself once its download is done.
    private var isReady: Bool { !gaps.contains(where: \.needsAction) }

    private var modelFailed: Bool {
        if let override = model.modelStateOverride {
            if case .failed = override { return true }
            return false
        }
        if model.isSnapshot { return false }
        return OnboardingModelChoice.offered(in: store.catalog, advice: model.modelAdvice,
                                             appleIsAvailable: AppleIntelligenceStatus.current.isAvailable).contains {
            if case .failed = store.state(for: $0.id) { return true }
            return false
        }
    }

    private var isDownloading: Bool {
        if let override = model.modelStateOverride, case .downloading = override { return true }
        guard model.modelStateOverride == nil else { return false }
        return OnboardingModelChoice.offered(in: store.catalog, advice: model.modelAdvice,
                                             appleIsAvailable: AppleIntelligenceStatus.current.isAvailable).contains {
            if case .downloading = store.state(for: $0.id) { return true }
            return false
        }
    }

    private var modelReady: Bool {
        if let override = model.modelStateOverride { return override == .installed }
        if preferences.provider == .apple { return AppleIntelligenceStatus.current.isAvailable }
        if preferences.provider.isLocalServer { return InferenceService.shared.status == .ready }
        return store.state(for: store.selectedID) == .installed
    }

    /// The switch the bunny is waiting for on the permissions step (it looks at that tile).
    private var waitingOn: PermissionKind? {
        [PermissionKind.accessibility, .inputMonitoring].first { kind in
            model.grantedOverride.map { !$0.contains(kind) } ?? !permissions.isGranted(kind)
        }
    }

    private func permissionChanged(_ granted: Bool) {
        guard granted else { return }
        model.celebrateGrant()
    }

    private func trackPointer(_ phase: HoverPhase) {
        guard model.step == .welcome, !model.isSnapshot else {
            if model.pointerGaze != nil { model.pointerGaze = nil }
            return
        }
        switch phase {
        case .active(let point):
            let dx = (point.x - stage.bunnyCenter.x) / 240
            let dy = (point.y - stage.bunnyCenter.y + 30) / 220
            func q(_ v: CGFloat) -> CGFloat { (min(max(v, -1), 1) * 8).rounded() / 8 }
            let gaze = BunnyGaze(x: q(dx), y: q(dy))
            if gaze != model.pointerGaze { model.pointerGaze = gaze }
        case .ended:
            model.pointerGaze = nil
        }
    }

    // MARK: Keys

    private func installKeys() {
        guard !model.isSnapshot else { return }
        let model = model
        OnboardingKeyBridge.shared.rewriteHandler = { model.handleRewriteHotkey() }
        guard keyMonitor == nil else { return }
        // This closure outlives the view value it was made from, so it reads Reduce Motion live rather than
        // from that copy's environment.
        let move = { (step: OnboardingStep, animation: Animation?) in self.move(to: step, animation: animation) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window?.identifier?.rawValue == WindowID.onboarding else { return event }
            let used = MainActor.assumeIsolated {
                // Escape while an input method is composing in the name field cancels the composition, not the step.
                if event.keyCode == OnboardingNavigationKey.escape,
                   let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() {
                    return false
                }
                let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                // Escape or ⌘[ go back (on the practice step Escape is the undo key, so only ⌘[ does).
                if OnboardingNavigationKey.isBack(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                  step: model.step),
                   let previous = model.step.previous {
                    move(previous, calm ? nil : OnboardingMotion.page)
                    return true
                }
                guard model.step == .tryIt else { return false }
                return withAnimation(calm ? nil : .spring(response: 0.38, dampingFraction: 0.8)) {
                    model.handleKey(keyCode: event.keyCode, modifiers: event.modifierFlags)
                }
            }
            return used ? nil : event
        }
    }

    private func removeKeys() {
        OnboardingKeyBridge.shared.rewriteHandler = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

/// One dot per step. The orange capsule slides and stretches to the current step; steps already reached are
/// darker and can be clicked to jump back (or forward again) to them.
private struct StepProgress: View {
    var current: OnboardingStep
    var furthest: OnboardingStep
    var canJump: (OnboardingStep) -> Bool
    var select: (OnboardingStep) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var dots
    @State private var hovered: OnboardingStep?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(OnboardingStep.allCases, id: \.self) { step in
                dot(step)
            }
        }
        .overlay {
            // The orange capsule rides on top and takes the current dot's frame.
            Capsule()
                .fill(OnboardingPalette.orange)
                .matchedGeometryEffect(id: current, in: dots, properties: .frame, isSource: false)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.72), value: current)
        .animation(reduceMotion ? nil : OnboardingMotion.hover, value: hovered)
        // The dot just clicked becomes the current one, which takes no clicks; its hand cursor goes with it.
        .onChange(of: current) { _, _ in
            if let hovered, !canJump(hovered) { NSCursor.arrow.set() }
        }
    }

    private func dot(_ step: OnboardingStep) -> some View {
        let reachable = canJump(step)
        let isHovered = hovered == step && reachable
        return Button { select(step) } label: {
            Capsule()
                .fill(fill(for: step, hovered: isHovered))
                .matchedGeometryEffect(id: step, in: dots, isSource: true)
                .frame(width: step == current ? 22 : 7, height: 7)
                .scaleEffect(isHovered ? 1.3 : 1)
                // A comfortable target around a small dot.
                .padding(.horizontal, 3)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!reachable)
        .onHover { inside in
            if inside { hovered = step } else if hovered == step { hovered = nil }
            // Leaving always restores the arrow: the dot may have stopped being reachable while hovered.
            if inside {
                if reachable { NSCursor.pointingHand.set() }
            } else {
                NSCursor.arrow.set()
            }
        }
        .help(reachable ? step.rawValue < current.rawValue ? tr("Back to \(step.title)") : tr("Go to \(step.title)") : step.title)
        .accessibilityLabel(tr("\(step.title), step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)"))
        .accessibilityAddTraits(step == current ? .isSelected : [])
    }

    private func fill(for step: OnboardingStep, hovered: Bool) -> Color {
        if step == current { return OnboardingPalette.orange.opacity(0.25) }
        if step.rawValue <= furthest.rawValue { return Color.primary.opacity(hovered ? 0.7 : 0.42) }
        return Color.primary.opacity(0.14)
    }
}

#Preview("Onboarding") {
    OnboardingView()
}
