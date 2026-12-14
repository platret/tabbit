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
        case .permissions, .model, .tryIt:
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

    /// Where its feet are (the mark's bottom sits a little above the box's bottom).
    var floor: CGPoint { CGPoint(x: bunnyCenter.x + bunnySize * 0.01, y: bunnyCenter.y + bunnySize * 0.47) }
}

/// First run, made fun: the bunny greets you, asks your name, asks for its two permissions, gets a brain, lets you practise
/// every key in a scripted playground and shows where it lives. It talks you through all of it.
struct OnboardingView: View {
    var onFinish: () -> Void = {}
    @State private var model: OnboardingModel

    private let permissions = PermissionsCenter.shared
    private let store = ModelStore.shared
    private let preferences = Preferences.shared
    @State private var keyMonitor: Any?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(model: OnboardingModel? = nil, onFinish: @escaping () -> Void = {}) {
        _model = State(initialValue: model ?? OnboardingModel())
        self.onFinish = onFinish
    }

    private var stage: OnboardingStage { .for(model.step) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            OnboardingBackdrop(light: stage.bunnyCenter, radius: stage.bunnySize * 1.5,
                               floor: stage.floor, floorWidth: stage.bunnySize * 0.62)
                .animation(motionAnimation(.spring(response: 0.62, dampingFraction: 0.74)), value: model.step)

            content
                .id(model.step)
                .transition(stepTransition)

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
        .onAppear(perform: installKeys)
        .onDisappear(perform: removeKeys)
        .onChange(of: permissions.accessibility) { _, granted in permissionChanged(granted) }
        .onChange(of: permissions.inputMonitoring) { _, granted in permissionChanged(granted) }
        .onChange(of: modelReady) { _, ready in
            guard ready, model.step == .model else { return }
            model.flash(.excited, for: 1.8)
            model.play(.hop)
        }
        .ignoresSafeArea()
    }

    // MARK: Bunny and bubble

    private var bunny: some View {
        BunnyView(mood: model.mood(downloading: isDownloading, modelReady: modelReady,
                                   permissionsGranted: hasRequired),
                  size: OnboardingStage.bunnySide,
                  style: .standing,
                  motion: model.isSnapshot ? .still : .lively,
                  cue: model.cue)
            .scaleEffect(stage.bunnyScale)
            .offset(x: stage.bunnyCenter.x - OnboardingStage.bunnySide / 2,
                    y: stage.bunnyCenter.y - OnboardingStage.bunnySide / 2)
            .animation(motionAnimation(.spring(response: 0.62, dampingFraction: 0.74)), value: model.step)
            .onTapGesture { model.play(.hop) }
            .accessibilityHidden(true)
    }

    private var bubble: some View {
        let line = model.line(permissionsGranted: hasRequired, downloading: isDownloading,
                              modelReady: modelReady)
        return SpeechBubble(line: line, tail: stage.tail, tailOffset: stage.tailOffset, titleSize: stage.titleSize)
            .id(line)
            .transition(.asymmetric(
                insertion: reduceMotion ? .opacity : .scale(scale: 0.9, anchor: bubbleAnchor).combined(with: .opacity),
                removal: .opacity.animation(.easeOut(duration: 0.08))))
            .frame(width: stage.bubbleWidth, alignment: .topLeading)
            .offset(x: stage.bubbleOrigin.x, y: stage.bubbleOrigin.y)
            .animation(motionAnimation(.spring(response: 0.42, dampingFraction: 0.72)), value: line)
            .animation(motionAnimation(.spring(response: 0.62, dampingFraction: 0.8)), value: model.step)
    }

    private var bubbleAnchor: UnitPoint {
        switch stage.tail {
        case .leading: return .leading
        case .trailing: return .trailing
        case .top: return .top
        }
    }

