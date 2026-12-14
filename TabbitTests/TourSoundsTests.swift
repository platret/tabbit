import AppKit
import XCTest
@testable import Tabbit

/// The welcome tour's sounds: which sound for which moment, how loud, the throttle and the "Play sounds" setting.
/// Nothing here makes a sound: players are fakes, and the models have no sound hook unless a test sets one.
@MainActor
final class TourSoundsTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "TourSoundsTests-\(UUID().uuidString)")!
    }

    // MARK: Mapping

    func testEverySoundIsABuiltInSystemSound() {
        for event in TourSoundEvent.allCases {
            let path = "/System/Library/Sounds/\(event.soundName).aiff"
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), "\(event) uses \(path)")
            XCTAssertNotNil(NSSound(named: NSSound.Name(event.soundName)), "\(event) loads by name")
        }
    }

    func testMapping() {
        XCTAssertEqual(TourSoundEvent.stepForward.soundName, "Tink")
        XCTAssertEqual(TourSoundEvent.permissionGranted.soundName, "Glass")
        XCTAssertEqual(TourSoundEvent.practiceSuccess.soundName, "Pop")
        XCTAssertEqual(TourSoundEvent.finale.soundName, "Hero")
        XCTAssertEqual(Set(TourSoundEvent.allCases.map(\.soundName)).count, TourSoundEvent.allCases.count,
                       "each moment sounds different")
    }

    func testVolumesStaySoft() {
        for event in TourSoundEvent.allCases {
            XCTAssertGreaterThan(event.volume, 0)
            XCTAssertLessThanOrEqual(event.volume, 0.5, "\(event) is quiet")
        }
        let softest = TourSoundEvent.allCases.min { $0.volume < $1.volume }
        XCTAssertEqual(softest, .stepForward, "moving on is the softest")
    }

    func testPriorities() {
        XCTAssertLessThan(TourSoundEvent.stepForward.priority, TourSoundEvent.practiceSuccess.priority)
        XCTAssertLessThan(TourSoundEvent.practiceSuccess.priority, TourSoundEvent.permissionGranted.priority)
        XCTAssertLessThan(TourSoundEvent.permissionGranted.priority, TourSoundEvent.finale.priority)
    }

    // MARK: Throttle

    func testTheSameSoundDoesNotStack() {
        var throttle = TourSoundThrottle()
        XCTAssertTrue(throttle.admit(.practiceSuccess, at: 10))
        XCTAssertFalse(throttle.admit(.practiceSuccess, at: 10.1), "a fast typist does not get a pop per key")
        XCTAssertFalse(throttle.admit(.practiceSuccess, at: 10.3))
        XCTAssertTrue(throttle.admit(.practiceSuccess, at: 10 + TourSoundEvent.practiceSuccess.ringTime + 0.001))
    }

    func testASkippedSoundDoesNotExtendTheWait() {
        var throttle = TourSoundThrottle()
        XCTAssertTrue(throttle.admit(.stepForward, at: 0))
        XCTAssertFalse(throttle.admit(.stepForward, at: 0.2))
        XCTAssertTrue(throttle.admit(.stepForward, at: 0.26), "timed from the sound that played")
    }

    func testABiggerMomentInterrupts() {
        var throttle = TourSoundThrottle()
        XCTAssertTrue(throttle.admit(.stepForward, at: 0))
        XCTAssertTrue(throttle.admit(.permissionGranted, at: 0.05))
        XCTAssertTrue(throttle.admit(.finale, at: 0.1))
    }

    func testASmallerMomentWaitsForTheBiggerOne() {
        var throttle = TourSoundThrottle()
        XCTAssertTrue(throttle.admit(.permissionGranted, at: 0))
        XCTAssertFalse(throttle.admit(.permissionGranted, at: 0.1), "both switches turning on at once chime once")
        XCTAssertFalse(throttle.admit(.stepForward, at: 0.5), "Continue right after the chime does not cut it")
        XCTAssertTrue(throttle.admit(.stepForward, at: TourSoundEvent.permissionGranted.ringTime))
    }

    // MARK: Player

    func testPlaysThroughThePlayerWhenOn() {
        var clock: TimeInterval = 100
        var played: [TourSoundEvent] = []
        let sounds = TourSounds(isEnabled: { true }, now: { clock }, player: { played.append($0) })
        sounds.play(.stepForward)
        sounds.play(.stepForward)
        clock += 1
        sounds.play(.practiceSuccess)
        sounds.play(.finale)
        XCTAssertEqual(played, [.stepForward, .practiceSuccess, .finale])
    }

    func testSilentWhenTheSettingIsOff() {
        let preferences = Preferences(defaults: makeDefaults())
        var played: [TourSoundEvent] = []
        let sounds = TourSounds(isEnabled: { preferences.playSounds }, now: { 0 }, player: { played.append($0) })
        preferences.playSounds = false
        sounds.play(.finale)
        XCTAssertTrue(played.isEmpty)
        preferences.playSounds = true
        sounds.play(.finale)
        XCTAssertEqual(played, [.finale])
    }

    // MARK: Setting

    func testPlaySoundsIsOnByDefaultAndPersists() {
        let defaults = makeDefaults()
        XCTAssertTrue(Preferences(defaults: defaults).playSounds)
        Preferences(defaults: defaults).playSounds = false
        XCTAssertFalse(Preferences(defaults: defaults).playSounds)
        XCTAssertFalse(defaults.bool(forKey: Preferences.Keys.playSounds))
        Preferences(defaults: defaults).playSounds = true
        XCTAssertTrue(Preferences(defaults: defaults).playSounds)
    }

    func testSearchFindsTheSoundSetting() {
        for query in ["sound", "sounds", "audio", "mute"] {
            let hit = SettingsSearchIndex.search(query).first { $0.title == "Play sounds" }
            XCTAssertEqual(hit?.page, .general, query)
        }
    }

    // MARK: Moments in the tour

    private func model(step: OnboardingStep, sounds: @escaping (TourSoundEvent) -> Void) -> OnboardingModel {
        let model = OnboardingModel(step: step, keys: .defaults, name: "", isSnapshot: true)
        model.onSound = sounds
        return model
    }

    func testMovingOnTicksAndGoingBackIsSilent() {
        var heard: [TourSoundEvent] = []
        let model = model(step: .welcome) { heard.append($0) }
        model.go(to: .name)
        model.go(to: .permissions)
        XCTAssertEqual(heard, [.stepForward, .stepForward])
        model.go(to: .welcome)
        model.go(to: .welcome)
        XCTAssertEqual(heard, [.stepForward, .stepForward], "back, or staying put, makes no sound")
    }

    func testTheLastStepPlaysTheFinaleInsteadOfATick() {
        var heard: [TourSoundEvent] = []
        let model = model(step: .tryIt) { heard.append($0) }
        model.go(to: .done)
        XCTAssertEqual(heard, [.finale])
    }

    func testPracticeWinsPopAndMissesDoNot() {
        var heard: [TourSoundEvent] = []
        let model = model(step: .tryIt) { heard.append($0) }
        XCTAssertFalse(model.handleKey(keyCode: 0, modifiers: []))
        XCTAssertTrue(heard.isEmpty, "a wrong key is a nudge, not a win")
        XCTAssertTrue(model.handleKey(keyCode: 48, modifiers: []))
        XCTAssertEqual(heard, [.practiceSuccess])
        XCTAssertTrue(model.handleKey(keyCode: 53, modifiers: []), "undo")
        XCTAssertEqual(heard, [.practiceSuccess], "taking it back is not a win")
    }

    func testAGrantChimesOnlyOnThePermissionsStep() {
        var heard: [TourSoundEvent] = []
        let model = model(step: .permissions) { heard.append($0) }
        model.celebrateGrant()
        XCTAssertEqual(heard, [.permissionGranted])
        XCTAssertEqual(model.reaction, .excited, "the bunny lights up with it")
        model.go(to: .model)
        heard.removeAll()
        model.celebrateGrant()
        XCTAssertTrue(heard.isEmpty, "a grant noticed later, on another step, stays quiet")
    }

    func testAModelWithoutAHookIsSilentAndStillWorks() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, name: "", isSnapshot: true)
        XCTAssertNil(model.onSound)
        model.go(to: .done)
        XCTAssertEqual(model.step, .done)
    }
}
