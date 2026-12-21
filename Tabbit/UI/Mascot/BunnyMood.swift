import CoreGraphics
import SwiftUI

/// Where the bunny looks: x and y in −1...1 (y down, so `up` is y = −1). Eyes move inside the head.
struct BunnyGaze: Hashable, Sendable {
    var x: CGFloat
    var y: CGFloat

    init(x: CGFloat, y: CGFloat) {
        self.x = min(max(x, -1), 1)
        self.y = min(max(y, -1), 1)
    }

    static let center = BunnyGaze(x: 0, y: 0)
    static let left = BunnyGaze(x: -1, y: 0)
    static let right = BunnyGaze(x: 1, y: 0)
    static let up = BunnyGaze(x: 0, y: -1)
    static let down = BunnyGaze(x: 0, y: 1)
    static let upLeft = BunnyGaze(x: -0.75, y: -0.75)
    static let upRight = BunnyGaze(x: 0.75, y: -0.75)
    static let downLeft = BunnyGaze(x: -0.75, y: 0.75)
    static let downRight = BunnyGaze(x: 0.75, y: 0.75)
}

/// What the bunny feels. A mood has a held pose (sprung into, so changes are fluid), an entrance
/// (one-shot gestures played when the mood starts) and, while lively, a few idle loops.
enum BunnyMood: Hashable, Sendable {
    /// Gentle breathing, random blinks every 3–6 s, the occasional ear twitch.
    case idle
    /// Ear clap, eyes turn into happy arcs for a moment, a little bounce; then holds a pleased look toward
    /// `gaze` (e.g. up at the menu bar).
    case happy(BunnyGaze = .center)
    /// Two small hops with happy eyes, both ears perked. For successes.
    case excited
    /// Eyes look toward `gaze`, head tilts up to ±8°, forward ear perks.
    case curious(BunnyGaze = .right)
    /// Eyes look up, one squashed a little (a raised brow), ears sway slowly.
    case thinking
    /// Busy with something below it (a download): eyes down and to the right, an ear twitch and a little
    /// chew-bounce every 2.5 s.
    case munching
    /// Eyes closed lines, slow deep breathing, ears relaxed. For paused.
    case sleepy
    /// Quick ears-back and a > < squint, then a sheepish look down. For undo.
    case oops
    /// The forward ear waves twice. For greetings.
    case hello

    /// Every mood once (curious looking right), in gallery order.
    static let allCases: [BunnyMood] = [.idle, .happy(), .excited, .curious(), .thinking, .munching, .sleepy, .oops,
                                        .hello]

    /// A short lowercase name, e.g. for previews and accessibility.
    var name: String {
        switch self {
        case .idle: "idle"
        case .happy: "happy"
        case .excited: "excited"
        case .curious: "curious"
        case .thinking: "thinking"
        case .munching: "munching"
        case .sleepy: "sleepy"
        case .oops: "oops"
        case .hello: "hello"
        }
    }

    /// True when both are the same mood, ignoring the gaze (a new gaze does not replay the entrance).
    func isSameKind(as other: BunnyMood) -> Bool { name == other.name }

    /// The pose the bunny springs to and holds while in this mood.
    var heldPose: BunnyPose {
        var p = BunnyPose.rest
        switch self {
        case .idle:
            break
        case .happy(let gaze):
            p.rightEar = 0.12
            p.lookX = gaze.x
            p.lookY = gaze.y
            p.tilt = 5 * gaze.x
            if gaze != .center { p.rightEar = 0.35; p.leftEar = -0.2 }
        case .excited:
            p.rightEar = 0.55
            p.leftEar = -0.25
            p.scale = 1.02
        case .curious(let gaze):
            p.lookX = gaze.x
            p.lookY = gaze.y
            p.tilt = 8 * gaze.x
            p.rightEar = 0.3
            p.leftEar = -0.15
        case .thinking:
            p.lookX = 0.45
            p.lookY = -1
            p.tilt = -5
            p.rightEar = 0.15
            p.leftEar = 0.2
            p.squint = 0.3
        case .munching:
            p.lookX = 0.75
            p.lookY = 0.85
            p.tilt = 6
            p.rightEar = 0.2
            p.eyeOpen = 0.85
        case .sleepy:
            p.eyeOpen = 0
            p.lookY = 0.35
            p.rightEar = -0.4
            p.leftEar = 1
            p.tilt = 3
            p.scale = 0.985
        case .oops:
            p.rightEar = -0.25
            p.leftEar = 0.6
            p.lookX = -0.25
            p.lookY = 0.45
            p.eyeOpen = 0.85
        case .hello:
            p.rightEar = 0.1
        }
        return p
    }

