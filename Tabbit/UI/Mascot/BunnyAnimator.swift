import CoreGraphics
import Foundation

/// The bunny's brain: springs the held pose toward the current mood, layers one-shot gestures on top and
/// runs the idle loops (breathing, blinks, twitches, the thinking sway). Pure logic on an explicit clock, so
/// it is cheap, frame-rate independent and testable; `BunnyView` asks it for a pose every frame.
/// Not thread-safe: use it from one thread (the main thread in the app).
final class BunnyAnimator {
    /// Breathing, ear twitches, the thinking sway and the excited bounce loop.
    var breathes: Bool
    /// Random blinks every few seconds.
    var blinks: Bool
    /// The mood the bunny is in (or springing to).
    private(set) var mood: BunnyMood = .idle

    private var channels = Channels(BunnyMood.idle.heldPose)
    private var lastTime: TimeInterval?
    private var actions: [(gesture: BunnyGesture, start: TimeInterval)] = []
    private var breathPhase: Double = 0
    private var swayPhase: Double = 0
    private var nextBlink: TimeInterval = 0
    private var nextTwitch: TimeInterval = 0
    private var nextLoop: TimeInterval = 0
    private var random: BunnyRandom

    init(mood: BunnyMood = .idle, breathes: Bool = true, blinks: Bool = true, seed: UInt64 = .random(in: 0...UInt64.max)) {
        self.mood = mood
        self.breathes = breathes
        self.blinks = blinks
        self.random = BunnyRandom(seed: seed)
        channels = Channels(mood.heldPose)
    }

    // MARK: Input

    /// Switches mood at `time`. The held pose springs over; the entrance plays when the kind of mood changes
    /// (or always, with `replay`). Running gestures finish on their own, so nothing jumps.
    func set(mood newMood: BunnyMood, at time: TimeInterval, replay: Bool = false) {
        advance(to: time)
        let changed = !newMood.isSameKind(as: mood)
        mood = newMood
        channels.markMoved()
        if changed || replay {
            for step in newMood.entrance { play(step.gesture, at: time + step.delay) }
            nextLoop = time + 2.6
        }
    }

    /// Plays a one-shot gesture starting at `time`.
    func play(_ gesture: BunnyGesture, at time: TimeInterval) {
        if lastTime == nil { advance(to: time) }
        actions.append((gesture, time))
    }

    // MARK: Output

    /// The pose at `time` (seconds on any monotonic clock). Advances the simulation; calling it again with
    /// the same time is free and returns the same pose.
    func pose(at time: TimeInterval) -> BunnyPose {
        advance(to: time)
        return compose(at: lastTime ?? time)
    }

    /// True while something is still moving at `time` (a gesture, a spring, a breathing loop).
    func isBusy(at time: TimeInterval) -> Bool {
        if breathes { return true }
        if actions.contains(where: { time < $0.start + $0.gesture.duration }) { return true }
        return !channels.isSettled
    }

    /// When the next blink is due (only with `blinks`), so a paused view knows when to wake up.
    var nextBlinkTime: TimeInterval? { blinks ? nextBlink : nil }

    // MARK: Simulation

    private func advance(to time: TimeInterval) {
        guard let last = lastTime else {
            lastTime = time
            channels = Channels(mood.heldPose)
            scheduleBlink(from: time)
            nextTwitch = time + random.next(in: 7...14)
            return
        }
        let dt = time - last
        guard dt > 0 else { return }
        lastTime = time

        // Springs: semi-implicit Euler in small substeps. After a long gap (the view was paused or hidden)
        // every spring has long settled, so jump straight to the target.
        let target = Channels(mood.heldPose, breath: breathAmplitude, sway: mood == .thinking && breathes ? 1.6 : 0)
        if dt > 3 {
            channels = target
        } else {
            var remaining = dt
            while remaining > 0 {
                let h = min(remaining, 1.0 / 240)
                channels.step(toward: target, dt: h)
                remaining -= h
            }
        }

        if breathes {
            breathPhase = (breathPhase + dt * 2 * .pi / breathPeriod).truncatingRemainder(dividingBy: 2 * .pi)
            swayPhase = (swayPhase + dt * 2 * .pi / 2.6).truncatingRemainder(dividingBy: 2 * .pi)
        }

        if blinks, time >= nextBlink {
            if mood != .sleepy {
                play(.blink, at: time)
                if random.next(in: 0...1) < 0.18 { actions.append((.blink, time + 0.24)) }
            }
            scheduleBlink(from: time)
        }
        if breathes, time >= nextTwitch {
            switch mood {
            case .idle, .happy, .curious, .hello:
                actions.append((random.next(in: 0...1) < 0.65 ? .twitch : .twitchLeft, time))
            default:
                break
            }
            nextTwitch = time + random.next(in: 7...14)
        }
        if breathes, mood == .excited, time >= nextLoop {
            actions.append((.bounce, time))
            nextLoop = time + random.next(in: 2.4...3.2)
        }
        if breathes, mood == .munching, time >= nextLoop {
            // a quick ear twitch and a small chew-bounce, about every 2.5 s
            actions.append((.twitch, time))
            actions.append((.bounce, time + 0.12))
            nextLoop = time + random.next(in: 2.3...2.7)
        }
        actions.removeAll { time >= $0.start + $0.gesture.duration }
    }

