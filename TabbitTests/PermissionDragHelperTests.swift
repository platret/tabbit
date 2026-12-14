import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// The drag-to-allow card: when it shows, where it sits, what a drag carries, and when it goes away.
final class PermissionDragHelperRulesTests: XCTestCase {
    func testPlanFollowsWhatTheRequestDid() {
        XCTAssertEqual(PermissionDragHelperRules.plan(after: .alreadyGranted), .none)
        XCTAssertEqual(PermissionDragHelperRules.plan(after: .openedSystemSettings), .showNow)
        XCTAssertEqual(PermissionDragHelperRules.plan(after: .showedSystemPrompt), .showWhenSystemSettingsOpens)
    }

    func testStaysWhileWaiting() {
        let start = Date()
        XCTAssertNil(PermissionDragHelperRules.dismissal(granted: false, shownAt: start,
                                                         now: start.addingTimeInterval(60), ownerWindowOpen: true))
    }

    func testGoesOnceThePermissionIsOn() {
        let start = Date()
        XCTAssertEqual(PermissionDragHelperRules.dismissal(granted: true, shownAt: start, now: start,
                                                           ownerWindowOpen: true), .granted)
    }

    func testGrantedWinsOverEverythingElse() {
        let start = Date()
        XCTAssertEqual(PermissionDragHelperRules.dismissal(granted: true, shownAt: start,
                                                           now: start.addingTimeInterval(3600), ownerWindowOpen: false),
                       .granted)
    }

    func testGoesWhenTheAskingWindowCloses() {
        let start = Date()
        XCTAssertEqual(PermissionDragHelperRules.dismissal(granted: false, shownAt: start, now: start,
                                                           ownerWindowOpen: false), .ownerWindowClosed)
    }

    func testGivesUpAfterFiveMinutes() {
        let start = Date()
        XCTAssertEqual(PermissionDragHelperRules.lifetime, 300)
        XCTAssertNil(PermissionDragHelperRules.dismissal(granted: false, shownAt: start,
                                                         now: start.addingTimeInterval(299), ownerWindowOpen: true))
        XCTAssertEqual(PermissionDragHelperRules.dismissal(granted: false, shownAt: start,
                                                           now: start.addingTimeInterval(300), ownerWindowOpen: true),
                       .timedOut)
    }
}

final class PermissionDragHelperLayoutTests: XCTestCase {
    private let size = CGSize(width: 384, height: 88)

    func testSitsCentredJustAboveTheDock() {
        // A 1512 × 982 screen with the Dock at the bottom (70 pt) and the menu bar (33 pt).
        let visible = CGRect(x: 0, y: 70, width: 1512, height: 879)
        let frame = PermissionDragHelperLayout.frame(size: size, visibleFrame: visible)
        XCTAssertEqual(frame.size, size)
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
        XCTAssertEqual(frame.minY, 70 + PermissionDragHelperLayout.bottomMargin)
        XCTAssertTrue(visible.contains(frame))
    }

    func testFollowsTheScreenItIsGiven() {
        // A second screen to the left of the main one, Dock on the left side of it.
        let visible = CGRect(x: -1920 + 64, y: 0, width: 1920 - 64, height: 1055)
        let frame = PermissionDragHelperLayout.frame(size: size, visibleFrame: visible)
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
        XCTAssertEqual(frame.minY, PermissionDragHelperLayout.bottomMargin)
        XCTAssertTrue(visible.contains(frame))
    }

    func testANarrowScreenKeepsTheCardOnScreenFromTheLeft() {
        let visible = CGRect(x: 100, y: 50, width: 300, height: 600)
        let frame = PermissionDragHelperLayout.frame(size: size, visibleFrame: visible)
        XCTAssertEqual(frame.minX, 100)
    }

    func testLandsOnWholePoints() {
        let visible = CGRect(x: 0, y: 0, width: 1001, height: 700)
        let frame = PermissionDragHelperLayout.frame(size: size, visibleFrame: visible)
        XCTAssertEqual(frame.minX, frame.minX.rounded())
    }