    /// The single most telling pose, for still images (gallery, menu bar, reduced motion).
    var signaturePose: BunnyPose {
        var p = heldPose
        switch self {
        case .happy, .excited:
            p.eyeOpen = 0
            p.smile = 1
        case .oops:
            p.eyeOpen = 0
            p.wince = 1
            p.rightEar = -0.4
            p.leftEar = 1
            p.lookX = 0
            p.lookY = 0
        case .hello:
            // mid-wave: forward ear swung in, head tipped into the wave
            p.rightEar = 0.85
            p.tilt = 3
            p.eyeOpen = 0
            p.smile = 1
        case .munching:
            // caught mid-twitch
            p.rightEar = 0.55
            p.stretch = -0.03
        default:
            break
        }
        return p
    }

    /// Gestures played when the mood starts, with their delays in seconds.
    var entrance: [(gesture: BunnyGesture, delay: Double)] {
        switch self {
        case .idle, .thinking, .sleepy: []
        case .munching: [(.twitch, 0.1)]
        case .happy: [(.clap, 0), (.smile, 0), (.bounce, 0.02)]
        case .excited: [(.hop, 0), (.smile, 0), (.hop, 0.62)]
        case .curious: [(.blink, 0.05)]
        case .oops: [(.wince, 0)]
        case .hello: [(.wave, 0), (.smile, 0.1)]
        }
    }
}

/// One-shot moves that play on top of the mood's held pose and fade out on their own.
enum BunnyGesture: String, Hashable, Sendable, CaseIterable {
    /// The forward ear snaps toward the stem and springs back (the accept clap).
    case clap
    /// A small jump with squash and stretch; ears trail.
    case hop
    /// A soft squash-bounce in place.
    case bounce
    /// The forward ear waves twice.
    case wave
    /// Ears snap back, eyes squeeze to > <, head shakes.
    case wince
    /// A quick blink.
    case blink
    /// Eyes become happy ^ arcs for about a second.
    case smile
    /// A tiny flick of the forward ear.
    case twitch
    /// A tiny flick of the stem ear.
    case twitchLeft

    /// How long the gesture lasts, in seconds.
    var duration: Double {
        switch self {
        case .clap: EarClap.totalDuration
        case .hop: 0.62
        case .bounce: 0.5
        case .wave: 1.0
        case .wince: 0.8
        case .blink: 0.17
        case .smile: 1.25
        case .twitch, .twitchLeft: 0.38
        }
    }
}

/// Ask a `BunnyView` to play a gesture: give it a new `id` each time (e.g. a counter).
struct BunnyCue: Hashable, Sendable {
    var gesture: BunnyGesture
    var id: Int

    init(_ gesture: BunnyGesture, id: Int) {
        self.gesture = gesture
        self.id = id
    }
}

/// How much a `BunnyView` moves on its own.
enum BunnyMotion: Hashable, Sendable {
    /// Always alive: breathing, blinks, ear twitches, mood loops (60 fps while visible).
    case lively
    /// Still until something happens (mood change, clap, cue), plus an occasional blink. Cheap enough to
    /// leave on screen all day (the overlay badge).
    case calm
    /// Never animates: draws the mood's signature pose.
    case still
}

/// How the eyes are drawn.
enum BunnyEyeFill: Hashable, Sendable {
    /// Cut out of the mark, so whatever is behind shows through (on its own orange tile, or a template image).
    case cutout
    /// Painted in a colour, so the bunny looks the same on any background.
    case solid(Color)
}

/// How the mark is coloured.
enum BunnyStyle: Hashable, Sendable {
    /// Filled with a colour, eyes cut out (the orange badge by default).
    case badge(Color)
    /// Filled with a colour, eyes painted in another: the mark standing on its own on a window, which must not
    /// turn hollow-eyed on dark backgrounds.
    case painted(Color, eyes: Color)
    /// White, eyes cut out, for the bunny on its own orange tile.
    case white
    /// The current foreground style in SwiftUI; black in images, which are marked as templates.
    case template

