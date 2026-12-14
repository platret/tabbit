import XCTest
@testable import Tabbit

/// The welcome tour comes back where it was after a relaunch (macOS's "Quit & Reopen", or Restart Tabbit).
@MainActor
final class TourProgressPreferencesTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "TourProgressPreferencesTests-\(UUID().uuidString)")!
    }

    func testNothingSavedAtFirst() {
        XCTAssertNil(Preferences(defaults: makeDefaults()).tourProgress)
    }

    func testProgressSurvivesARelaunch() {
        let defaults = makeDefaults()
        Preferences(defaults: defaults).tourProgress = TourProgress(step: 2, furthest: 3)
        let reloaded = Preferences(defaults: defaults).tourProgress
        XCTAssertEqual(reloaded, TourProgress(version: Preferences.currentOnboardingVersion, step: 2, furthest: 3))
    }

    func testProgressFromAnotherTourVersionIsIgnored() {
        let defaults = makeDefaults()
        Preferences(defaults: defaults).tourProgress =
            TourProgress(version: Preferences.currentOnboardingVersion - 1, step: 2, furthest: 2)
        XCTAssertNil(Preferences(defaults: defaults).tourProgress)
    }

    func testFinishingTheTourClearsIt() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.tourProgress = TourProgress(step: 4, furthest: 4)
        prefs.hasCompletedOnboarding = true
        XCTAssertNil(prefs.tourProgress)
        XCTAssertNil(Preferences(defaults: defaults).tourProgress)
        XCTAssertNil(defaults.object(forKey: Preferences.Keys.tourProgress))
    }

    func testAskingForTheTourAgainStartsFromTheTop() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.tourProgress = TourProgress(step: 3, furthest: 3)
        prefs.hasCompletedOnboarding = false
        XCTAssertNil(Preferences(defaults: defaults).tourProgress)
    }
}

final class OnboardingResumePointTests: XCTestCase {
    func testNothingSavedStartsAtWelcome() {
        XCTAssertNil(OnboardingResumePoint(nil))
    }

    func testOnlyTheWelcomeSeenStartsFresh() {
        XCTAssertNil(OnboardingResumePoint(TourProgress(step: 0, furthest: 0)))
    }

    func testOpensAtTheSavedStep() {
        let point = OnboardingResumePoint(TourProgress(step: OnboardingStep.permissions.rawValue,
                                                       furthest: OnboardingStep.model.rawValue))
        XCTAssertEqual(point, OnboardingResumePoint(step: .permissions, furthest: .model))
    }

    func testGoingBackToTheWelcomeStillRemembersHowFarYouGot() {
        let point = OnboardingResumePoint(TourProgress(step: 0, furthest: OnboardingStep.name.rawValue))
        XCTAssertEqual(point, OnboardingResumePoint(step: .welcome, furthest: .name))
    }

    func testNeverOpensOnTheFinale() {
        let done = OnboardingStep.done.rawValue
        XCTAssertEqual(OnboardingResumePoint(TourProgress(step: done, furthest: done)),
                       OnboardingResumePoint(step: .tryIt, furthest: .tryIt))
        XCTAssertEqual(OnboardingResumePoint(TourProgress(step: 99, furthest: 120)),
                       OnboardingResumePoint(step: .tryIt, furthest: .tryIt))
    }

    func testBrokenValuesAreClamped() {
        XCTAssertEqual(OnboardingResumePoint(TourProgress(step: -3, furthest: 2)),
                       OnboardingResumePoint(step: .welcome, furthest: .permissions))
        XCTAssertEqual(OnboardingResumePoint(TourProgress(step: 3, furthest: 1)),
                       OnboardingResumePoint(step: .model, furthest: .model), "furthest is at least the step")
    }

    func testAnotherTourVersionStartsFresh() {
        XCTAssertNil(OnboardingResumePoint(TourProgress(version: 1, step: 2, furthest: 2), currentVersion: 2))
    }

    func testRoundTripsThroughTheSavedForm() {
        let point = OnboardingResumePoint(step: .model, furthest: .tryIt)
        XCTAssertEqual(OnboardingResumePoint(point.progress), point)
    }
}

@MainActor
final class OnboardingResumeModelTests: XCTestCase {
    private func makePreferences() -> (Preferences, UserDefaults) {
        let defaults = UserDefaults(suiteName: "OnboardingResumeModelTests-\(UUID().uuidString)")!
        return (Preferences(defaults: defaults), defaults)
    }

    func testAFreshTourStartsAtWelcome() {
        let (prefs, _) = makePreferences()
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        XCTAssertEqual(model.step, .welcome)
        XCTAssertEqual(model.furthest, .welcome)
        XCTAssertFalse(model.isResumed)
        XCTAssertFalse(model.greetOnReturn(), "no welcome back on a first run")
    }

