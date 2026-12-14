import AppKit
import SwiftUI

/// The onboarding's motion language in one place: the springs, the page slide between steps, the staggered
/// entrance of a step's parts and the finale's carrot burst. Every piece falls back to a plain fade (or to
/// nothing) under Reduce Motion, and draws its settled state in still review renders.
enum OnboardingMotion {
    /// Moving between steps: quick to answer, a little give at the end, and interruptible (a spring picks up
    /// from wherever the page is when the user clicks again).
    static let page = Animation.spring(response: 0.5, dampingFraction: 0.84)
    /// The bunny travelling to its next spot: a touch bouncier than the page, so it lands rather than slides.
    static let travel = Animation.spring(response: 0.62, dampingFraction: 0.72)
    /// A part of a step rising into place.
    static let rise = Animation.spring(response: 0.46, dampingFraction: 0.8)
    /// Small controls answering the pointer.
    static let hover = Animation.spring(response: 0.24, dampingFraction: 0.7)

    /// How long after a step starts its part number `order` begins to rise: the page slide leads, then the
    /// parts follow a few tens of milliseconds apart.
    static func entranceDelay(_ order: Int) -> Double { 0.07 + 0.055 * Double(max(order, 0)) }
}

// MARK: - Page slide

/// One state of the page slide. `progress` 0 is the page at rest, 1 fully away toward `side` (+1 the
/// trailing edge, −1 the leading edge). An entering page comes in from further out and sharper; a leaving page
/// travels less and fades sooner, so the two never fight for attention.
struct StepSlideModifier: ViewModifier {
    enum Role { case entering, leaving }

    var progress: CGFloat
    var side: CGFloat
    var role: Role

    static func entering(progress: CGFloat, forward: Bool) -> StepSlideModifier {
        StepSlideModifier(progress: progress, side: forward ? 1 : -1, role: .entering)
    }

    static func leaving(progress: CGFloat, forward: Bool) -> StepSlideModifier {
        StepSlideModifier(progress: progress, side: forward ? -1 : 1, role: .leaving)
    }

    private var distance: CGFloat { role == .entering ? 64 : 44 }
    private var shrink: CGFloat { role == .entering ? 0.035 : 0.02 }
    private var blur: CGFloat { role == .entering ? 5 : 3 }
    /// A leaving page is gone a little past halfway; an entering one shows from the start.
    private var opacity: Double {
        let p = Double(min(max(progress, 0), 1))
        return role == .leaving ? max(0, 1 - p * 1.7) : 1 - p
    }

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .scaleEffect(1 - shrink * progress, anchor: side > 0 ? .leading : .trailing)
            .offset(x: side * distance * progress)
            .blur(radius: blur * progress)
    }
}

extension AnyTransition {
    /// Steps slide in from the side the user is heading to and leave toward the other: forward pages come
    /// from the trailing edge, Back plays the same motion in reverse. Reduce Motion is a plain crossfade.
    static func onboardingStep(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: StepSlideModifier.entering(progress: 1, forward: forward),
                                 identity: StepSlideModifier.entering(progress: 0, forward: forward)),
            removal: .modifier(active: StepSlideModifier.leaving(progress: 1, forward: forward),
                               identity: StepSlideModifier.leaving(progress: 0, forward: forward)))
    }
}

// MARK: - Staggered entrance

/// A part of a step that rises into place a moment after the page arrives (title, then body, then controls).
/// Reduce Motion fades it in without moving; still renders draw it in place.
private struct OnboardingEntrance: ViewModifier {
    var order: Int

    @Environment(\.onboardingSnapshot) private var snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let visible = shown || snapshot
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduceMotion ? 0 : 14)
            .scaleEffect(visible || reduceMotion ? 1 : 0.985, anchor: .top)
            .onAppear {
                guard !snapshot, !shown else { return }
                let animation = reduceMotion
                    ? Animation.easeOut(duration: 0.2)
                    : OnboardingMotion.rise.delay(OnboardingMotion.entranceDelay(order))
                withAnimation(animation) { shown = true }
            }
    }
}