    /// The logo orange, #F26419.
    static let brandOrange = Color(red: 0xF2 / 255, green: 0x64 / 255, blue: 0x19 / 255)
    /// The orange badge (eyes cut out).
    static let orange = BunnyStyle.badge(brandOrange)
    /// The orange bunny standing free on a window or a field: white eyes in light and dark appearance alike.
    static let standing = BunnyStyle.painted(brandOrange, eyes: .white)

    /// Cut-out or painted eyes.
    var eyeFill: BunnyEyeFill {
        if case let .painted(_, eyes) = self { return .solid(eyes) }
        return .cutout
    }

    /// Thickness of closed eyes (lines and arcs) as a fraction of an open eye's width.
    /// Templates are drawn tiny in the menu bar, so their lines are heavier.
    var closedEyeWeight: CGFloat { self == .template ? 0.75 : 0.56 }
}

/// Every animatable part of the bunny. `rest` is the logo exactly.
struct BunnyPose: Hashable, Sendable {
    /// Forward ear on the rig's u axis: 0 the logo (30°), 1 clapped / perked (15°), −0.4 relaxed (36°).
    var rightEar: CGFloat = 0
    /// Stem ear on the rig's t axis: 0 upright, 1 tilted 8° outward, −0.25 perked 2° inward.
    var leftEar: CGFloat = 0
    /// 1 the logo's pills, 0 closed lines.
    var eyeOpen: CGFloat = 1
    /// How much closed eyes bend into happy ^ arcs (0...1).
    var smile: CGFloat = 0
    /// How much closed eyes squeeze into > < (0...1).
    var wince: CGFloat = 0
    /// Gaze, −1...1 each (y down).
    var lookX: CGFloat = 0
    var lookY: CGFloat = 0
    /// Squashes the right eye only (0...1), for a raised-brow, one-eye-squinted look.
    var squint: CGFloat = 0
    /// Head tilt in degrees, clockwise positive, about the head centre.
    var tilt: CGFloat = 0
    /// Jump height as a fraction of the canvas, up positive.
    var lift: CGFloat = 0
    /// Squash (−) and stretch (+), anchored at the chin.
    var stretch: CGFloat = 0
    /// Overall scale, anchored at the chin (breathing).
    var scale: CGFloat = 1
    /// How far both ears hang down beside the head (`LopEars`): 0 up, 1 down. Above 0 it replaces `rightEar` and
    /// `leftEar`. Only the menu bar icon uses it, asleep.
    var droop: CGFloat = 0

    static let rest = BunnyPose()

    /// A pose rounded for image caches; `pose` is the rounded pose to draw.
    struct CacheKey: Hashable {
        let values: [Int]
        let pose: BunnyPose
        static func == (a: CacheKey, b: CacheKey) -> Bool { a.values == b.values }
        func hash(into hasher: inout Hasher) { hasher.combine(values) }
    }

    func cacheKey(size: CGFloat) -> CacheKey {
        func q(_ v: CGFloat, _ steps: CGFloat) -> Int { Int((v * steps).rounded()) }
        let values = [q(rightEar, 24), q(leftEar, 24), q(eyeOpen, 12), q(smile, 12), q(wince, 12), q(lookX, 8),
                      q(lookY, 8), q(tilt, 2), q(lift, 100), q(stretch, 100), q(scale, 100), q(size, 2), q(squint, 12),
                      q(droop, 24)]
        var pose = BunnyPose()
        pose.rightEar = CGFloat(values[0]) / 24
        pose.leftEar = CGFloat(values[1]) / 24
        pose.eyeOpen = CGFloat(values[2]) / 12
        pose.smile = CGFloat(values[3]) / 12
        pose.wince = CGFloat(values[4]) / 12
        pose.lookX = CGFloat(values[5]) / 8
        pose.lookY = CGFloat(values[6]) / 8
        pose.tilt = CGFloat(values[7]) / 2
        pose.lift = CGFloat(values[8]) / 100
        pose.stretch = CGFloat(values[9]) / 100
        pose.scale = CGFloat(values[10]) / 100
        pose.squint = CGFloat(values[12]) / 12
        pose.droop = CGFloat(values[13]) / 24
        return CacheKey(values: values, pose: pose)
    }
}
