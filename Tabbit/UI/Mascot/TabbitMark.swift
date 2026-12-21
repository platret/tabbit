import AppKit
import Observation
import SwiftUI

/// The Tabbit mark as a rig: keyframes of the outline (without eyes) over a grid of two ear poses, plus the
/// logo's eye pills, head centre and radius. Every frame has the same commands, so any pose in between is a
/// bilinear point-by-point blend. The data is generated from the logo's own geometry (`TabbitMarkRig+Data.swift`).
///
/// Ear axes:
/// - `rightEar` (u): the forward ear's angle is 30° − 15°·u. 0 is the logo, 1 the clap / perk (15°),
///   negative relaxes it outward (−0.4 = 36°).
/// - `leftEar` (t): the stem ear's angle is −8°·t, turned about the head centre so it stays flush.
///   0 is the logo, 1 tilts it 8° outward, −0.25 perks it 2° inward.
struct TabbitMarkRig: Sendable {
    /// Side of the square canvas the points are in (y down).
    let canvas: CGFloat
    /// Centre and radius of the head circle, in canvas units.
    let head: CGPoint
    let headRadius: CGFloat
    /// The logo's eye pills (fully rounded ends), left then right, in canvas units.
    let eyes: [CGRect]
    /// Keyframe positions along each ear axis, ascending.
    let rightEarStops: [CGFloat]
    let leftEarStops: [CGFloat]
    private let ops: [UInt8]
    private let frames: [[CGFloat]]

    init(canvas: CGFloat, ops: String, head: CGPoint, headRadius: CGFloat, rightEar: [CGFloat], leftEar: [CGFloat],
         eyes: [CGRect], frames: [[CGFloat]]) {
        self.canvas = canvas
        self.ops = Array(ops.utf8)
        self.head = head
        self.headRadius = headRadius
        self.rightEarStops = rightEar
        self.leftEarStops = leftEar
        self.eyes = eyes
        self.frames = frames
    }

    /// Allowed range of each axis (poses outside are clamped to the nearest valid outline).
    var rightEarRange: ClosedRange<CGFloat> { (rightEarStops.first ?? 0)...(rightEarStops.last ?? 0) }
    var leftEarRange: ClosedRange<CGFloat> { (leftEarStops.first ?? 0)...(leftEarStops.last ?? 0) }

    /// The outline (no eyes) in canvas units for an ear pose.
    func outline(rightEar: CGFloat, leftEar: CGFloat, transform: CGAffineTransform = .identity) -> CGPath {
        let (ri, rf) = Self.segment(rightEar, in: rightEarStops)
        let (li, lf) = Self.segment(leftEar, in: leftEarStops)
        let columns = rightEarStops.count
        let a = frames[li * columns + ri], b = frames[li * columns + ri + 1]
        let c = frames[(li + 1) * columns + ri], d = frames[(li + 1) * columns + ri + 1]
        let wa = (1 - rf) * (1 - lf), wb = rf * (1 - lf), wc = (1 - rf) * lf, wd = rf * lf

        func point(_ i: Int) -> CGPoint {
            let x = a[2 * i] * wa + b[2 * i] * wb + c[2 * i] * wc + d[2 * i] * wd
            let y = a[2 * i + 1] * wa + b[2 * i + 1] * wb + c[2 * i + 1] * wc + d[2 * i + 1] * wd
            return CGPoint(x: x, y: y).applying(transform)
        }

        let path = CGMutablePath()
        var i = 0
        for op in ops {
            switch op {
            case UInt8(ascii: "M"): path.move(to: point(i)); i += 1
            case UInt8(ascii: "L"): path.addLine(to: point(i)); i += 1
            case UInt8(ascii: "C"): path.addCurve(to: point(i + 2), control1: point(i), control2: point(i + 1)); i += 3
            default: path.closeSubpath()
            }
        }
        return path
    }

    /// Transform that maps the canvas onto `rect`, scaled to fit and centred.
    func fitting(_ rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width, rect.height) / canvas
        return CGAffineTransform(translationX: rect.midX - canvas * scale / 2, y: rect.midY - canvas * scale / 2)
            .scaledBy(x: scale, y: scale)
    }

    /// Index of the keyframe interval holding `value` (clamped) and the fraction inside it.
    static func segment(_ value: CGFloat, in stops: [CGFloat]) -> (Int, CGFloat) {
        guard stops.count > 1, let first = stops.first, let last = stops.last else { return (0, 0) }
        let v = min(max(value, first), last)
        var index = 0
        while index < stops.count - 2 && v > stops[index + 1] { index += 1 }
        let span = stops[index + 1] - stops[index]
        return (index, span > 0 ? (v - stops[index]) / span : 0)
    }
}

/// The logo mark (outline and pill eyes, even-odd) as a SwiftUI shape whose forward ear pose animates.
/// `clap` 0 is the logo, 1 the ear fully in. Prefer `BunnyView` for anything that should feel alive.
struct TabbitMarkShape: Shape {
    var rig: TabbitMarkRig = .badge
    var clap: CGFloat

