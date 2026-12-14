import AppKit

/// The moments in the welcome tour that get a sound.
enum TourSoundEvent: CaseIterable {
    /// Moving on to the next step (Continue, Skip, a progress dot ahead). Very soft.
    case stepForward
    /// Accessibility or Input Monitoring just turned on.
    case permissionGranted
    /// A win in the practice field: a word or line taken, a typo fixed, a rewrite picked.
    case practiceSuccess
    /// The last step: all set.
    case finale

    /// A built-in macOS sound (in /System/Library/Sounds), so nothing ships with the app.
    var soundName: String {
        switch self {
        case .stepForward: return "Tink"
        case .permissionGranted: return "Glass"
        case .practiceSuccess: return "Pop"
        case .finale: return "Hero"
        }
    }

    /// Kept low: the tour should sound friendly, not loud.
    var volume: Float {
        switch self {
        case .stepForward: return 0.2
        case .permissionGranted: return 0.4
        case .practiceSuccess: return 0.32
        case .finale: return 0.45
        }
    }

    /// A bigger moment may cut a smaller one short; never the other way round.
    var priority: Int {
        switch self {
        case .stepForward: return 0
        case .practiceSuccess: return 1
        case .permissionGranted: return 2
        case .finale: return 3
        }
    }

    /// Roughly how long the sound rings. Until then a sound of the same or lower priority is skipped, so quick
    /// clicks or a fast typist never stack sounds into noise.
    var ringTime: TimeInterval {
        switch self {
        case .stepForward: return 0.25
        case .practiceSuccess: return 0.35
        case .permissionGranted: return 0.9
        case .finale: return 1.6
        }
    }
}

/// Decides whether a sound may play now: one sound at a time, and only a bigger moment interrupts.
struct TourSoundThrottle {
    private(set) var last: (event: TourSoundEvent, at: TimeInterval)?

    /// True when `event` should play at `now`; records it if so.
    mutating func admit(_ event: TourSoundEvent, at now: TimeInterval) -> Bool {
        if let last, now - last.at < last.event.ringTime, event.priority <= last.event.priority {
            return false
        }
        last = (event, now)
        return true
    }
}

/// Plays the tour's sounds through NSSound, quietly, when "Play sounds" is on.
@MainActor
final class TourSounds {
    static let shared = TourSounds()

    private let isEnabled: @MainActor () -> Bool
    private let now: () -> TimeInterval
    private let player: (TourSoundEvent) -> Void
    private var throttle = TourSoundThrottle()

    /// Tests pass their own switch, clock and player; the app plays system sounds when the preference is on.
    init(isEnabled: (@MainActor () -> Bool)? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         player: ((TourSoundEvent) -> Void)? = nil) {
        self.isEnabled = isEnabled ?? { Preferences.shared.playSounds }
        self.now = now
        self.player = player ?? SystemSoundPlayer().play
    }

    func play(_ event: TourSoundEvent) {
        guard isEnabled(), throttle.admit(event, at: now()) else { return }
        player(event)
    }
}

/// Plays the built-in sounds, stopping the one still ringing first so two never overlap.
@MainActor
private final class SystemSoundPlayer {
    private var sounds: [String: NSSound] = [:]
    private weak var current: NSSound?

    func play(_ event: TourSoundEvent) {
        guard let sound = sound(named: event.soundName) else { return }
        current?.stop()
        sound.stop()
        sound.volume = event.volume
        sound.play()
        current = sound
    }

    private func sound(named name: String) -> NSSound? {
        if let sound = sounds[name] { return sound }
        // A copy of its own, so changing its volume does not touch the shared system instance.
        let sound = (NSSound(named: NSSound.Name(name))?.copy() as? NSSound)
        sounds[name] = sound
        return sound
    }
}