    func testSlidesInFromJustBelow() {
        let frame = CGRect(x: 500, y: 92, width: 384, height: 88)
        let start = PermissionDragHelperLayout.offscreenFrame(for: frame)
        XCTAssertEqual(start.size, frame.size)
        XCTAssertEqual(start.minX, frame.minX)
        XCTAssertEqual(start.minY, frame.minY - PermissionDragHelperLayout.slideDistance)
        XCTAssertGreaterThan(PermissionDragHelperLayout.slideDistance, 0)
    }

    func testQuartzWindowRectsFlipIntoCocoa() {
        // A 700 pt tall window 100 pt below the top of a 982 pt main screen.
        let cocoa = PermissionDragHelperLayout.cocoaRect(fromQuartz: CGRect(x: 40, y: 100, width: 800, height: 700),
                                                        mainScreenHeight: 982)
        XCTAssertEqual(cocoa, CGRect(x: 40, y: 182, width: 800, height: 700))
    }

    func testPicksTheScreenShowingMostOfTheWindow() {
        let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let window = CGRect(x: -300, y: 200, width: 800, height: 600) // 300 pt on the left screen, 500 on main
        XCTAssertEqual(PermissionDragHelperLayout.screenIndex(showingMostOf: window, screenFrames: [main, left]), 0)
        let mostlyLeft = CGRect(x: -700, y: 200, width: 800, height: 600)
        XCTAssertEqual(PermissionDragHelperLayout.screenIndex(showingMostOf: mostlyLeft, screenFrames: [main, left]), 1)
    }

    func testNoScreenWhenTheWindowIsOffEveryScreen() {
        let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertNil(PermissionDragHelperLayout.screenIndex(showingMostOf: CGRect(x: 5000, y: 0, width: 10, height: 10),
                                                            screenFrames: [main]))
        XCTAssertNil(PermissionDragHelperLayout.screenIndex(showingMostOf: .zero, screenFrames: []))
    }
}

final class PermissionDragPayloadTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() {
        super.setUp()
        pasteboard = NSPasteboard(name: NSPasteboard.Name("app.tabbit.tests.drag.\(UUID().uuidString)"))
        pasteboard.clearContents()
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        pasteboard = nil
        super.tearDown()
    }

    func testADragCarriesTheAppBundleAsAFileURL() throws {
        XCTAssertTrue(pasteboard.writeObjects([PermissionDragPayload.writer()]))
        let string = try XCTUnwrap(pasteboard.string(forType: .fileURL))
        let url = try XCTUnwrap(URL(string: string))
        XCTAssertTrue(url.isFileURL)
        XCTAssertEqual(url.standardizedFileURL.path, Bundle.main.bundleURL.standardizedFileURL.path)
        XCTAssertEqual(url.pathExtension, "app")
    }

    func testReadsBackAsExactlyOneURL() throws {
        let bundle = URL(fileURLWithPath: "/Applications/Tabbit.app", isDirectory: true)
        pasteboard.writeObjects([PermissionDragPayload.writer(for: bundle)])
        let urls = try XCTUnwrap(pasteboard.readObjects(forClasses: [NSURL.self],
                                                        options: [.urlReadingFileURLsOnly: true]) as? [URL])
        XCTAssertEqual(urls.map(\.standardizedFileURL.path), ["/Applications/Tabbit.app"])
    }

    func testAlsoOffersTheOlderFileNamesType() {
        pasteboard.writeObjects([PermissionDragPayload.writer()])
        let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        XCTAssertTrue(pasteboard.types?.contains(filenames) ?? false)
    }

    func testTheDropCanBeACopyOrALink() {
        XCTAssertTrue(PermissionDragPayload.operations.contains(.copy))
        XCTAssertTrue(PermissionDragPayload.operations.contains(.link))
        XCTAssertTrue(PermissionDragPayload.operations.contains(.generic))
        XCTAssertFalse(PermissionDragPayload.operations.contains(.delete))
        XCTAssertFalse(PermissionDragPayload.operations.contains(.move))
    }
}