extension View {
    /// Rises into place `order` beats after its step appears.
    func onboardingEntrance(_ order: Int) -> some View {
        modifier(OnboardingEntrance(order: order))
    }
}

// MARK: - Keys

/// Keyboard navigation that is not a button shortcut. Return belongs to the default buttons; this only decides
/// Back: Escape or ⌘[ go one step back, except on the first and last steps. While practising, Escape is the
/// undo key, so only ⌘[ goes back there.
enum OnboardingNavigationKey {
    static let escape: UInt16 = 53
    static let leftBracket: UInt16 = 33

    static func isBack(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, step: OnboardingStep) -> Bool {
        guard step.previous != nil, step != .done else { return false }
        let mods = modifiers.intersection([.command, .control, .option, .shift])
        if keyCode == leftBracket && mods == .command { return true }
        if keyCode == escape && mods.isEmpty { return step != .tryIt }
        return false
    }
}

// MARK: - Carrot burst

/// One piece of the finale's burst: a little carrot, a dot or a short streak, thrown up and out from the
/// bunny, pulled down by gravity, spinning, and fading before it lands.
struct BurstParticle: Equatable {
    enum Kind: CaseIterable { case carrot, dot, streak }

    var kind: Kind
    /// Launch direction in radians (0 is right, −π/2 straight up).
    var angle: Double
    /// Launch speed in points per second.
    var speed: Double
    /// Turns per second.
    var spin: Double
    var size: Double
    /// Seconds after the burst starts that this piece is thrown.
    var delay: Double
    /// Index into `CelebrationBurst.colors`.
    var color: Int

    static let gravity = 620.0
    /// Air resistance: speed lost per second, as a fraction.
    static let drag = 1.6

    /// Where the piece is `time` seconds into the burst, relative to the origin; nil before it is thrown.
    func offset(at time: Double) -> CGPoint? {
        let t = time - delay
        guard t >= 0 else { return nil }
        // Velocity decays with drag; position is its integral, plus gravity.
        let k = Self.drag
        let travel = (1 - exp(-k * t)) / k
        let x = cos(angle) * speed * travel
        let y = sin(angle) * speed * travel + 0.5 * Self.gravity * t * t
        return CGPoint(x: x, y: y)
    }

    /// Opacity at `time`: pops in, holds, then fades out over the last part of the burst.
    func opacity(at time: Double, duration: Double) -> Double {
        let t = time - delay
        guard t >= 0 else { return 0 }
        let life = duration - delay
        let fadeStart = life * 0.55
        if t < 0.06 { return t / 0.06 }
        if t < fadeStart { return 1 }
        return max(0, 1 - (t - fadeStart) / (life - fadeStart))
    }

    /// A fixed, pleasant spread of pieces (a seeded generator, so every finale and every test looks the same).
    static func burst(count: Int = 34, seed: UInt64 = 0x7AB_B17) -> [BurstParticle] {
        var state = seed
        func next() -> Double {
            // SplitMix64: tiny, fast and well spread.
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
        return (0..<count).map { index in
            let kind: Kind = index % 3 == 0 ? .carrot : (index % 3 == 1 ? .dot : .streak)
            // A fan from up-left to up-right, never below the horizon.
            let angle = -Double.pi / 2 + (next() - 0.5) * Double.pi * 0.85
            return BurstParticle(kind: kind,
                                 angle: angle,
                                 speed: 260 + next() * 260,
                                 spin: (next() - 0.5) * 3.2,
                                 size: kind == .carrot ? 13 + next() * 5 : (kind == .dot ? 5 + next() * 3 : 9 + next() * 5),
                                 delay: next() * 0.08,
                                 color: Int(next() * Double(CelebrationBurst.colors.count)) % CelebrationBurst.colors.count)
        }
    }
}

/// The finale: a quick burst of carrots and confetti in the brand's oranges, about a second long, that plays
/// once and stops (its timeline pauses when it is over, so nothing keeps drawing). Hidden under Reduce Motion.
/// `frameTime` draws one fixed moment instead, for still review renders.
struct CelebrationBurst: View {
    /// Where the pieces are thrown from, in this view's own space.
    var origin: CGPoint
    /// Seconds to wait before throwing (so the bunny lands first).
    var delay: Double = 0.42
    var frameTime: Double?

