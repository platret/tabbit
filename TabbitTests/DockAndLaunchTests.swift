import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// Onboarding versions: who sees the welcome tour, and when.
@MainActor
final class OnboardingVersionTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "OnboardingVersionTests-\(UUID().uuidString)")!
    }

    func testFreshUserNeedsOnboarding() {
        let prefs = Preferences(defaults: makeDefaults())
        XCTAssertFalse(prefs.hasCompletedOnboarding)
        XCTAssertEqual(prefs.onboardingVersion, 0)
    }

    func testUserWhoFinishedTheFirstOnboardingSeesTheNewOneOnce() {
        let defaults = makeDefaults()
        // What the first onboarding left behind: only the flag, no version, and the name they typed.
        defaults.set(true, forKey: Preferences.Keys.hasCompletedOnboarding)
        defaults.set("Alex", forKey: Preferences.Keys.userName)

        let prefs = Preferences(defaults: defaults)
        XCTAssertFalse(prefs.hasCompletedOnboarding, "the new tour is shown to existing users")
        XCTAssertEqual(prefs.userName, "Alex", "the name step comes pre-filled")

        prefs.hasCompletedOnboarding = true
        XCTAssertTrue(Preferences(defaults: defaults).hasCompletedOnboarding, "and only once")
    }

    func testCompletingStoresTheCurrentVersion() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.hasCompletedOnboarding = true

        XCTAssertTrue(prefs.hasCompletedOnboarding)
        XCTAssertEqual(prefs.onboardingVersion, Preferences.currentOnboardingVersion)
        XCTAssertEqual(defaults.integer(forKey: Preferences.Keys.onboardingVersion), Preferences.currentOnboardingVersion)
        XCTAssertTrue(defaults.bool(forKey: Preferences.Keys.hasCompletedOnboarding), "older builds still read the flag")
        XCTAssertTrue(Preferences(defaults: defaults).hasCompletedOnboarding, "survives a relaunch")
    }

    func testAnOlderVersionNeedsOnboardingAgain() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: Preferences.Keys.hasCompletedOnboarding)
        defaults.set(Preferences.currentOnboardingVersion - 1, forKey: Preferences.Keys.onboardingVersion)
        XCTAssertFalse(Preferences(defaults: defaults).hasCompletedOnboarding)
    }

    func testANewerVersionCountsAsDone() {
        let defaults = makeDefaults()
        defaults.set(Preferences.currentOnboardingVersion + 1, forKey: Preferences.Keys.onboardingVersion)
        XCTAssertTrue(Preferences(defaults: defaults).hasCompletedOnboarding)
    }

    func testResettingAsksForTheTourAgain() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.hasCompletedOnboarding = true
        prefs.hasCompletedOnboarding = false
        XCTAssertFalse(prefs.hasCompletedOnboarding)
        XCTAssertFalse(Preferences(defaults: defaults).hasCompletedOnboarding)
    }

    func testASettingsPageToReopenIsReadOnce() {
        let defaults = makeDefaults()
        XCTAssertNil(Preferences(defaults: defaults).takeSettingsPageForRelaunch())
        Preferences(defaults: defaults).rememberSettingsPageForRelaunch(SettingsPage.permissions.rawValue)
        let relaunched = Preferences(defaults: defaults)
        XCTAssertEqual(relaunched.takeSettingsPageForRelaunch().flatMap(SettingsPage.init(rawValue:)), .permissions)
        XCTAssertNil(relaunched.takeSettingsPageForRelaunch(), "one shot")
        XCTAssertNil(Preferences(defaults: defaults).takeSettingsPageForRelaunch(), "and not on the launch after")
    }

    func testForgettingTheSettingsPage() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.rememberSettingsPageForRelaunch("permissions")
        prefs.rememberSettingsPageForRelaunch(nil)
        XCTAssertNil(Preferences(defaults: defaults).takeSettingsPageForRelaunch())
    }

    func testCurrentVersionIsTheNewTour() {
        XCTAssertGreaterThanOrEqual(Preferences.currentOnboardingVersion, 2)
    }
}