    // MARK: Steps

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .welcome: WelcomeContent()
        case .name: NameContent(model: model, onSubmit: submitName)
        case .permissions: PermissionsContent(permissions: permissions, grantedOverride: model.grantedOverride)
        case .model: BrainContent(stateOverride: model.modelStateOverride)
        case .tryIt: PlaygroundView(model: model)
        case .done: DoneContent(keys: model.keys, firstName: model.firstName)
        }
    }

    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let edgeIn: Edge = model.forward ? .trailing : .leading
        let edgeOut: Edge = model.forward ? .leading : .trailing
        return .asymmetric(insertion: .offset(x: edgeIn == .trailing ? 40 : -40).combined(with: .opacity),
                           removal: .offset(x: edgeOut == .leading ? -40 : 40).combined(with: .opacity))
    }

    private var footer: some View {
        HStack {
            if let previous = model.step.previous, model.step != .done {
                Button("Back") { move(to: previous) }
                    .buttonStyle(OnboardingQuietButtonStyle())
            }
            Spacer()
            if model.step == .name {
                HStack(spacing: 8) {
                    // While the bunny says hello, Skip steps aside rather than greying out.
                    Button("Skip") { advance() }
                        .buttonStyle(OnboardingQuietButtonStyle())
                        .opacity(model.isGreeting ? 0 : 1)
                        .allowsHitTesting(!model.isGreeting)
                        .accessibilityHidden(model.isGreeting)
                    // Return in the field submits too (the field handles it first). A second press while the
                    // bunny says hello is ignored by `submitName`, so the button keeps its colour meanwhile.
                    Button("Continue", action: submitName)
                        .buttonStyle(OnboardingPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canSubmitName)
                }
            } else if model.step == .permissions && !hasRequired {
                // The tiles carry the orange buttons; skipping is the quiet way out.
                Button("Skip for now") { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else if model.step == .model && !(modelReady || isDownloading) {
                // The Download button on the row is the one orange action until a brain is on its way.
                Button("Skip for now") { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else if model.step == .tryIt && !model.script.isFinished {
                // No Return shortcut here: a stray Return while practising should not skip the lessons.
                Button("Skip practice") { advance() }
                    .buttonStyle(OnboardingQuietButtonStyle())
            } else {
                Button(primaryTitle, action: advance)
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .overlay { StepProgress(current: model.step) }
        .padding(.horizontal, 26)
        .frame(height: 66)
    }

    private var primaryTitle: String {
        switch model.step {
        case .welcome: return "Let’s go"
        case .name: return "Continue"
        case .permissions: return "Continue"
        case .model, .tryIt: return "Continue"
        case .done: return "Start writing"
        }
    }

    private func advance() {
        if let next = model.step.next {
            if next == .done { preferences.hasCompletedOnboarding = true }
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

    private func move(to step: OnboardingStep) {
        withAnimation(motionAnimation(.spring(response: 0.55, dampingFraction: 0.86))) { model.go(to: step) }
    }

    private func motionAnimation(_ animation: Animation) -> Animation? {
        reduceMotion || model.isSnapshot ? nil : animation
    }

    // MARK: State

    private var recommended: ModelEntry? { OnboardingModelChoice.recommended(in: store.catalog) }

    private var hasRequired: Bool {
        if let granted = model.grantedOverride { return granted.isSuperset(of: [.accessibility, .inputMonitoring]) }
        return permissions.hasRequired
    }

    private var isDownloading: Bool {
        if let override = model.modelStateOverride, case .downloading = override { return true }
        guard model.modelStateOverride == nil, let recommended,
              case .downloading = store.state(for: recommended.id) else { return false }
        return true
    }

    private var modelReady: Bool {
        if let override = model.modelStateOverride { return override == .installed }
        if preferences.provider == .apple { return AppleIntelligenceStatus.current.isAvailable }
        return store.state(for: store.selectedID) == .installed
    }

    private func permissionChanged(_ granted: Bool) {
        guard granted, model.step == .permissions else { return }
        model.play(.hop)
        model.flash(.excited, for: 1.8)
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
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window?.identifier?.rawValue == WindowID.onboarding, model.step == .tryIt else { return event }
            let used = MainActor.assumeIsolated {
                let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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

/// One dot per step; the current one is a wide orange capsule.
private struct StepProgress: View {
    var current: OnboardingStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases, id: \.self) { step in
                Capsule()
                    .fill(fill(for: step))
                    .frame(width: step == current ? 22 : 7, height: 7)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.75), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current.rawValue + 1) of \(OnboardingStep.allCases.count): \(current.title)")
    }

    private func fill(for step: OnboardingStep) -> Color {
        if step == current { return OnboardingPalette.orange }
        return step.rawValue < current.rawValue ? Color.primary.opacity(0.45) : Color.primary.opacity(0.14)
    }
}

#Preview("Onboarding") {
    OnboardingView()
}