    func testEveryMoveIsSaved() {
        let (prefs, defaults) = makePreferences()
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        model.go(to: .name)
        model.go(to: .permissions)
        XCTAssertEqual(prefs.tourProgress, OnboardingResumePoint(step: .permissions, furthest: .permissions).progress)
        model.go(to: .name)
        XCTAssertEqual(Preferences(defaults: defaults).tourProgress,
                       OnboardingResumePoint(step: .name, furthest: .permissions).progress,
                       "going back keeps how far you got")
    }

    func testARelaunchOpensWhereTheTourWas() {
        let (prefs, defaults) = makePreferences()
        prefs.userName = "Alex Rivera"
        prefs.tourProgress = OnboardingResumePoint(step: .permissions, furthest: .model).progress

        let model = OnboardingModel.forApp(preferences: Preferences(defaults: defaults), keys: .defaults)
        XCTAssertEqual(model.step, .permissions)
        XCTAssertEqual(model.furthest, .model)
        XCTAssertTrue(model.isResumed)
        // The dots treat every step up to the furthest as visited.
        XCTAssertTrue(model.canJump(to: .welcome))
        XCTAssertTrue(model.canJump(to: .name))
        XCTAssertTrue(model.canJump(to: .model))
        XCTAssertFalse(model.canJump(to: .tryIt))
        XCTAssertFalse(model.canJump(to: .done))
    }

    func testTheBunnySaysWelcomeBackOnce() {
        let (prefs, _) = makePreferences()
        prefs.userName = "Alex Rivera"
        prefs.tourProgress = OnboardingResumePoint(step: .permissions, furthest: .permissions).progress
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)

        XCTAssertTrue(model.greetOnReturn())
        let line = model.line(permissionsGranted: false, downloading: false, modelReady: false)
        XCTAssertEqual(line, OnboardingModel.welcomeBack(firstName: "Alex"))
        XCTAssertEqual(line.title, "Welcome back, Alex!")
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: false), .hello)
        XCTAssertFalse(model.greetOnReturn(), "only once")
    }

    func testWelcomeBackWithoutAName() {
        XCTAssertEqual(OnboardingModel.welcomeBack(firstName: "").title, "Welcome back!")
        XCTAssertEqual(OnboardingModel.welcomeBack(firstName: "").text, "Let’s pick up where we left off.")
    }

    func testFinishingClearsTheSavedStep() {
        let (prefs, defaults) = makePreferences()
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        model.go(to: .tryIt)
        XCTAssertNotNil(prefs.tourProgress)
        // What Continue on the practice step does: mark the tour finished, then show the finale.
        prefs.hasCompletedOnboarding = true
        model.go(to: .done)
        XCTAssertNil(prefs.tourProgress)
        XCTAssertNil(Preferences(defaults: defaults).tourProgress)
    }

    func testAFinishedTourShownAgainStartsFromTheTopAndSavesNothing() {
        let (prefs, _) = makePreferences()
        prefs.hasCompletedOnboarding = true
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        XCTAssertEqual(model.step, .welcome)
        XCTAssertFalse(model.isResumed)
        model.go(to: .permissions)
        XCTAssertNil(prefs.tourProgress)
    }

    func testSnapshotModelsSaveNothing() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, isSnapshot: true)
        XCTAssertNil(model.onProgress)
    }

    func testFurthestIsNeverBehindTheStep() {
        let model = OnboardingModel(step: .model, furthest: .name, keys: .defaults, isSnapshot: true)
        XCTAssertEqual(model.furthest, .model)
    }

    func testPermissionsLineAsksForARestartWhenNeeded() {
        let model = OnboardingModel(step: .permissions, keys: .defaults, name: "Alex", isSnapshot: true)
        let restart = model.line(permissionsGranted: true, downloading: false, modelReady: false, needsRestart: true)
        XCTAssertEqual(restart.title, "One quick restart.")
        let plain = model.line(permissionsGranted: true, downloading: false, modelReady: false)
        XCTAssertEqual(plain.title, "Both on. Thanks, Alex!")
        let notYet = model.line(permissionsGranted: false, downloading: false, modelReady: false, needsRestart: true)
        XCTAssertNil(notYet.title, "a restart only comes up once both are on")
    }
}

@MainActor
final class RestartAdviceTests: XCTestCase {
    func testOnlyWithBothSwitchesOn() {
        XCTAssertFalse(RestartAdvice.isNeeded(accessibility: false, inputMonitoring: true, eventTapRunning: false,
                                              inputMonitoringGrantedWhileRunning: true))
        XCTAssertFalse(RestartAdvice.isNeeded(accessibility: true, inputMonitoring: false, eventTapRunning: false,
                                              inputMonitoringGrantedWhileRunning: false))
    }

    func testWhenTheTapStillFails() {
        XCTAssertTrue(RestartAdvice.isNeeded(accessibility: true, inputMonitoring: true, eventTapRunning: false,
                                             inputMonitoringGrantedWhileRunning: false))
    }

    func testWhenInputMonitoringWasGrantedWhileRunning() {
        XCTAssertTrue(RestartAdvice.isNeeded(accessibility: true, inputMonitoring: true, eventTapRunning: true,
                                             inputMonitoringGrantedWhileRunning: true))
    }

