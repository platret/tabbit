import AppKit
import SwiftUI

/// The living Tabbit bunny: the logo mark with moods, blinks, ear moves and springy transitions.
/// At rest it is exactly the logo. It claps on every accepted suggestion (`MascotClap`).
///
/// ```swift
/// BunnyView(mood: .hello, size: 96)                                  // waves once, then idles
/// BunnyView(mood: .curious(.left), size: 64, style: .white)          // looks left
/// BunnyView(mood: .idle, size: 64, cue: BunnyCue(.hop, id: hops))    // hop whenever `hops` changes
/// ```
///
/// Layout is `size` × `size` (the logo's square canvas); hops and tilts may draw a little outside it.
/// Reduce Motion shows each mood's still signature pose instead of animating.
struct BunnyView: View {
    var mood: BunnyMood = .idle
    /// Side of the square, in points (the same box `ClappingMascot` used).
    var size: CGFloat
    var style: BunnyStyle = .orange
    var motion: BunnyMotion = .lively
    /// Change the cue (a new `id`) to play a gesture without changing the mood.
    var cue: BunnyCue?
    /// Clap along with every accepted suggestion and wince with every undo (`MascotClap`).
    var reactsToClaps = true
    var rig: TabbitMarkRig = .badge

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if motion == .still || reduceMotion {
                BunnyPoseView(pose: mood.signaturePose, size: size, style: style, rig: rig)
            } else {
                LiveBunny(mood: mood, size: size, style: style, motion: motion, cue: cue,
                          reactsToClaps: reactsToClaps, rig: rig)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}

/// A bunny frozen in one pose (no animation). Handy for stills and galleries.
struct BunnyPoseView: View {
    var pose: BunnyPose
    var size: CGFloat
    var style: BunnyStyle = .orange
    var rig: TabbitMarkRig = .badge