    static let duration = 1.15
    static let colors: [Color] = [
        BunnyStyle.brandOrange,
        OnboardingPalette.orangeDeep,
        Color(red: 1, green: 0.66, blue: 0.40),
        Color(red: 1, green: 0.80, blue: 0.62),
        Color(red: 0.98, green: 0.52, blue: 0.22),
    ]
    /// The carrots' leafy tops.
    static let leaf = Color(red: 0.36, green: 0.70, blue: 0.32)

    private static let particles = BurstParticle.burst()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?

    var body: some View {
        Group {
            if let frameTime {
                canvas(at: frameTime)
            } else if !reduceMotion {
                TimelineView(.animation(minimumInterval: nil, paused: start == nil)) { timeline in
                    canvas(at: start.map { timeline.date.timeIntervalSince($0) } ?? -1)
                }
                .task {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    start = Date()
                    try? await Task.sleep(nanoseconds: UInt64(Self.duration * 1_000_000_000))
                    // Over: stop the timeline (the canvas draws nothing past the end anyway).
                    start = nil
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func canvas(at time: Double) -> some View {
        Canvas { context, _ in
            guard time >= 0, time <= Self.duration else { return }
            for particle in Self.particles {
                guard let offset = particle.offset(at: time) else { continue }
                let opacity = particle.opacity(at: time, duration: Self.duration)
                guard opacity > 0.01 else { continue }
                var piece = context
                piece.opacity = opacity
                piece.translateBy(x: origin.x + offset.x, y: origin.y + offset.y)
                piece.rotate(by: .radians((time - particle.delay) * particle.spin * 2 * .pi + particle.angle))
                Self.draw(particle, in: &piece)
            }
        }
    }

    private static func draw(_ particle: BurstParticle, in context: inout GraphicsContext) {
        let s = particle.size
        let color = colors[particle.color]
        switch particle.kind {
        case .dot:
            context.fill(Path(ellipseIn: CGRect(x: -s / 2, y: -s / 2, width: s, height: s)), with: .color(color))
        case .streak:
            context.fill(Path(roundedRect: CGRect(x: -s / 2, y: -1.6, width: s, height: 3.2), cornerRadius: 1.6),
                         with: .color(color))
        case .carrot:
            // A rounded cone pointing down, with two little leaves on top.
            var body = Path()
            body.move(to: CGPoint(x: -s * 0.28, y: -s * 0.36))
            body.addQuadCurve(to: CGPoint(x: s * 0.28, y: -s * 0.36), control: CGPoint(x: 0, y: -s * 0.46))
            body.addQuadCurve(to: CGPoint(x: 0, y: s * 0.5), control: CGPoint(x: s * 0.2, y: s * 0.1))
            body.addQuadCurve(to: CGPoint(x: -s * 0.28, y: -s * 0.36), control: CGPoint(x: -s * 0.2, y: s * 0.1))
            body.closeSubpath()
            context.fill(body, with: .color(BunnyStyle.brandOrange))
            for lean in [-0.5, 0.5] {
                // Each leaf leans out from the carrot's top.
                let sprout = Path(ellipseIn: CGRect(x: -s * 0.07, y: -s * 0.72, width: s * 0.14, height: s * 0.34))
                    .applying(CGAffineTransform(translationX: 0, y: -s * 0.4)
                        .rotated(by: lean)
                        .translatedBy(x: 0, y: s * 0.4))
                context.fill(sprout, with: .color(leaf))
            }
        }
    }
}