/// "Show Tabbit in the Dock".
@MainActor
final class DockPreferenceTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "DockPreferenceTests-\(UUID().uuidString)")!
    }

    func testOnByDefault() {
        XCTAssertTrue(Preferences(defaults: makeDefaults()).showInDock)
    }

    func testPersists() {
        let defaults = makeDefaults()
        Preferences(defaults: defaults).showInDock = false
        XCTAssertFalse(Preferences(defaults: defaults).showInDock)
        Preferences(defaults: defaults).showInDock = true
        XCTAssertTrue(Preferences(defaults: defaults).showInDock)
    }

    func testActivationPolicy() {
        XCTAssertEqual(DockPresence.policy(showInDock: true), .regular)
        XCTAssertEqual(DockPresence.policy(showInDock: false), .accessory)
    }

    func testAnOpenWindowAlwaysShowsInTheDock() {
        XCTAssertEqual(DockPresence.policy(showInDock: true, hasOpenWindow: false), .regular)
        XCTAssertEqual(DockPresence.policy(showInDock: true, hasOpenWindow: true), .regular)
        XCTAssertEqual(DockPresence.policy(showInDock: false, hasOpenWindow: true), .regular,
                       "Settings or the tour open: in the Dock with its menu bar, even with the setting off")
        XCTAssertEqual(DockPresence.policy(showInDock: false, hasOpenWindow: false), .accessory,
                       "last window closed: back to the menu bar only")
    }

    func testClosingHandsFocusOnOnlyWhenTabbitStillHasIt() {
        XCTAssertTrue(DockPresence.shouldHandOffFocus(becameAccessory: true, isActive: true, hasVisibleWindow: false))
        XCTAssertFalse(DockPresence.shouldHandOffFocus(becameAccessory: true, isActive: false, hasVisibleWindow: false),
                       "the user already went to another app: leave it in front")
        XCTAssertFalse(DockPresence.shouldHandOffFocus(becameAccessory: true, isActive: true, hasVisibleWindow: true))
        XCTAssertFalse(DockPresence.shouldHandOffFocus(becameAccessory: false, isActive: true, hasVisibleWindow: false),
                       "still a Dock app: nothing to hand on")
    }

    func testFloatingPanelsStayWhenTabbitHides() {
        // Closing the last window with the Dock icon off may hide Tabbit to hand focus on; suggestions and the
        // rewrite panels work over other apps and must not go with it.
        let overlay = OverlayPanel(rootView: Text("ghost"))
        XCTAssertFalse(overlay.canHide)
        let rewrite = RewritePanelWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 40), allowsKey: false)
        XCTAssertFalse(rewrite.canHide)
        overlay.close()
        rewrite.close()
    }

    func testWindowsDoNotTouchThePolicyInTheTestHost() {
        // `follow` never runs in a test host, so opening and closing windows leaves the policy alone.
        let before = NSApp.activationPolicy()
        let window = HostedWindow.make(title: "Test", size: CGSize(width: 200, height: 100), autosaveName: "",
                                       content: Text("Hi"))
        DockPresence.windowWillShow(window)
        DockPresence.windowDidClose()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(NSApp.activationPolicy(), before)
        window.close()
    }

    func testSearchFindsTheDockSetting() {
        let results = SettingsSearchIndex.search("dock")
        XCTAssertEqual(results.first?.title, "Show \(Brand.name) in the Dock")
        XCTAssertEqual(results.first?.page, .general)
        XCTAssertTrue(SettingsSearchIndex.search("menu bar").contains { $0.title == "Show \(Brand.name) in the Dock" })
        XCTAssertTrue(SettingsSearchIndex.search("tour").contains { $0.page == .about })
    }
}

/// Which window opens at launch and from the Dock icon.
final class LaunchWindowDecisionTests: XCTestCase {
    func testLaunch() {
        XCTAssertEqual(LaunchWindowDecision.decide(onboardingNeeded: true, launchedAsLoginItem: false), .onboarding)
        XCTAssertEqual(LaunchWindowDecision.decide(onboardingNeeded: true, launchedAsLoginItem: true), .onboarding,
                       "unfinished setup is shown even at login")
        XCTAssertEqual(LaunchWindowDecision.decide(onboardingNeeded: false, launchedAsLoginItem: false), .settings)
        XCTAssertEqual(LaunchWindowDecision.decide(onboardingNeeded: false, launchedAsLoginItem: true), .none,
                       "a login launch stays quiet in the menu bar")
    }

    func testSettingsOpenOnlyWhenTabbitComesToTheFrontSoonAfterLaunch() {
        XCTAssertTrue(LaunchWindowDecision.opensSettingsOnActivation(hasOpenWindow: false, secondsSinceLaunch: 0))
        XCTAssertTrue(LaunchWindowDecision.opensSettingsOnActivation(hasOpenWindow: false, secondsSinceLaunch: 1))
        XCTAssertFalse(LaunchWindowDecision.opensSettingsOnActivation(hasOpenWindow: true, secondsSinceLaunch: 0.2),
                       "a Shortcuts action already opened its own window")
        XCTAssertFalse(LaunchWindowDecision.opensSettingsOnActivation(
            hasOpenWindow: false, secondsSinceLaunch: LaunchWindowDecision.foregroundLaunchGrace + 1),
                       "brought forward much later: not the launch any more")
    }