    private func scheduleBlink(from time: TimeInterval) {
        nextBlink = time + (mood == .thinking ? random.next(in: 4...7) : random.next(in: 3...6))
    }

    private var breathPeriod: Double { mood == .sleepy ? 4.6 : (mood == .excited ? 2.4 : 3.4) }
    private var breathAmplitude: CGFloat {
        guard breathes else { return 0 }
        switch mood {
        case .sleepy: return 0.026
        case .excited: return 0.02
        default: return 0.015
        }
    }

    private func compose(at time: TimeInterval) -> BunnyPose {
        var p = channels.pose
        let breath = channels.breath * CGFloat(sin(breathPhase))
        p.scale *= 1 + breath
        p.stretch += breath * 0.4
        if mood == .sleepy { p.rightEar -= breath * 2 }
        let sway = channels.sway
        p.rightEar += sway * 0.2 * CGFloat(sin(swayPhase))
        p.leftEar += sway * 0.14 * CGFloat(sin(swayPhase + 1.3))

        var delta = BunnyDelta()
        for action in actions {
            let s = time - action.start
            guard s >= 0, s < action.gesture.duration else { continue }
            delta.add(BunnyDelta.of(action.gesture, at: s))
        }
        return p.applying(delta)
    }
}

extension BunnyPose {
    /// This pose with a gesture's offsets layered on top. A positive clap pulls the forward ear toward the
    /// clap pose from wherever it is (so a clap from a relaxed ear still reaches 15°); a negative one pushes it back.
    func applying(_ delta: BunnyDelta) -> BunnyPose {
        var p = self
        p.rightEar += delta.rightEar
        if delta.clap > 0 {
            p.rightEar += delta.clap * (1 - min(p.rightEar, 1))
        } else {
            p.rightEar += delta.clap * 0.5
        }
        p.leftEar += delta.leftEar
        p.eyeOpen *= 1 - min(max(delta.close, 0), 1)
        p.smile = max(p.smile, min(delta.smile, 1))
        p.wince = max(p.wince, min(delta.wince, 1))
        p.lookX += delta.lookX
        p.lookY += delta.lookY
        p.tilt += delta.tilt
        p.lift += delta.lift
        p.stretch += delta.stretch
        return p
    }
}

/// What a gesture adds to the held pose at one instant.
struct BunnyDelta {
    var rightEar: CGFloat = 0
    /// Pull of the forward ear toward the clap pose (0...1), or back past rest when negative.
    var clap: CGFloat = 0
    var leftEar: CGFloat = 0
    /// How closed the eyes are pushed (0 open ... 1 closed).
    var close: CGFloat = 0
    var smile: CGFloat = 0
    var wince: CGFloat = 0
    var lookX: CGFloat = 0
    var lookY: CGFloat = 0
    var tilt: CGFloat = 0
    var lift: CGFloat = 0
    var stretch: CGFloat = 0

    mutating func add(_ d: BunnyDelta) {
        rightEar += d.rightEar
        clap += d.clap
        leftEar += d.leftEar
        close = 1 - (1 - close) * (1 - d.close)
        smile = max(smile, d.smile)
        wince = max(wince, d.wince)
        lookX += d.lookX
        lookY += d.lookY
        tilt += d.tilt
        lift += d.lift
        stretch += d.stretch
    }

    /// Gesture curves; `s` is seconds since the gesture started. Every curve starts and ends at zero.
    static func of(_ gesture: BunnyGesture, at s: Double) -> BunnyDelta {
        var d = BunnyDelta()
        let t = CGFloat(s)
        switch gesture {
        case .clap:
            d.clap = EarClap.value(at: s)
        case .blink:
            d.close = s < 0.06 ? easeOut(t / 0.06) : 1 - easeInOut((t - 0.06) / 0.11)
        case .smile:
            let env = envelope(t, rise: 0.12, fall: 0.3, total: CGFloat(gesture.duration))
            d.close = env
            d.smile = env
        case .hop:
            // anticipation squash, flight with stretch and trailing ears, landing squash
            if t < 0.08 {
                d.stretch = -0.08 * sinPi(t / 0.08 / 2)
            } else if t < 0.4 {
                let f = (t - 0.08) / 0.32
                d.lift = 0.085 * sinPi(f)
                d.stretch = -0.08 * (1 - min(f / 0.25, 1)) + 0.06 * sinPi(f)
                d.rightEar = -0.35 * sinPi(f)
                d.leftEar = 0.35 * sinPi(f)
            } else {
                let f = (t - 0.4) / 0.22
                d.stretch = -0.09 * sinPi(min(f, 1)) * (1 - f * 0.3)
                d.clap = 0.25 * sinPi(min(f, 1))
            }
        case .bounce:
            let f = t / CGFloat(gesture.duration)
            d.stretch = -0.05 * sinPi(min(f * 2, 1)) + 0.03 * sinPi(max(f * 2 - 1, 0))
            d.lift = 0.02 * sinPi(max(f * 2 - 1, 0))
        case .wave:
            let f = t / CGFloat(gesture.duration)
            let wave = sinPi(f * 2)
            d.clap = 0.85 * wave * wave
            d.tilt = 1.5 * sinPi(f)
        case .wince:
            let env = envelope(t, rise: 0.06, fall: 0.22, total: CGFloat(gesture.duration))
            d.close = env
            d.wince = env
            let back = envelope(t, rise: 0.07, fall: 0.45, total: CGFloat(gesture.duration))
            d.clap = -0.6 * back
            d.leftEar = 0.6 * back
            d.tilt = 3.5 * CGFloat(sin(s * 2 * .pi / 0.16) * exp(-s * 5.5))
            d.stretch = -0.04 * back
        case .twitch:
            d.clap = 0.3 * CGFloat(sin(s * 2 * .pi / 0.19) * exp(-s * 9))
        case .twitchLeft:
            d.leftEar = 0.35 * CGFloat(sin(s * 2 * .pi / 0.19) * exp(-s * 9))
        }
        return d
    }

