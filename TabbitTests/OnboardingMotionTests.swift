import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// The onboarding's motion and navigation: the page slide's direction, the progress dots, keyboard Back, the
/// bunny's reactions and the finale's burst.
@MainActor
final class OnboardingMotionTests: XCTestCase {
    // MARK: Keys

    func testEscapeAndCommandBracketGoBack() {
        for step in [OnboardingStep.name, .permissions, .model, .personalize] {
            XCTAssertTrue(OnboardingNavigationKey.isBack(keyCode: 53, modifiers: [], step: step), "\(step)")
            XCTAssertTrue(OnboardingNavigationKey.isBack(keyCode: 33, modifiers: .command, step: step), "\(step)")
        }
    }

    func testBackKeysRespectTheFirstAndLastStepsAndThePractice() {
        XCTAssertFalse(OnboardingNavigationKey.isBack(keyCode: 53, modifiers: [], step: .welcome), "nowhere to go")
        XCTAssertFalse(OnboardingNavigationKey.isBack(keyCode: 33, modifiers: .command, step: .done),
                       "the finale has no Back")
        XCTAssertFalse(OnboardingNavigationKey.isBack(keyCode: 53, modifiers: [], step: .tryIt),
                       "Escape is the undo key while practising")
        XCTAssertTrue(OnboardingNavigationKey.isBack(keyCode: 33, modifiers: .command, step: .tryIt))
    }

    func testBackKeysNeedExactModifiers() {
        XCTAssertFalse(OnboardingNavigationKey.isBack(keyCode: 33, modifiers: [], step: .model), "a bare [ is typing")
        XCTAssertFalse(OnboardingNavigationKey.isBack(keyCode: 33, modifiers: [.command, .shift], step: .model))
        XCTAssertFalse(OnboardingNavigationKey.isBack(keyCode: 53, modifiers: .option, step: .model))
        XCTAssertTrue(OnboardingNavigationKey.isBack(keyCode: 33, modifiers: [.command, .capsLock], step: .model),
                      "Caps Lock does not matter")
    }

    // MARK: Direction and dots

    func testAimingFlipsTheSlideOnlyWhenTheDirectionChanges() {
        let model = OnboardingModel(step: .permissions, keys: .defaults, isSnapshot: true)
        XCTAssertTrue(model.forward)
        XCTAssertFalse(model.aim(at: .model), "already heading forward")
        XCTAssertTrue(model.aim(at: .name), "Back flips it")
        XCTAssertFalse(model.forward)
        model.go(to: .name)
        XCTAssertFalse(model.forward)
        XCTAssertTrue(model.aim(at: .permissions))
        XCTAssertTrue(model.forward)
        XCTAssertFalse(model.aim(at: .name), "the current step is no move at all")
    }