    var body: some View {
        BunnyCanvas(pose: pose, size: size, style: style, rig: rig)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The drawing: a canvas larger than the layout box so hops, tilts and breathing are never clipped.
private struct BunnyCanvas: View {
    static let overflow: CGFloat = 1.4

    var pose: BunnyPose
    var size: CGFloat
    var style: BunnyStyle
    var rig: TabbitMarkRig

    var body: some View {
        let side = size * Self.overflow
        Canvas(rendersAsynchronously: false) { context, canvasSize in
            let rect = CGRect(x: (canvasSize.width - size) / 2, y: (canvasSize.height - size) / 2, width: size, height: size)
            BunnyRenderer.draw(pose, rig: rig, style: style, in: rect, context: &context)
        }
        .frame(width: side, height: side)
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

/// The animated bunny. Lively bunnies draw every frame; calm ones pause the timeline whenever nothing moves
/// and wake for changes, claps, cues and blinks. Either kind stops drawing while its window is off screen
/// (closed, ordered out, minimised or fully covered): a hidden `TimelineView(.animation)` keeps ticking otherwise.
private struct LiveBunny: View {
    var mood: BunnyMood
    var size: CGFloat
    var style: BunnyStyle
    var motion: BunnyMotion
    var cue: BunnyCue?
    var reactsToClaps: Bool
    var rig: TabbitMarkRig

    @State private var animator: BunnyAnimator
    @State private var running = true
    @State private var onScreen = true
    @State private var wake = 0
    private let clap = MascotClap.shared

    init(mood: BunnyMood, size: CGFloat, style: BunnyStyle, motion: BunnyMotion, cue: BunnyCue?,
         reactsToClaps: Bool, rig: TabbitMarkRig) {
        self.mood = mood
        self.size = size
        self.style = style
        self.motion = motion
        self.cue = cue
        self.reactsToClaps = reactsToClaps
        self.rig = rig
        _animator = State(initialValue: BunnyAnimator(mood: mood, breathes: motion == .lively, blinks: true))
    }

    private static var now: TimeInterval { Date().timeIntervalSinceReferenceDate }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !running || !onScreen)) { timeline in
            BunnyCanvas(pose: animator.pose(at: timeline.date.timeIntervalSinceReferenceDate),
                        size: size, style: style, rig: rig)
        }
        .background(WindowVisibilityReader { visible in
            if visible != onScreen { onScreen = visible }
        })
        .onAppear {
            animator.breathes = motion == .lively
            animator.set(mood: mood, at: Self.now, replay: true)
            nudge()
        }
        .onChange(of: mood) { _, newMood in
            animator.set(mood: newMood, at: Self.now)
            nudge()
        }
        .onChange(of: motion) { _, newMotion in
            animator.breathes = newMotion == .lively
            nudge()
        }
        .onChange(of: cue) { _, newCue in
            guard let newCue, onScreen else { return }
            animator.play(newCue.gesture, at: Self.now)
            nudge()
        }
        .onChange(of: clap.count) { _, _ in
            // Nobody sees a clap off screen: skip it rather than wake a hidden window.
            guard reactsToClaps, onScreen else { return }
            animator.play(.clap, at: Self.now)
            nudge()
        }
        .onChange(of: clap.oopsCount) { _, _ in
            guard reactsToClaps, onScreen else { return }
            animator.play(.wince, at: Self.now)
            nudge()
        }
        .onChange(of: onScreen) { _, visible in
            if visible { nudge() }
        }
        .task(id: wake) {
            guard onScreen else {
                running = false
                return
            }
            guard motion == .calm else {
                running = true
                return
            }
            // Calm: run frames while busy, then sleep until the next blink (or the next poke).
            while !Task.isCancelled, onScreen {
                let now = Self.now
                // Advance on our own clock, so blinks get scheduled and started even when no frame is drawn.
                _ = animator.pose(at: now)
                if animator.isBusy(at: now) {
                    if !running { running = true }
                    try? await Task.sleep(nanoseconds: 120_000_000)
                } else if let blink = animator.nextBlinkTime, blink > now {
                    if running { running = false }
                    try? await Task.sleep(nanoseconds: UInt64(min(blink - now, 10) * 1_000_000_000))
                } else {
                    // a blink is due: draw a few frames so it plays
                    if !running { running = true }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
            if !onScreen { running = false }
        }
    }

    private func nudge() {
        running = true
        wake &+= 1
    }
}

/// Reports whether the hosting window is actually on screen: in a window, visible and not fully covered
/// (`occlusionState`). Updates on move to or from a window, occlusion changes (order out, minimise, cover,
/// space switch) and close.
struct WindowVisibilityReader: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: ProbeView, coordinator: ()) {
        view.stopObserving()
    }

    final class ProbeView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var lastReported: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            if let window {
                let center = NotificationCenter.default
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
                             NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                    observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                        let closing = note.name == NSWindow.willCloseNotification
                        MainActor.assumeIsolated { self?.report(closing: closing) }
                    })
                }
            }
            report()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func stopObserving() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }

        private func report(closing: Bool = false) {
            let visible = !closing && window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
            guard visible != lastReported else { return }
            lastReported = visible
            // Report after this layout pass: state changes during view updates are not allowed.
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

// MARK: - Previews

/// Every mood, live and still, in the three styles. Click a bunny to replay its entrance.
struct BunnyGallery: View {
    @State private var replay: [String: Int] = [:]
    @State private var gestureCue: BunnyCue?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                ForEach(BunnyMood.allCases, id: \.name) { mood in
                    VStack(spacing: 8) {
                        BunnyView(mood: mood, size: 72, cue: replay[mood.name].map { BunnyCue(gesture(for: mood), id: $0) })
                            .onTapGesture { replay[mood.name, default: 0] += 1 }
                        BunnyView(mood: mood, size: 40, motion: .still)
                        Text(mood.name).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: 84)
                }
            }
            HStack(spacing: 18) {
                ForEach(BunnyMood.allCases, id: \.name) { mood in
                    BunnyView(mood: mood, size: 56, style: .white)
                        .frame(width: 84, height: 72)
                        .background(BunnyStyle.brandOrange, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            HStack(spacing: 18) {
                ForEach(BunnyMood.allCases, id: \.name) { mood in
                    Image(nsImage: MenuBarMarkImages.image(mood: mood, pointSize: 18))
                        .frame(width: 84)
                }
            }
            HStack {
                ClappingMascot(size: 32)
                Button("Clap") { MascotClap.shared.clap() }
                Button("Oops") { MascotClap.shared.oops() }
                ForEach(BunnyGesture.allCases, id: \.self) { gesture in
                    Button(gesture.rawValue) { gestureCue = BunnyCue(gesture, id: (gestureCue?.id ?? 0) + 1) }
                }
                BunnyView(mood: .idle, size: 40, cue: gestureCue)
            }
        }
        .padding(24)
    }

    private func gesture(for mood: BunnyMood) -> BunnyGesture {
        mood.entrance.first?.gesture ?? .blink
    }
}

#Preview("Bunny moods") {
    BunnyGallery()
}

#Preview("Mood switcher") {
    struct Switcher: View {
        @State private var mood: BunnyMood = .idle
        var body: some View {
            VStack(spacing: 20) {
                BunnyView(mood: mood, size: 140)
                Picker("Mood", selection: $mood) {
                    ForEach(BunnyMood.allCases, id: \.self) { Text($0.name).tag($0) }
                    Text("curious ←").tag(BunnyMood.curious(.left))
                    Text("curious ↑").tag(BunnyMood.curious(.upLeft))
                }
                .pickerStyle(.segmented)
            }
            .padding(30)
        }
    }
    return Switcher()
}