    func testNotWhenEverythingWorks() {
        XCTAssertFalse(RestartAdvice.isNeeded(accessibility: true, inputMonitoring: true, eventTapRunning: true,
                                              inputMonitoringGrantedWhileRunning: false))
        XCTAssertFalse(RestartAdvice.isNeeded(accessibility: true, inputMonitoring: true, eventTapRunning: nil,
                                              inputMonitoringGrantedWhileRunning: false), "unknown is not a failure")
    }

    // MARK: PermissionsCenter

    private final class FakeSystem {
        var granted: Set<PermissionKind> = []
    }

    private func makeCenter(_ system: FakeSystem) -> PermissionsCenter {
        PermissionsCenter(defaults: UserDefaults(suiteName: "RestartAdviceTests-\(UUID().uuidString)")!,
                          read: { system.granted.contains($0) })
    }

    func testGrantedAtLaunchNeedsNoRestart() {
        let system = FakeSystem()
        system.granted = [.accessibility, .inputMonitoring]
        let center = makeCenter(system)
        center.eventTapProbe = { true }
        center.refresh()
        XCTAssertTrue(center.hasRequired)
        XCTAssertFalse(center.inputMonitoringGrantedWhileRunning)
        XCTAssertFalse(center.needsRestart)
    }

    func testInputMonitoringSwitchedOnWhileRunningAsksForARestart() {
        let system = FakeSystem()
        system.granted = [.accessibility]
        let center = makeCenter(system)
        center.eventTapProbe = { true }
        center.refresh()
        XCTAssertFalse(center.needsRestart)

        system.granted.insert(.inputMonitoring)
        center.refresh()
        XCTAssertTrue(center.inputMonitoringGrantedWhileRunning)
        XCTAssertTrue(center.needsRestart)

        // Switched off again: nothing to restart for.
        system.granted.remove(.inputMonitoring)
        center.refresh()
        XCTAssertFalse(center.inputMonitoringGrantedWhileRunning)
        XCTAssertFalse(center.needsRestart)
    }

    func testATapThatWillNotStartAsksForARestart() {
        let system = FakeSystem()
        system.granted = [.accessibility, .inputMonitoring]
        let center = makeCenter(system)
        var tapRunning = false
        center.eventTapProbe = { tapRunning }
        center.refresh()
        XCTAssertEqual(center.eventTapRunning, false)
        XCTAssertTrue(center.needsRestart)

        tapRunning = true
        center.refresh()
        XCTAssertFalse(center.needsRestart)
    }

    func testWithoutAProbeTheTapIsUnknown() {
        let system = FakeSystem()
        system.granted = [.accessibility, .inputMonitoring]
        let center = makeCenter(system)
        center.refresh()
        XCTAssertNil(center.eventTapRunning)
        XCTAssertFalse(center.needsRestart)
    }
}

final class AppRelauncherTests: XCTestCase {
    private let bundle = URL(fileURLWithPath: "/Users/someone/Build Products/Debug/Tabbit \"dev\".app")

    func testOpensThisVeryBundleAfterTheOldProcessExits() {
        let command = AppRelauncher.command(bundleURL: bundle, waitingFor: 4242)
        XCTAssertEqual(command.executable.path, "/bin/sh")
        XCTAssertEqual(command.arguments.count, 5)
        XCTAssertEqual(command.arguments[0], "-c")
        XCTAssertEqual(command.arguments[3], "4242")
        XCTAssertEqual(command.arguments[4], bundle.path, "the exact bundle path, untouched")
        let script = command.arguments[1]
        XCTAssertTrue(script.contains("kill -0 \"$1\""), "waits for the old process first")
        XCTAssertTrue(script.contains("exec /usr/bin/open \"$2\""), "then opens the same bundle")
        XCTAssertFalse(script.contains("-n"), "never a second copy next to a running one")
        XCTAssertFalse(script.contains(bundle.path), "the path is an argument, never pasted into the script")
    }

    func testTheWaitIsBounded() {
        let command = AppRelauncher.command(bundleURL: bundle, waitingFor: 1, timeout: 2.5, settle: 0.25)
        XCTAssertTrue(command.arguments[1].contains("-lt 25"), "25 ticks of 0.1 s")
        XCTAssertTrue(command.arguments[1].contains("sleep 0.25"))
    }

    func testTheScriptIsValidShell() throws {
        let command = AppRelauncher.command(bundleURL: bundle, waitingFor: 1)
        let check = Process()
        check.executableURL = command.executable
        // -n reads the script without running any of it.
        check.arguments = ["-n"] + command.arguments
        try check.run()
        check.waitUntilExit()
        XCTAssertEqual(check.terminationStatus, 0)
    }

    func testDefaultsToThisAppsOwnBundle() {
        // The real relaunch passes Bundle.main.bundleURL; the command keeps whatever it is given.
        let command = AppRelauncher.command(bundleURL: Bundle.main.bundleURL, waitingFor: 1)
        XCTAssertEqual(command.arguments.last, Bundle.main.bundleURL.path)
    }
}