    var animatableData: CGFloat {
        get { clap }
        set { clap = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let transform = rig.fitting(rect)
        var path = Path(rig.outline(rightEar: clap, leftEar: 0, transform: transform))
        for eye in rig.eyes {
            path.addPath(Path(roundedRect: eye, cornerRadius: eye.width / 2).applying(transform))
        }
        return path
    }
}

/// The ear clap: a quick snap in, then a springy return. One curve, used by every bunny and the menu bar.
enum EarClap {
    static let snapDuration: Double = 0.08
    static let settleDuration: Double = 0.45
    static var totalDuration: Double { snapDuration + settleDuration }
    private static let springFrequency = 2 * Double.pi / 0.3
    private static let springDamping = 0.42

    /// Ear pose `time` seconds into a clap: 0 → 1 (ease-out), then a damped spring back to 0.
    static func value(at time: Double) -> CGFloat {
        if time <= 0 { return 0 }
        if time < snapDuration {
            let t = time / snapDuration
            return CGFloat(1 - pow(1 - t, 3))
        }
        let t = time - snapDuration
        if t >= settleDuration { return 0 }
        let decay = exp(-springDamping * springFrequency * t)
        let damped = springFrequency * sqrt(1 - springDamping * springDamping)
        return CGFloat(decay * cos(damped * t))
    }
}

/// Tells every visible bunny (and the menu bar icon) what just happened: a suggestion was accepted (they clap
/// their ears) or an accept was taken back (they wince "oops").
@MainActor
@Observable
final class MascotClap {
    static let shared = MascotClap()

    /// Goes up by one per clap; views animate when it changes.
    private(set) var count = 0
    /// Goes up by one per undo; views wince when it changes.
    private(set) var oopsCount = 0

    /// A suggestion was accepted: every bunny claps.
    func clap() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        count &+= 1
        MenuBarClapAnimator.shared.sync(with: count)
    }

    /// An accept was taken back with the undo key: every bunny winces (ears back, > < eyes).
    func oops() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        oopsCount &+= 1
        MenuBarClapAnimator.shared.play(.wince)
    }
}

/// The orange bunny badge that claps its ears on every accepted suggestion (and blinks now and then).
/// A thin wrapper of `BunnyView` in its cheap `.calm` motion, for always-on places like the overlay. Its eyes are
/// painted white, so it is the same bunny on light and dark fields and windows.
struct ClappingMascot: View {
    var size: CGFloat
    var color: Color = BunnyStyle.brandOrange
    var rig: TabbitMarkRig = .badge

    var body: some View {
        BunnyView(mood: .idle, size: size, style: .painted(color, eyes: .white), motion: .calm, rig: rig)
    }
}

/// Menu bar icon frames: the template mark drawn at the status item's size for a pose.
/// Poses are quantised and cached, so a clap or a fall asleep reuses a handful of images.
@MainActor
enum MenuBarMarkImages {
    private static var cache: [BunnyPose.CacheKey: NSImage] = [:]

    /// The icon with the forward ear at `clap` and the eyes `sleep` closed (0 awake, 1 asleep, ears down).
    static func image(clap: CGFloat, sleep: CGFloat = 0, pointSize: CGFloat) -> NSImage {
        image(pose: MenuBarClapAnimator.pose(clap: clap, sleep: sleep), pointSize: pointSize)
    }

    /// The icon showing a mood's signature pose (e.g. `.sleepy` while paused).
    static func image(mood: BunnyMood, pointSize: CGFloat) -> NSImage {
        var pose = mood.signaturePose
        pose.lift = 0
        pose.stretch = 0
        pose.scale = 1
        return image(pose: pose, pointSize: pointSize)
    }

    /// The icon for any pose, as a template image (macOS tints it for light and dark menu bars).
    static func image(pose: BunnyPose, pointSize: CGFloat) -> NSImage {
        let key = pose.cacheKey(size: pointSize)
        if let cached = cache[key] { return cached }
        let image = BunnyRenderer.image(pose: key.pose, size: pointSize, style: .template, rig: .menuBar)
        image.isTemplate = true
        image.accessibilityDescription = Brand.name
        if cache.count > 256 { cache.removeAll() }
        cache[key] = image
        return image
    }
}

/// Drives the menu bar icon: claps, the undo wince and falling asleep while suggestions are off or paused, or the
/// model is asleep.
/// MenuBarExtra labels only take images, so the curves are stepped by a short timer (only while something
/// moves) and the label swaps cached frames: `MenuBarMarkImages.image(pose: animator.current, pointSize: 18)`.
@MainActor
@Observable
final class MenuBarClapAnimator {
    static let shared = MenuBarClapAnimator()

