import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// The tour and Settings windows are exactly their designed size: the toolbar and traffic lights sit on top of the
/// content, with no empty band added above it. Windows here are never shown and use no autosave name, so nothing is
/// written to the app's defaults.
@MainActor
final class HostedWindowSizeTests: XCTestCase {
    private static let tour = OnboardingStage.size
    private static let settings = CGSize(width: 860, height: 640)
    /// The unified toolbar's height, the band older builds added on top of the content.
    private static let toolbarBand: CGFloat = 66

    private func make<V: View>(_ size: CGSize, _ content: V) -> NSWindow {
        let window = HostedWindow.make(title: "Test", size: size, autosaveName: "", content: content)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    /// Like the real root views: a fixed-size stage that draws under the title bar.
    private func stage(_ size: CGSize) -> some View {
        Color.orange.frame(width: size.width, height: size.height).ignoresSafeArea()
    }

    private func assertDesigned(_ window: NSWindow, _ size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(window.frame.size, size, "the window is the designed size", file: file, line: line)
        XCTAssertEqual(window.contentView?.frame.size, size, "the content fills it, title bar included",
                       file: file, line: line)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, size, file: file, line: line)
    }

    func testTheTourWindowHasNoExtraBand() {
        let window = make(Self.tour, stage(Self.tour))
        defer { window.close() }
        assertDesigned(window, Self.tour)
        XCTAssertNotEqual(window.frame.height, Self.tour.height + Self.toolbarBand)
    }

    func testTheRealTourViewKeepsTheWindowAtItsSize() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, name: "", isSnapshot: true)
        let window = make(Self.tour, OnboardingView(model: model))
        defer { window.close() }
        assertDesigned(window, Self.tour)
    }

    func testTheSettingsWindowHasNoExtraBand() {
        let window = make(Self.settings, stage(Self.settings))
        defer { window.close() }
        assertDesigned(window, Self.settings)
    }

    func testTheRealSettingsViewReachesTheBottomOfTheWindow() throws {
        let window = make(Self.settings, SettingsRootView(navigator: SettingsNavigator(start: .about)))
        defer { window.close() }
        assertDesigned(window, Self.settings)
        let view = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsHigh) / Self.settings.height
        // In the gap left of the sidebar, where only the canvas is drawn. Nothing drawn leaves the pixel clear.
        for fromBottom in [CGFloat(2), 10, 18, 40] {
            let y = Int((Self.settings.height - fromBottom) * scale)
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(4 * scale), y: y))
            XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.01, "empty \(fromBottom) pt above the bottom")
        }
    }

    func testContentThatWantsMoreRoomDoesNotGrowTheWindow() {
        // A view that respects the safe area would ask for the toolbar's height on top; the window must not grow.
        let window = make(Self.tour, Color.orange.frame(minWidth: Self.tour.width, minHeight: Self.tour.height))
        defer { window.close() }
        assertDesigned(window, Self.tour)
    }

    func testTrafficLightsSitInTheToolbarBandOnTopOfTheContent() throws {
        let window = make(Self.tour, stage(Self.tour))
        defer { window.close() }
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
        XCTAssertNotNil(window.toolbar)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        XCTAssertFalse(close.isHidden)
        let frame = try XCTUnwrap(close.superview).convert(close.frame, to: nil)
        XCTAssertGreaterThan(frame.minY, Self.tour.height - Self.toolbarBand, "in the top band")
        XCTAssertLessThanOrEqual(frame.maxY, Self.tour.height, "inside the window")
        XCTAssertEqual(window.contentLayoutRect.height, Self.tour.height - Self.toolbarBand, accuracy: 12,
                       "the toolbar overlaps the content instead of adding to it")
    }

    func testAnOldTallerSavedFrameShrinksBackKeepingItsTopLeft() {
        let window = make(Self.tour, stage(Self.tour))
        defer { window.close() }
        // What an older build saved for the tour: "540 411 720 586".
        window.setFrame(NSRect(x: 540, y: 411, width: 720, height: 586), display: false)
        XCTAssertEqual(window.frame.height, 586)
        HostedWindow.keepDesignedSize(window, size: Self.tour)
        XCTAssertEqual(window.frame.size, Self.tour)
        XCTAssertEqual(window.frame.minX, 540)
        XCTAssertEqual(window.frame.maxY, 411 + 586, "the top edge stays where the user left it")
    }

    func testAMatchingSavedFrameIsLeftAlone() {
        let window = make(Self.settings, stage(Self.settings))
        defer { window.close() }
        // The saved Settings frame: "470 388 860 640".
        let saved = NSRect(x: 470, y: 388, width: 860, height: 640)
        window.setFrame(saved, display: false)
        HostedWindow.keepDesignedSize(window, size: Self.settings)
        XCTAssertEqual(window.frame, saved)
    }

    func testASmallerSavedFrameGrowsBackToo() {
        let window = make(Self.tour, stage(Self.tour))
        defer { window.close() }
        window.setFrame(NSRect(x: 580, y: 478, width: 640, height: 520), display: false)
        HostedWindow.keepDesignedSize(window, size: Self.tour)
        XCTAssertEqual(window.frame.size, Self.tour)
        XCTAssertEqual(window.frame.maxY, 478 + 520)
    }
}
