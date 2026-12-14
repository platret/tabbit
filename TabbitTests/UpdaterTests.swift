import Foundation
import Sparkle
import XCTest
@testable import Tabbit

/// The check on every start, and how update windows are shown. Nothing here starts a Sparkle updater or touches
/// `UserDefaults.standard`.
final class LaunchUpdateCheckTests: XCTestCase {
    private func decide(isConfigured: Bool = true, automaticallyChecks: Bool = true, welcomeTourActive: Bool = false,
                        sessionInProgress: Bool = false, canCheckForUpdates: Bool = true,
                        secondsSinceLastCheck: TimeInterval? = 86_400) -> LaunchUpdateCheck {
        LaunchUpdateCheck.decide(isConfigured: isConfigured, automaticallyChecks: automaticallyChecks,
                                 welcomeTourActive: welcomeTourActive, sessionInProgress: sessionInProgress,
                                 canCheckForUpdates: canCheckForUpdates, secondsSinceLastCheck: secondsSinceLastCheck)
    }

    func testAnOrdinaryStartChecks() {
        XCTAssertEqual(decide(), .check)
        XCTAssertEqual(decide(secondsSinceLastCheck: nil), .check, "never checked before")
    }

    func testABuildWithoutAKeyNeverChecks() {
        XCTAssertEqual(decide(isConfigured: false), .skip)
        XCTAssertEqual(decide(isConfigured: false, sessionInProgress: true), .skip)
    }

    func testTurnedOffNeverChecks() {
        XCTAssertEqual(decide(automaticallyChecks: false), .skip)
        XCTAssertEqual(decide(automaticallyChecks: false, sessionInProgress: true), .skip)
    }

    func testTheWelcomeTourComesFirst() {
        XCTAssertEqual(decide(welcomeTourActive: true), .skip)
        XCTAssertEqual(decide(welcomeTourActive: true, sessionInProgress: true), .skip)
    }

    func testARunningCheckIsJoinedNotRepeated() {
        XCTAssertEqual(decide(sessionInProgress: true), .joinRunningCheck)
        XCTAssertEqual(decide(sessionInProgress: true, canCheckForUpdates: false), .joinRunningCheck)
        XCTAssertEqual(decide(sessionInProgress: true, secondsSinceLastCheck: 1), .joinRunningCheck)
    }

    func testSkipsWhenSparkleCannotCheck() {
        XCTAssertEqual(decide(canCheckForUpdates: false), .skip)
    }

    func testSkipsRightAfterAnotherCheck() {
        XCTAssertEqual(decide(secondsSinceLastCheck: 3), .skip)
        XCTAssertEqual(decide(secondsSinceLastCheck: LaunchUpdateCheck.recentCheckInterval - 1), .skip)
        XCTAssertEqual(decide(secondsSinceLastCheck: LaunchUpdateCheck.recentCheckInterval), .check)
        XCTAssertEqual(decide(secondsSinceLastCheck: -30), .check, "a clock that moved back does not block the check")
    }

    func testRunsAFewSecondsAfterLaunch() {
        XCTAssertEqual(LaunchUpdateCheck.delay, 5, accuracy: 0.001)
    }
}

final class UpdateAlertPlanTests: XCTestCase {
    func testTheStartupUpdateComesToTheFrontInTheDock() {
        XCTAssertEqual(UpdateAlertPlan.make(handledBySparkle: false, userInitiated: false),
                       UpdateAlertPlan(showsInDock: true, bringsToFront: true))
    }

    func testACheckTheUserAskedForIsBroughtForwardBySparkle() {
        XCTAssertEqual(UpdateAlertPlan.make(handledBySparkle: true, userInitiated: true),
                       UpdateAlertPlan(showsInDock: true, bringsToFront: false))
    }

    func testTheDailyCheckStaysGentle() {
        XCTAssertEqual(UpdateAlertPlan.make(handledBySparkle: true, userInitiated: false),
                       UpdateAlertPlan(showsInDock: false, bringsToFront: false))
    }
}

final class UpdaterDelegateTests: XCTestCase {
    func testDeclaresGentleReminders() {
        XCTAssertTrue(UpdaterDelegate().supportsGentleScheduledUpdateReminders)
    }

