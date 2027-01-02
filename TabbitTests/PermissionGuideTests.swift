import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// Window sizes as macOS 27.3 (26C62) reports them.
final class PermissionGuideRulesTests: XCTestCase {
    private let main = CGRect(x: 1040, y: 249, width: 740, height: 625)
    private let choose = CGRect(x: 1140, y: 392, width: 540, height: 338)
    private let review = CGRect(x: 1140, y: 301, width: 540, height: 752)
    private let confirm = CGRect(x: 1280, y: 417, width: 260, height: 289)

    func testEachSheetIsItsStep() {
        XCTAssertEqual(PermissionGuideRules.step(windows: []), .add)
        XCTAssertEqual(PermissionGuideRules.step(windows: [main]), .add)
        XCTAssertEqual(PermissionGuideRules.step(windows: [choose, main]), .choose)
        XCTAssertEqual(PermissionGuideRules.step(windows: [review, main]), .review)
        XCTAssertEqual(PermissionGuideRules.step(windows: [confirm, main]), .confirm)
        XCTAssertEqual(PermissionGuideRules.step(windows: [review, confirm, main]), .confirm, "the prompt is on top")
    }

    func testATallSheetIsNeverTakenForTheSettingsWindow() {
        let tall = CGRect(x: 1140, y: 50, width: 540, height: 937)
        XCTAssertGreaterThan(tall.width * tall.height, main.width * main.height)
        XCTAssertEqual(PermissionGuideRules.mainWindow(of: [tall, main]), main)
        XCTAssertEqual(PermissionGuideRules.step(windows: [tall, main]), .review)
    }

    /// Over the smallest System Settings window the five lines get a sheet lower than 500 pt.
    func testASmallSettingsWindowStillGetsToTheFiveLines() {
        let small = CGRect(x: 1040, y: 597, width: 740, height: 470)
        let choose = CGRect(x: 1140, y: 663, width: 540, height: 338)
        let wordierChoose = CGRect(x: 1140, y: 645, width: 540, height: 374)
        let loading = CGRect(x: 1140, y: 649, width: 540, height: 395)
        let review = CGRect(x: 1140, y: 649, width: 540, height: 440)
        XCTAssertEqual(PermissionGuideRules.step(windows: [choose, small]), .choose)
        XCTAssertEqual(PermissionGuideRules.step(windows: [wordierChoose, small]), .choose)
        XCTAssertEqual(PermissionGuideRules.step(windows: [loading, small]), .review)
        XCTAssertEqual(PermissionGuideRules.step(windows: [review, small]), .review)
    }

    func testStandsBesideSystemSettingsWithoutCoveringIt() {
        let screen = CGRect(x: 0, y: 70, width: 1512, height: 879)
        let size = CGSize(width: PermissionGuideLayout.width, height: 400)
        let centred = CGRect(x: 386, y: 200, width: 740, height: 625)
        let right = PermissionGuideLayout.frame(size: size, beside: centred, visibleFrame: screen)
        XCTAssertEqual(right.minX, centred.maxX + PermissionGuideLayout.gap)
        XCTAssertEqual(right.maxY, centred.maxY)

        let atTheRight = CGRect(x: 760, y: 200, width: 740, height: 625)
        let left = PermissionGuideLayout.frame(size: size, beside: atTheRight, visibleFrame: screen)
        XCTAssertEqual(left.maxX, atTheRight.minX - PermissionGuideLayout.gap)
    }

    func testAlwaysStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 600)
        for window in [CGRect(x: 130, y: -200, width: 740, height: 625), CGRect(x: 0, y: 300, width: 740, height: 625),
                       CGRect(x: 260, y: 0, width: 740, height: 625)] {
            let frame = PermissionGuideLayout.frame(size: CGSize(width: 316, height: 500), beside: window, visibleFrame: screen)
            XCTAssertTrue(screen.contains(frame), "\(frame)")
        }
    }

    func testOnlyScreenRecordingStillPrompts() {
        XCTAssertTrue(PermissionsCenter.asksSilently(.accessibility, hasOverrideList: true))
        XCTAssertTrue(PermissionsCenter.asksSilently(.inputMonitoring, hasOverrideList: true))
        XCTAssertFalse(PermissionsCenter.asksSilently(.screenRecording, hasOverrideList: true))
        for kind in PermissionKind.allCases {
            XCTAssertFalse(PermissionsCenter.asksSilently(kind, hasOverrideList: false), "older macOS keeps its prompts")
        }
    }

    func testTheSmallCardNeverAsksForADragOnNewMacOS() {
        for kind in [PermissionKind.inputMonitoring, .screenRecording] {
            for listed in [false, true] {
                let words = PermissionDragHelperCopy.headline(.waiting, listed: listed, canDrag: false)
                    + PermissionDragHelperCopy.detail(.waiting, kind: kind, listed: listed, canDrag: false)
                XCTAssertFalse(words.lowercased().contains("drag"), words)
            }
        }
    }
}