    func testDotsReachEveryStepAlreadyVisited() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, isSnapshot: true)
        XCTAssertEqual(model.furthest, .welcome)
        XCTAssertFalse(model.canJump(to: .name), "not reached yet")
        model.go(to: .name)
        model.go(to: .permissions)
        model.go(to: .model)
        XCTAssertEqual(model.furthest, .model)
        model.go(to: .name)
        XCTAssertEqual(model.furthest, .model, "going back keeps what you reached")
        XCTAssertTrue(model.canJump(to: .welcome))
        XCTAssertTrue(model.canJump(to: .model), "and you can jump forward again")
        XCTAssertFalse(model.canJump(to: .name), "not to where you are")
        XCTAssertFalse(model.canJump(to: .tryIt))
    }

    func testDotsStayPutOnTheLastStepLikeBack() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, isSnapshot: true)
        for step in OnboardingStep.allCases.dropFirst() { model.go(to: step) }
        XCTAssertEqual(model.step, .done)
        XCTAssertEqual(model.furthest, .done)
        for step in OnboardingStep.allCases {
            XCTAssertFalse(model.canJump(to: step), "no way back from the finish to \(step)")
        }
        XCTAssertFalse(OnboardingNavigationKey.isBack(keyCode: OnboardingNavigationKey.escape, modifiers: [], step: .done))
    }

    func testDotNamesReadWellOnTheirOwn() {
        XCTAssertEqual(OnboardingStep.allCases.map(\.title),
                       ["Welcome", "Your name", "Permissions", "Brain", "Make it yours", "Practice", "All set"])
    }

    func testTheBunnyHopsOnlyWhenItsSpotChanges() {
        XCTAssertTrue(OnboardingModel.travels(from: .welcome, to: .name))
        XCTAssertTrue(OnboardingModel.travels(from: .name, to: .permissions))
        XCTAssertFalse(OnboardingModel.travels(from: .permissions, to: .model), "the corner steps share a spot")
        XCTAssertFalse(OnboardingModel.travels(from: .model, to: .personalize))
        XCTAssertFalse(OnboardingModel.travels(from: .personalize, to: .tryIt))
        XCTAssertTrue(OnboardingModel.travels(from: .tryIt, to: .done))
    }

    func testStageInterpolationHitsBothEnds() {
        let a = OnboardingStage.for(.welcome), b = OnboardingStage.for(.name)
        let start = OnboardingStage.interpolate(a, b, 0)
        XCTAssertEqual(start.bunnyCenter, a.bunnyCenter)
        XCTAssertEqual(start.bubbleOrigin, a.bubbleOrigin)
        XCTAssertEqual(start.titleSize, b.titleSize, "the new line's size from the start, as live")
        XCTAssertEqual(OnboardingStage.interpolate(a, b, 1), b)
        let mid = OnboardingStage.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.bunnyCenter.x, (a.bunnyCenter.x + b.bunnyCenter.x) / 2, accuracy: 0.001)
        XCTAssertEqual(mid.bubbleWidth, (a.bubbleWidth + b.bubbleWidth) / 2, accuracy: 0.001)
    }

    // MARK: Bunny reactions

    func testTheBunnyReadsAlongAsYouTypeYourName() {
        XCTAssertEqual(OnboardingModel.nameGaze(for: ""), OnboardingModel.nameFieldGaze)
        let short = OnboardingModel.nameGaze(for: "Al"), long = OnboardingModel.nameGaze(for: "Alexandria")
        XCTAssertGreaterThan(long.x, short.x, "its eyes move right with the end of the name")
        XCTAssertLessThanOrEqual(OnboardingModel.nameGaze(for: String(repeating: "W", count: 40)).x, 1)
        XCTAssertEqual(long.x * 8, (long.x * 8).rounded(), "in eighths, for the drawing cache")

        let model = OnboardingModel(step: .name, keys: .defaults, name: "", isSnapshot: true)
        model.nameDraft = "Alexandria"
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: false), .curious(long))
    }

    func testTypingFlicksAnEarNowAndThenNotOnEveryKey() {
        let model = OnboardingModel(step: .name, keys: .defaults, name: "", isSnapshot: true)
        XCTAssertEqual(model.noticeNameTyping(from: "", to: "A", now: 100), .smile, "a name appears: a smile")
        XCTAssertNil(model.noticeNameTyping(from: "A", to: "Al", now: 100.2), "too soon after the last one")
        XCTAssertNotNil(model.noticeNameTyping(from: "Al", to: "Ale", now: 100.7))
        XCTAssertNil(model.noticeNameTyping(from: "Ale", to: "Alex", now: 100.9))
        XCTAssertEqual(model.noticeNameTyping(from: "Alex", to: "", now: 101), .twitch, "emptied: an ear back")
        XCTAssertNil(model.noticeNameTyping(from: "", to: "", now: 105), "nothing changed")
    }

    func testTypingIsIgnoredWhileTheBunnyGreetsOrOnOtherSteps() {
        let model = OnboardingModel(step: .name, keys: .defaults, name: "", isSnapshot: true)
        model.nameDraft = "Alex"
        _ = model.submitName()
        XCTAssertNil(model.noticeNameTyping(from: "Alex", to: "Alexa", now: 10))
        let other = OnboardingModel(step: .permissions, keys: .defaults, name: "", isSnapshot: true)
        XCTAssertNil(other.noticeNameTyping(from: "", to: "A", now: 10))
    }

    func testTheBunnyWatchesTheSwitchItIsWaitingFor() {
        let model = OnboardingModel(step: .permissions, keys: .defaults, isSnapshot: true)
        let first = model.mood(downloading: false, modelReady: false, permissionsGranted: false, waitingOn: .accessibility)
        let second = model.mood(downloading: false, modelReady: false, permissionsGranted: false,
                                waitingOn: .inputMonitoring)
        guard case .curious(let a) = first, case .curious(let b) = second else {
            return XCTFail("hopeful looks: \(first), \(second)")
        }
        XCTAssertGreaterThan(b.x, a.x, "the second switch is further right")
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: true,
                                  waitingOn: nil), .happy())
    }

    // MARK: Burst

    func testTheBurstIsTheSameEveryTimeAndUsesTheBrandPalette() {
        let a = BurstParticle.burst(), b = BurstParticle.burst()
        XCTAssertEqual(a, b)
        XCTAssertGreaterThan(a.count, 20)
        XCTAssertTrue(a.contains { $0.kind == .carrot })
        XCTAssertTrue(a.allSatisfy { $0.color >= 0 && $0.color < CelebrationBurst.colors.count })
    }

    func testBurstPiecesGoUpFirstThenFallAndFadeOutByTheEnd() {
        let duration = CelebrationBurst.duration
        XCTAssertLessThan(duration, 1.6, "a moment, not a show")
        for particle in BurstParticle.burst() {
            XCTAssertNil(particle.offset(at: particle.delay - 0.01), "not thrown yet")
            let early = try! XCTUnwrap(particle.offset(at: particle.delay + 0.1))
            XCTAssertLessThan(early.y, 0, "thrown upward")
            let late = try! XCTUnwrap(particle.offset(at: duration))
            XCTAssertGreaterThan(late.y, early.y, "gravity pulls it back down")
            XCTAssertEqual(particle.opacity(at: duration, duration: duration), 0, accuracy: 0.001)
            XCTAssertEqual(particle.opacity(at: particle.delay + 0.3, duration: duration), 1, accuracy: 0.001)
        }
    }

    func testEntrancesAreStaggeredByTensOfMilliseconds() {
        let gap = OnboardingMotion.entranceDelay(1) - OnboardingMotion.entranceDelay(0)
        XCTAssertGreaterThanOrEqual(gap, 0.03)
        XCTAssertLessThanOrEqual(gap, 0.09)
        XCTAssertLessThan(OnboardingMotion.entranceDelay(5), 0.5, "the last part is in place within half a second")
    }

    func testTheStageKeepsItsFixedSize() {
        XCTAssertEqual(OnboardingStage.size, CGSize(width: 720, height: 520))
    }
}