    /// The whole icon pose right now: awake or asleep, plus any running clap or wince.
    private(set) var current: BunnyPose = .rest
    /// Forward ear pose of the running clap (0 at rest). `current` has the full pose.
    private(set) var pose: CGFloat = 0
    /// How asleep the icon looks: 0 awake, 1 eyes closed and ears down.
    private(set) var sleep: CGFloat = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var gestures: [(gesture: BunnyGesture, start: Date)] = []
    @ObservationIgnored private var lastCount = 0
    @ObservationIgnored private var sleepTarget: CGFloat = 0
    @ObservationIgnored private var sleepFrom: CGFloat = 0
    @ObservationIgnored private var sleepStart: Date = .distantPast
    @ObservationIgnored private var preferences: Preferences?
    @ObservationIgnored private var isModelAsleep: @MainActor () -> Bool = { false }
    @ObservationIgnored private var resumeTimer: Timer?
    /// How many times the `isAwake` observation was registered (tests check it never stacks up).
    @ObservationIgnored private(set) var observationRegistrations = 0
    private static let sleepDuration: Double = 0.45

    /// The menu bar pose for a clap value and a sleep amount.
    nonisolated static func pose(clap: CGFloat, sleep: CGFloat) -> BunnyPose {
        var delta = BunnyDelta()
        delta.clap = clap
        return pose(sleep: sleep, delta: delta)
    }

    /// The menu bar pose for a sleep amount with gesture offsets on top. Hops and squash are left out: the icon
    /// has no room to jump.
    nonisolated static func pose(sleep: CGFloat, delta: BunnyDelta) -> BunnyPose {
        let s = min(max(sleep, 0), 1)
        var base = BunnyPose.rest
        base.eyeOpen = 1 - s
        base.droop = s
        var pose = base.applying(delta)
        pose.lift = 0
        pose.stretch = 0
        return pose
    }

    /// Starts a clap when `MascotClap` counted a new one.
    func sync(with count: Int) {
        guard count != lastCount else { return }
        lastCount = count
        play(.clap)
    }

    /// Plays a one-shot gesture on the icon (`.clap`, `.wince`, `.twitch`, …).
    func play(_ gesture: BunnyGesture) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let now = Date()
        gestures.removeAll { $0.gesture == gesture || now.timeIntervalSince($0.start) >= $0.gesture.duration }
        gestures.append((gesture, now))
        startTimer()
    }

    /// Closes the icon's eyes and lowers its ears, or the other way round.
    func setSleeping(_ sleeping: Bool) {
        let target: CGFloat = sleeping ? 1 : 0
        guard target != sleepTarget else { return }
        sleepTarget = target
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            sleep = target
            sleepFrom = target
            current = Self.pose(sleep: sleep, delta: BunnyDelta())
            return
        }
        sleepFrom = sleep
        sleepStart = Date()
        startTimer()
    }

    /// Keeps the icon asleep exactly while `preferences.isActive` is false or the model is asleep, including waking up
    /// by itself when a timed pause runs out. Call once at launch. `isModelAsleep` must read observable state.
    func follow(_ preferences: Preferences, isModelAsleep: @escaping @MainActor () -> Bool = { false }) {
        self.preferences = preferences
        self.isModelAsleep = isModelAsleep
        observe()
    }

    /// Suggestions can come right now: they are on, and the model is in memory.
    private var isAwake: Bool {
        // Both are read every time, so a change of either is observed.
        let isActive = preferences?.isActive ?? true, isModelAsleep = isModelAsleep()
        return isActive && !isModelAsleep
    }

    /// Registers one observation of `isAwake`; its change handler re-registers it (observation fires once).
    /// Only this method registers, so timers that re-check the state never stack up extra registrations.
    private func observe() {
        guard preferences != nil else { return }
        observationRegistrations += 1
        let awake = withObservationTracking {
            isAwake
        } onChange: {
            Task { @MainActor [weak self] in self?.observe() }
        }
        apply(awake)
    }

    /// Sleeps or wakes the icon, and schedules a re-check for when a timed pause runs out (the clock passing
    /// `pausedUntil` changes `isActive` without any observable write).
    private func apply(_ awake: Bool) {
        setSleeping(!awake)
        resumeTimer?.invalidate()
        resumeTimer = nil
        if let until = preferences?.pausedUntil, until > Date() {
            let timer = Timer(fire: until.addingTimeInterval(0.05), interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.apply(self.isAwake)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            resumeTimer = timer
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func tick() {
        let now = Date()
        gestures.removeAll { now.timeIntervalSince($0.start) >= $0.gesture.duration }
        var delta = BunnyDelta()
        for running in gestures {
            delta.add(BunnyDelta.of(running.gesture, at: now.timeIntervalSince(running.start)))
        }

        let sleepProgress = min(max(now.timeIntervalSince(sleepStart) / Self.sleepDuration, 0), 1)
        let eased = CGFloat(sleepProgress < 0.5 ? 2 * sleepProgress * sleepProgress
                                                 : 1 - pow(-2 * sleepProgress + 2, 2) / 2)
        let newSleep = sleepFrom + (sleepTarget - sleepFrom) * eased
        if newSleep != sleep { sleep = newSleep }
        let newClap = delta.clap
        if newClap != pose { pose = newClap }
        let newPose = Self.pose(sleep: newSleep, delta: delta)
        if newPose != current { current = newPose }

        if gestures.isEmpty && sleepProgress >= 1 {
            timer?.invalidate()
            timer = nil
        }
    }
}