    func testShowsTheStartupUpdateItselfAndLeavesOthersToSparkle() {
        let delegate = UpdaterDelegate()
        let item = SUAppcastItem.empty()
        XCTAssertTrue(delegate.standardUserDriverShouldHandleShowingScheduledUpdate(item, andInImmediateFocus: false))

        delegate.showsNextUpdateInFront = true
        XCTAssertFalse(delegate.standardUserDriverShouldHandleShowingScheduledUpdate(item, andInImmediateFocus: false))
        XCTAssertFalse(delegate.standardUserDriverShouldHandleShowingScheduledUpdate(item, andInImmediateFocus: true))
    }

    func testTheStartupCheckEndsWithItsSession() {
        let delegate = UpdaterDelegate()
        delegate.showsNextUpdateInFront = true
        delegate.standardUserDriverWillFinishUpdateSession()
        XCTAssertFalse(delegate.showsNextUpdateInFront)
        XCTAssertFalse(delegate.addedDockIcon)
    }

    func testSparklesOwnBackgroundCheckWaitsForTheWelcomeTour() {
        XCTAssertFalse(UpdaterDelegate.mayPerform(.updatesInBackground, welcomeTourActive: true))
        XCTAssertTrue(UpdaterDelegate.mayPerform(.updatesInBackground, welcomeTourActive: false))
    }

    func testACheckTheUserAskedForAlwaysRuns() {
        XCTAssertTrue(UpdaterDelegate.mayPerform(.updates, welcomeTourActive: true))
        XCTAssertTrue(UpdaterDelegate.mayPerform(.updates, welcomeTourActive: false))
        XCTAssertTrue(UpdaterDelegate.mayPerform(.updateInformation, welcomeTourActive: true))
    }

    @MainActor
    func testTheDelegateVetoesABackgroundCheckDuringTheTour() throws {
        let delegate = UpdaterDelegate()
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                 userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)
        var tourActive = true
        delegate.welcomeTourActive = { tourActive }
        XCTAssertThrowsError(try delegate.updater(updater, mayPerform: .updatesInBackground))
        XCTAssertNoThrow(try delegate.updater(updater, mayPerform: .updates))
        tourActive = false
        XCTAssertNoThrow(try delegate.updater(updater, mayPerform: .updatesInBackground))
    }

    @MainActor
    func testTheUpdateWindowKeepsTabbitInTheDockUntilItsSessionEnds() {
        defer { DockPresence.updateWindowOpen = false }
        DockPresence.updateWindowOpen = true
        XCTAssertTrue(DockPresence.hasOpenWindow, "closing Settings must not take Tabbit out of the Dock")
        UpdaterDelegate().standardUserDriverWillFinishUpdateSession()
        XCTAssertFalse(DockPresence.updateWindowOpen)
    }
}

@MainActor
final class UpdaterConfigurationTests: XCTestCase {
    private var bundleURLs: [URL] = []

    override func tearDown() {
        for url in bundleURLs { try? FileManager.default.removeItem(at: url) }
        bundleURLs = []
        super.tearDown()
    }

    /// A throwaway app bundle in the temporary folder whose Info.plist has `info`.
    private func makeBundle(_ info: [String: Any]) throws -> Bundle {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdaterTests-\(UUID().uuidString).app", isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist = info
        plist["CFBundleIdentifier"] = "app.tabbit.tests.\(UUID().uuidString)"
        plist["CFBundlePackageType"] = "APPL"
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        bundleURLs.append(url)
        return try XCTUnwrap(Bundle(url: url))
    }

    func testNoKeyMeansNotConfigured() throws {
        XCTAssertFalse(Updater.hasSigningKey(try makeBundle([:])))
    }

    func testEmptyKeyMeansNotConfigured() throws {
        XCTAssertFalse(Updater.hasSigningKey(try makeBundle(["SUPublicEDKey": ""])))
    }

    func testWhitespaceKeyMeansNotConfigured() throws {
        XCTAssertFalse(Updater.hasSigningKey(try makeBundle(["SUPublicEDKey": "  \t "])))
        XCTAssertFalse(Updater.hasSigningKey(try makeBundle(["SUPublicEDKey": " \n"])))
    }

    func testARealKeyMeansConfigured() throws {
        let key = "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ="
        XCTAssertTrue(Updater.hasSigningKey(try makeBundle(["SUPublicEDKey": key])))
    }

    func testTheTestHostHasNoKey() {
        // Local and CI builds ship without a key, so updates stay off there (and in this test host).
        XCTAssertFalse(Updater.hasSigningKey(.main))
    }
}