final class PermissionDragHelperMotionAndCopyTests: XCTestCase {
    func testNudgesAFewTimesThenRests() {
        let times = PermissionDragHelperMotion.nudgeTimes
        XCTAssertEqual(times.count, PermissionDragHelperMotion.nudgeCount)
        XCTAssertGreaterThan(times.first ?? 0, 0)
        XCTAssertEqual(times, times.sorted())
        XCTAssertLessThan(times.last ?? .infinity, 30, "the icon stops nudging well before the card gives up")
        XCTAssertGreaterThanOrEqual(PermissionDragHelperMotion.nudgeInterval, 2)
    }

    func testWordsNameThePermissionAndStayShort() {
        for kind in PermissionKind.allCases {
            for phase in [PermissionDragHelperPhase.waiting, .dropped, .granted] {
                for listed in [false, true] {
                    let headline = PermissionDragHelperCopy.headline(phase, listed: listed)
                    let detail = PermissionDragHelperCopy.detail(phase, kind: kind, listed: listed)
                    XCTAssertFalse(headline.isEmpty)
                    XCTAssertLessThanOrEqual(headline.count, 32, headline)
                    XCTAssertLessThanOrEqual(detail.count, 64, detail)
                    XCTAssertTrue(detail.contains(kind.title), detail)
                }
            }
        }
        XCTAssertEqual(PermissionDragHelperCopy.headline(.waiting), "Drag me into the list above")
    }

    func testAfterMacOSsPromptTheCardLeadsWithTheSwitch() {
        // The prompt already put Tabbit in the list, switch off: flipping it is the real step, the drag the backup.
        XCTAssertTrue(PermissionDragHelperRules.probablyListed(after: .showedSystemPrompt))
        XCTAssertFalse(PermissionDragHelperRules.probablyListed(after: .openedSystemSettings))
        XCTAssertFalse(PermissionDragHelperRules.probablyListed(after: .alreadyGranted))
        XCTAssertEqual(PermissionDragHelperCopy.headline(.waiting, listed: true), "Switch me on in the list above")
        XCTAssertEqual(PermissionDragHelperCopy.detail(.waiting, kind: .accessibility, listed: true),
                       "For Accessibility. Not in the list? Drag me in.")
        XCTAssertEqual(PermissionDragHelperCopy.detail(.waiting, kind: .accessibility, listed: false),
                       "For Accessibility. Already in the list? Just switch it on.")
        XCTAssertEqual(PermissionDragHelperCopy.headline(.dropped, listed: true),
                       PermissionDragHelperCopy.headline(.dropped, listed: false), "after a drop both read the same")
    }

    func testTheIconsVoiceOverLabelFollowsTheCard() {
        XCTAssertTrue(PermissionDragHelperCopy.iconLabel(.waiting).contains("Drag it"))
        XCTAssertTrue(PermissionDragHelperCopy.iconLabel(.dropped).contains("Already added"))
        XCTAssertFalse(PermissionDragHelperCopy.iconLabel(.dropped).contains("Drag"))
        XCTAssertNotEqual(PermissionDragHelperCopy.iconLabel(.granted), PermissionDragHelperCopy.iconLabel(.waiting))
    }

    func testOnlyScreenRecordingLeavesWithSystemSettings() {
        XCTAssertTrue(PermissionDragHelperRules.leavesWithSystemSettings(.screenRecording))
        XCTAssertFalse(PermissionDragHelperRules.leavesWithSystemSettings(.accessibility))
        XCTAssertFalse(PermissionDragHelperRules.leavesWithSystemSettings(.inputMonitoring))
    }

    func testLooksForSystemSettingsForAboutTwoSeconds() {
        let total = PermissionDragHelperRules.placementRetryInterval * Double(PermissionDragHelperRules.placementAttempts)
        XCTAssertGreaterThanOrEqual(total, 1.5)
        XCTAssertLessThanOrEqual(total, 3)
    }
}

/// The controller, with permissions read from a fake and the card kept off screen.
@MainActor
final class PermissionDragHelperControllerTests: XCTestCase {
    private final class FakeSwitches {
        var on: Set<PermissionKind> = []
    }