/// Review renders of every step, a few frames mid-move and the finale's burst, when TABBIT_RENDER_ONBOARDING=1
/// (pass it to xcodebuild as TEST_RUNNER_TABBIT_RENDER_ONBOARDING=1). They go to $TMPDIR/tabbit-onboarding/
/// after, or to TABBIT_RENDER_ONBOARDING_DIR.
@MainActor
final class OnboardingMotionRenderTests: XCTestCase {
    func testWritesStepAndTransitionRendersWhenAsked() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TABBIT_RENDER_ONBOARDING"] == "1" else {
            throw XCTSkip("set TABBIT_RENDER_ONBOARDING=1 to write onboarding motion review PNGs")
        }
        AppLanguageRenderTests.useAskedLanguage(in: self)
        let folder = URL(fileURLWithPath: environment["TABBIT_RENDER_ONBOARDING_DIR"]
                         ?? (NSTemporaryDirectory() + "tabbit-onboarding/after"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        func at(_ step: OnboardingStep, name: String = "") -> OnboardingModel {
            OnboardingModel(step: step, lesson: .word, keys: .defaults, name: name, isSnapshot: true)
        }
        var shots: [(String, () -> OnboardingModel)] = [
            ("1-welcome", { at(.welcome) }),
            ("2-name", {
                let model = at(.name)
                model.nameDraft = "Alex"
                return model
            }),
            ("2-name-greeted", {
                let model = at(.name)
                model.nameDraft = "Alex"
                _ = model.submitName()
                return model
            }),
            ("3-permissions", {
                let model = at(.permissions, name: "Alex")
                model.grantedOverride = [.accessibility]
                return model
            }),
            ("3-permissions-both", {
                let model = at(.permissions, name: "Alex")
                model.grantedOverride = [.accessibility, .inputMonitoring]
                return model
            }),
            // Both switches on, but macOS wants a restart before Tabbit can use them.
            ("3-permissions-restart", {
                let model = at(.permissions, name: "Alex")
                model.grantedOverride = [.accessibility, .inputMonitoring]
                model.restartOverride = true
                return model
            }),
            // Back after a relaunch: the tour opens on the saved step and the bunny says welcome back.
            ("3-permissions-welcome-back", {
                let model = OnboardingModel(step: .permissions, furthest: .permissions, lesson: .word, keys: .defaults,
                                            name: "Alex", isSnapshot: true)
                model.grantedOverride = [.accessibility, .inputMonitoring]
                model.markResumed()
                model.greetOnReturn()
                return model
            }),
            ("4-brain", {
                let model = at(.model)
                model.modelStateOverride = .downloading(progress: 0.42)
                return model
            }),
            ("4b-make-it-yours", { at(.personalize, name: "Alex") }),
            ("5-practice", { at(.tryIt) }),
            ("4-brain-failed", {
                let model = at(.model)
                model.modelStateOverride = .failed("Not enough free disk space. Gemma 3 4B needs about 3.1 GB.")
                return model
            }),
            ("6-done", { at(.done, name: "Alex") }),
            ("6-done-downloading", {
                let model = at(.done, name: "Alex")
                model.gapsOverride = [.downloading(progress: 0.42)]
                return model
            }),
            ("6-done-all-missing", {
                let model = at(.done, name: "Alex")
                model.gapsOverride = [.accessibility, .inputMonitoring, .model]
                return model
            }),
            ("6-done-model-failed", {
                let model = at(.done, name: "Bartholomew")
                model.gapsOverride = [.modelFailed("Not enough free disk space. Gemma 3 4B needs about 3.1 GB.")]
                return model
            }),
            // The dots after going back: every step up to Practice is reachable, Ready is not yet.
            ("3-permissions-after-going-back", {
                let model = at(.welcome)
                for step in [OnboardingStep.name, .permissions, .model, .tryIt, .permissions] { model.go(to: step) }
                model.grantedOverride = []
                return model
            }),
        ]
        // Mid-move frames: the leaving page on its way out, the new one sliding in, the bunny on its way.
        for progress in [0.3, 0.6] {
            shots.append(("move-welcome-to-name-\(Int(progress * 100))", {
                let model = at(.welcome)
                model.go(to: .name)
                model.nameDraft = "Alex"
                model.transitionFrameOverride = (from: .welcome, progress: CGFloat(progress))
                return model
            }))
        }
        shots.append(("move-back-model-to-permissions-50", {
            let model = at(.model)
            model.go(to: .permissions)
            model.grantedOverride = []
            model.modelStateOverride = .notInstalled
            model.transitionFrameOverride = (from: .model, progress: 0.5)
            return model
        }))
        shots.append(("move-practice-to-done-50", {
            let model = at(.tryIt)
            model.go(to: .done)
            model.transitionFrameOverride = (from: .tryIt, progress: 0.5)
            return model
        }))
        for time in [0.18, 0.45, 0.85] {
            shots.append(("6-done-burst-\(Int(time * 100))", {
                let model = at(.done, name: "Alex")
                model.celebrationFrameOverride = time
                return model
            }))
        }

        for (name, makeModel) in shots {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let data = try XCTUnwrap(OnboardingRenderTests.png(of: OnboardingView(model: makeModel()),
                                                                   size: OnboardingStage.size, appearance: appearance),
                                         name)
                try data.write(to: folder.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
    }
}