    private static func sinPi(_ x: CGFloat) -> CGFloat { CGFloat(sin(Double(x) * .pi)) }
    private static func easeOut(_ x: CGFloat) -> CGFloat { let c = min(max(x, 0), 1); return 1 - (1 - c) * (1 - c) }
    private static func easeInOut(_ x: CGFloat) -> CGFloat {
        let c = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }

    /// 0 → 1 over `rise`, hold, 1 → 0 over the last `fall` seconds of `total`.
    private static func envelope(_ t: CGFloat, rise: CGFloat, fall: CGFloat, total: CGFloat) -> CGFloat {
        if t < rise { return easeOut(t / rise) }
        if t > total - fall { return 1 - easeInOut((t - (total - fall)) / fall) }
        return 1
    }
}

/// The sprung channels of the held pose (plus the breathing and sway amplitudes, so loops fade in and out).
private struct Channels {
    // rightEar, leftEar, eyeOpen, smile, wince, lookX, lookY, tilt, lift, stretch, scale, squint | breath, sway
    var x: [CGFloat]
    var v: [CGFloat]
    /// How many channels are pose channels; the rest are loop amplitudes.
    private static let poseCount = 12
    /// Spring response (s) and damping ratio per channel: eyes are quick, the body a touch bouncy.
    private static let response: [Double] = [0.34, 0.4, 0.16, 0.2, 0.16, 0.22, 0.22, 0.5, 0.35, 0.35, 0.45, 0.2, 0.8, 0.9]
    private static let damping: [Double] = [0.62, 0.62, 0.9, 0.9, 0.9, 0.78, 0.78, 0.6, 0.7, 0.6, 0.75, 0.9, 1, 1]

    init(_ pose: BunnyPose, breath: CGFloat = 0, sway: CGFloat = 0) {
        x = [pose.rightEar, pose.leftEar, pose.eyeOpen, pose.smile, pose.wince, pose.lookX, pose.lookY, pose.tilt,
             pose.lift, pose.stretch, pose.scale, pose.squint, breath, sway]
        v = Array(repeating: 0, count: x.count)
    }

    var pose: BunnyPose {
        var p = BunnyPose()
        p.rightEar = x[0]; p.leftEar = x[1]; p.eyeOpen = min(max(x[2], 0), 1); p.smile = min(max(x[3], 0), 1)
        p.wince = min(max(x[4], 0), 1); p.lookX = x[5]; p.lookY = x[6]; p.tilt = x[7]; p.lift = x[8]
        p.stretch = x[9]; p.scale = x[10]; p.squint = min(max(x[11], 0), 1)
        return p
    }

    var breath: CGFloat { x[Self.poseCount] }
    var sway: CGFloat { x[Self.poseCount + 1] }

    var isSettled: Bool {
        // the loop amplitudes do not count: with breathing off they rest at 0
        (0..<Self.poseCount).allSatisfy { abs(v[$0]) < 1e-3 } && lastTargetDistance < 1e-3
    }
    private var lastTargetDistance: CGFloat = 0

    /// The target changed: not settled until the next step says so.
    mutating func markMoved() { lastTargetDistance = 1 }

    mutating func step(toward target: Channels, dt: Double) {
        var distance: CGFloat = 0
        for i in x.indices {
            let omega = 2 * Double.pi / Self.response[i]
            let a = omega * omega * Double(target.x[i] - x[i]) - 2 * Self.damping[i] * omega * Double(v[i])
            v[i] += CGFloat(a * dt)
            x[i] += v[i] * CGFloat(dt)
            if i < Self.poseCount { distance = max(distance, abs(target.x[i] - x[i])) }
        }
        lastTargetDistance = distance
    }
}

/// A tiny seeded random generator, so tests are deterministic.
private struct BunnyRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }
}