    private var switches: FakeSwitches!
    private var permissions: PermissionsCenter!
    private var helper: PermissionDragHelper!

    override func setUp() {
        super.setUp()
        let switches = FakeSwitches()
        self.switches = switches
        let defaults = UserDefaults(suiteName: "PermissionDragHelperControllerTests-\(UUID().uuidString)")!
        permissions = PermissionsCenter(defaults: defaults, read: { switches.on.contains($0) })
        helper = PermissionDragHelper(ordersFront: false)
    }

    override func tearDown() {
        helper.hide()
        helper = nil
        permissions = nil
        switches = nil
        super.tearDown()
    }

    func testNothingToShowWhenAlreadyOn() {
        switches.on = [.accessibility]
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        XCTAssertFalse(helper.isShowing)
        XCTAssertNil(helper.kind)
    }

    func testShowsForThePermissionAsked() {
        helper.show(for: .inputMonitoring, from: nil, permissions: permissions)
        XCTAssertTrue(helper.isShowing)
        XCTAssertEqual(helper.kind, .inputMonitoring)
        XCTAssertEqual(helper.phase, .waiting)
    }

    func testANewRequestReplacesTheCard() {
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        helper.show(for: .inputMonitoring, from: nil, permissions: permissions)
        XCTAssertTrue(helper.isShowing)
        XCTAssertEqual(helper.kind, .inputMonitoring)
    }

    func testClosingTakesItAway() {
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        helper.hide()
        XCTAssertFalse(helper.isShowing)
        XCTAssertEqual(helper.lastDismissal, .closedByUser)
    }

    func testTimesOut() {
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        helper.evaluate(now: Date().addingTimeInterval(PermissionDragHelperRules.lifetime + 1))
        XCTAssertFalse(helper.isShowing)
        XCTAssertEqual(helper.lastDismissal, .timedOut)
    }

    func testOtherPermissionsDoNotDismissIt() {
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        switches.on = [.inputMonitoring, .screenRecording]
        permissions.refresh()
        helper.evaluate()
        XCTAssertTrue(helper.isShowing)
        XCTAssertEqual(helper.phase, .waiting)
    }

    func testSaysAllSetThenLeavesOnceGranted() {
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        switches.on = [.accessibility]
        permissions.refresh()
        helper.evaluate()
        XCTAssertTrue(helper.isShowing, "stays a moment so the user sees it worked")
        XCTAssertEqual(helper.phase, .granted)

        let gone = expectation(description: "card leaves")
        DispatchQueue.main.asyncAfter(deadline: .now() + PermissionDragHelperRules.grantedLinger + 0.3) { gone.fulfill() }
        wait(for: [gone], timeout: 5)
        XCTAssertFalse(helper.isShowing)
        XCTAssertEqual(helper.lastDismissal, .granted)
    }