    func testStartsAsAMenuBarAppSoTheDockIconNeverFlashes() {
        // LSUIElement: the Dock tile appears only when DockPresence switches to a regular app (setting on, or a
        // window opening), so with "Show in the Dock" off nothing flashes in and out at launch or login.
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool, true)
    }

    func testReopenFromTheDock() {
        XCTAssertEqual(LaunchWindowDecision.decideReopen(onboardingNeeded: true), .onboarding)
        XCTAssertEqual(LaunchWindowDecision.decideReopen(onboardingNeeded: false), .settings)
    }

    func testLoginItemLaunchEvent() {
        let openApp = AEEventID(kAEOpenApplication)
        let loginItem = OSType(keyAELaunchedAsLogInItem)
        XCTAssertTrue(LaunchContext.isLoginItemLaunch(eventID: openApp, propData: loginItem))
        XCTAssertFalse(LaunchContext.isLoginItemLaunch(eventID: openApp, propData: nil), "an ordinary launch")
        XCTAssertFalse(LaunchContext.isLoginItemLaunch(eventID: openApp, propData: OSType(keyAELaunchedAsServiceItem)))
        XCTAssertFalse(LaunchContext.isLoginItemLaunch(eventID: AEEventID(kAEReopenApplication), propData: loginItem))
    }

    func testLoginItemLaunchEventRoundTrip() {
        // The descriptor macOS sends: an 'oapp' event whose keyAEPropData is the enum 'lgit'.
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                           eventID: AEEventID(kAEOpenApplication),
                                           targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: keyAEPropData)
        XCTAssertTrue(LaunchContext.isLoginItemLaunch(eventID: event.eventID,
                                                      propData: event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue))
    }
}

/// The Dock app's menu bar and windows.
@MainActor
final class AppMenuTests: XCTestCase {
    /// SwiftUI builds the main menu shortly after launch; wait for it.
    private func mainMenu() throws -> NSMenu {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let menu = NSApp.mainMenu, menu.items.contains(where: { $0.title == "Edit" }) { return menu }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return try XCTUnwrap(NSApp.mainMenu)
    }

    private func items(_ menu: NSMenu?) -> [NSMenuItem] {
        menu?.items ?? []
    }

    func testAppMenu() throws {
        let appMenu = try XCTUnwrap(try mainMenu().items.first?.submenu)
        let titles = items(appMenu).map(\.title)
        XCTAssertTrue(titles.contains("About \(Brand.name)"))
        XCTAssertTrue(titles.contains("Show Welcome Tour"))
        XCTAssertTrue(titles.contains("Quit \(Brand.name)"))
        XCTAssertTrue(titles.contains("Hide \(Brand.name)"))
        XCTAssertTrue(titles.contains("Hide Others"))
        XCTAssertTrue(titles.contains("Show All"))

        let settingsItems = items(appMenu).filter { $0.title.hasPrefix("Settings") }
        XCTAssertEqual(settingsItems.count, 1, "one Settings item, for the one settings window")
        XCTAssertEqual(settingsItems.first?.keyEquivalent, ",")
        XCTAssertEqual(settingsItems.first?.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask), .command)
    }

    func testEditMenuKeepsTextFieldsWorking() throws {
        let edit = try XCTUnwrap(try mainMenu().items.first { $0.title == "Edit" }?.submenu)
        let actions = Set(items(edit).compactMap(\.action).map(NSStringFromSelector))
        for action in ["undo:", "redo:", "cut:", "copy:", "paste:", "selectAll:"] {
            XCTAssertTrue(actions.contains(action), "Edit menu has \(action)")
        }
    }

    func testWindowMenu() throws {
        let window = try XCTUnwrap(try mainMenu().items.first { $0.title == "Window" }?.submenu)
        let minimize = items(window).first { $0.title == "Minimize" }
        XCTAssertEqual(minimize?.keyEquivalent, "m")
        let close = items(window).first { $0.title == "Close" }
        XCTAssertEqual(close?.keyEquivalent, "w")
        XCTAssertNotNil(NSApp.windowsMenu, "open windows are listed in the Window menu")
    }

    func testCommandWClosesFromExactlyOneMenuItem() throws {
        func all(_ menu: NSMenu?) -> [NSMenuItem] {
            items(menu).flatMap { [$0] + all($0.submenu) }
        }
        let closers = all(try mainMenu()).filter {
            $0.keyEquivalent == "w"
                && $0.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
        }
        XCTAssertEqual(closers.count, 1, "one Close item: \(closers.map { "\($0.menu?.title ?? "?") › \($0.title)" })")
    }

    func testHostedWindowsBehaveLikeAppWindows() {
        let window = HostedWindow.make(title: "Test", size: CGSize(width: 200, height: 100), autosaveName: "",
                                       content: Text("Hi"))
        defer { window.close() }
        XCTAssertTrue(window.collectionBehavior.contains(.participatesInCycle), "Cmd-` cycles through it")
        XCTAssertTrue(window.collectionBehavior.contains(.moveToActiveSpace))
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenNone))
        XCTAssertFalse(window.isExcludedFromWindowsMenu)
        XCTAssertTrue(window.styleMask.contains(.miniaturizable))
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertFalse(window.isReleasedWhenClosed)
    }
}