@MainActor
final class PermissionGuideControllerTests: XCTestCase {
    private final class FakeMac {
        var on: Set<PermissionKind> = []
        var limited = false
    }

    private func make() -> (PermissionDragHelper, PermissionsCenter, FakeMac) {
        let mac = FakeMac()
        let defaults = UserDefaults(suiteName: "PermissionGuideControllerTests-\(UUID().uuidString)")!
        let permissions = PermissionsCenter(defaults: defaults, hasOverrideList: true,
                                            read: { mac.on.contains($0) }, readLimited: { mac.limited })
        return (PermissionDragHelper(ordersFront: false), permissions, mac)
    }

    func testAccessibilityGetsTheGuideAndGrowsForTheFiveLines() throws {
        let (helper, permissions, _) = make()
        defer { helper.hide() }
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        let main = CGRect(x: 0, y: 0, width: 740, height: 625)
        let first = try XCTUnwrap(helper.panelFrame)
        XCTAssertEqual(first.width, PermissionGuideLayout.width, accuracy: 1)
        helper.updateGuide(windows: [main, CGRect(x: 100, y: 50, width: 540, height: 752)])
        let review = try XCTUnwrap(helper.panelFrame)
        XCTAssertGreaterThan(review.height, first.height)
        XCTAssertEqual(review.maxY, first.maxY, accuracy: 1, "the top edge stays")
        XCTAssertLessThan(review.height, 560, "fits a small screen")
    }

    func testInputMonitoringKeepsTheSmallCard() throws {
        let (helper, permissions, _) = make()
        defer { helper.hide() }
        helper.show(for: .inputMonitoring, from: nil, permissions: permissions)
        XCTAssertEqual(try XCTUnwrap(helper.panelFrame).width, PermissionDragHelperLayout.width, accuracy: 1)
    }

    func testChooseAppsIsNotAGrant() {
        let (helper, permissions, mac) = make()
        defer { helper.hide() }
        helper.show(for: .accessibility, from: nil, permissions: permissions)
        mac.limited = true
        permissions.refresh()
        helper.evaluate()
        XCTAssertTrue(permissions.isLimitedToChosenApps)
        XCTAssertFalse(permissions.accessibility)
        XCTAssertEqual(helper.phase, .waiting)

        mac.limited = false
        mac.on = [.accessibility]
        permissions.refresh()
        helper.evaluate()
        XCTAssertEqual(helper.phase, .granted)
    }

    func testWritesGuideRendersWhenAsked() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TABBIT_RENDER_ONBOARDING"] == "1" else {
            throw XCTSkip("set TABBIT_RENDER_ONBOARDING=1 to write permission guide review PNGs")
        }
        AppLanguageRenderTests.useAskedLanguage(in: self)
        let folder = URL(fileURLWithPath: environment["TABBIT_RENDER_ONBOARDING_DIR"]
                         ?? (NSTemporaryDirectory() + "tabbit-onboarding/after"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let icon = PermissionDragHelperRenderTests.flattened(NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath), side: 112)
        var shots = PermissionGuideStep.allCases.map {
            ("guide-step-\($0.number)", PermissionDragHelperState(kind: .accessibility, hasOverrideList: true, step: $0))
        }
        shots.append(("guide-choose-apps", .init(kind: .accessibility, hasOverrideList: true, isLimited: true)))
        shots.append(("guide-done", .init(kind: .accessibility, phase: .granted, hasOverrideList: true)))
        for (name, state) in shots {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = PermissionGuideView(state: state, icon: icon, snapshot: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)
                let data = try XCTUnwrap(OnboardingRenderTests.png(of: view, size: CGSize(width: 380, height: 540),
                                                                   appearance: appearance), name)
                try data.write(to: folder.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
    }
}