    func testClosingTheAskingWindowTakesItAway() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        helper.show(for: .accessibility, from: window, permissions: permissions)
        XCTAssertTrue(helper.isShowing)
        window.close()
        XCTAssertFalse(helper.isShowing)
        XCTAssertEqual(helper.lastDismissal, .ownerWindowClosed)
    }

    func testTheCardHasItsRealSize() throws {
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        let frame = try XCTUnwrap(helper.panelFrame)
        XCTAssertEqual(frame.width, PermissionDragHelperLayout.width, accuracy: 1)
        XCTAssertGreaterThan(frame.height, 60, "tall enough for the icon and two lines of text")
        XCTAssertLessThan(frame.height, 200)
    }

    func testLeavingTheAskingScreenTakesItAway() {
        helper.show(for: .accessibility, from: nil, permissions: permissions, source: .tour)
        helper.ownerLeft(.tour)
        XCTAssertFalse(helper.isShowing)
        XCTAssertEqual(helper.lastDismissal, .ownerLeft)
    }

    func testLeavingAnotherScreenLeavesItUp() {
        helper.show(for: .accessibility, from: nil, permissions: permissions, source: .tour)
        helper.ownerLeft(.settingsGeneral)
        helper.ownerLeft(.settingsPermissions)
        XCTAssertTrue(helper.isShowing)
    }

    func testLeavingTheAskingScreenForgetsAnArmedRequest() {
        helper.showWhenSystemSettingsOpens(for: .inputMonitoring, from: nil, permissions: permissions,
                                           source: .settingsPermissions)
        XCTAssertTrue(helper.isArmed)
        helper.ownerLeft(.tour)
        XCTAssertTrue(helper.isArmed, "another screen leaving changes nothing")
        helper.ownerLeft(.settingsPermissions)
        XCTAssertFalse(helper.isArmed)
    }

    func testAScreenRecordingCardGoesOnceTheUserLeavesSystemSettings() {
        helper.show(for: .screenRecording, from: nil, permissions: permissions, source: .settingsGeneral)
        helper.systemSettingsWentBack()
        XCTAssertFalse(helper.isShowing)
        XCTAssertEqual(helper.lastDismissal, .systemSettingsLeft)
    }

    func testOtherCardsStayWhenTheUserLeavesSystemSettings() {
        helper.show(for: .accessibility, from: nil, permissions: permissions, source: .tour)
        helper.systemSettingsWentBack()
        XCTAssertTrue(helper.isShowing, "Accessibility turns on live; the card can still say All set")
    }

    func testTheHelperPanelSurvivesHidingTabbit() throws {
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        XCTAssertTrue(helper.isShowing)
        // Built off screen in tests; the property is what matters.
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "\(Brand.name) permission helper" })
        XCTAssertFalse(panel.canHide)
    }

    func testAnArmedRequestShowsNothingYet() {
        helper.showWhenSystemSettingsOpens(for: .accessibility, from: nil, permissions: permissions)
        XCTAssertFalse(helper.isShowing)
    }

    func testShowingDirectlyForgetsAnArmedRequest() {
        helper.showWhenSystemSettingsOpens(for: .accessibility, from: nil, permissions: permissions)
        helper.show(for: .inputMonitoring, from: nil, permissions: permissions)
        XCTAssertEqual(helper.kind, .inputMonitoring)
    }
}

/// Review renders of the card, written with the onboarding ones when TABBIT_RENDER_ONBOARDING=1.
@MainActor
final class PermissionDragHelperRenderTests: XCTestCase {
    func testWritesHelperRendersWhenAsked() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TABBIT_RENDER_ONBOARDING"] == "1" else {
            throw XCTSkip("set TABBIT_RENDER_ONBOARDING=1 to write permission helper review PNGs")
        }
        let folder = URL(fileURLWithPath: environment["TABBIT_RENDER_ONBOARDING_DIR"]
                         ?? (NSTemporaryDirectory() + "tabbit-onboarding/after"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let icon = Self.flattened(NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath), side: 112)
        let shots: [(String, PermissionKind, PermissionDragHelperPhase, Bool)] = [
            ("helper-accessibility-waiting", .accessibility, .waiting, false),
            ("helper-accessibility-after-prompt", .accessibility, .waiting, true),
            ("helper-input-monitoring-waiting", .inputMonitoring, .waiting, false),
            ("helper-input-monitoring-dropped", .inputMonitoring, .dropped, false),
            ("helper-accessibility-granted", .accessibility, .granted, false),
        ]
        for (name, kind, phase, listed) in shots {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let state = PermissionDragHelperState(kind: kind, phase: phase, listed: listed)
                let card = PermissionDragHelperView(state: state,
                                                    icon: icon, snapshot: true)
                let view = card
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)
                let data = try XCTUnwrap(OnboardingRenderTests.png(of: view, size: CGSize(width: 460, height: 150),
                                                                   appearance: appearance), name)
                try data.write(to: folder.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
    }

    /// The app icon as one plain sRGB bitmap. Handed to ImageRenderer as is, its wide-gamut layers switch the whole
    /// render to another colour space and the PNG comes out greyed. The live card draws through AppKit and is fine.
    private static func flattened(_ image: NSImage, side: Int) -> NSImage {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
            .retagging(with: .sRGB) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        let flat = NSImage(size: NSSize(width: side / 2, height: side / 2))
        flat.addRepresentation(rep)
        return flat
    }
}
