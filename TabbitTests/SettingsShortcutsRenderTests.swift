import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// Writes review renders of the Shortcuts page (empty, a list, the editor with and without problems) and of a
/// shortcut's suggestion pill, light and dark, when TABBIT_SHORTCUTS_RENDER names a folder (pass it to
/// xcodebuild as TEST_RUNNER_TABBIT_SHORTCUTS_RENDER).
@MainActor
final class SettingsShortcutsRenderTests: XCTestCase {
    private static let pageSize = CGSize(width: 620, height: 640)

    func testWritesShortcutsRendersWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_SHORTCUTS_RENDER"] else {
            throw XCTSkip("set TABBIT_SHORTCUTS_RENDER=/some/folder to write Shortcuts page review PNGs")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let list = [
            TextShortcut(trigger: ";addr", expansion: "Alex Muster\nBahnhofstrasse 1\n8001 Zürich"),
            TextShortcut(trigger: ";sig", expansion: "Best wishes,\nAlex"),
            TextShortcut(trigger: ";today", expansion: "{date}"),
            TextShortcut(trigger: ";thanks-long", expansion: "Thank you so much for getting back to me so quickly, I really appreciate you taking the time."),
        ]
        var badDraft = TextShortcutEditing.Draft()
        badDraft.trigger = "addr"
        badDraft.triedToSave = true
        var duplicateDraft = TextShortcutEditing.Draft()
        duplicateDraft.trigger = ";SIG"
        duplicateDraft.expansion = "Cheers"

        let shots: [(String, [TextShortcut], TextShortcutEditing.Draft?)] = [
            ("empty", [], nil),
            ("list", list, nil),
            ("new-empty", list, TextShortcutEditing.Draft()),
            ("new-problems", list, badDraft),
            ("new-duplicate", list, duplicateDraft),
            ("edit-multiline", list, TextShortcutEditing.Draft(editing: list[0])),
        ]
        for (name, shortcuts, draft) in shots {
            let preferences = Preferences(defaults: UserDefaults(suiteName: "ShortcutsRender-\(UUID().uuidString)")!)
            preferences.textShortcuts = shortcuts
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let page = ShortcutsPage(preferences: preferences, draft: draft)
                    .frame(width: Self.pageSize.width, height: Self.pageSize.height)
                    .background(Theme.canvas)
                let data = try XCTUnwrap(Self.png(of: page, size: Self.pageSize, appearance: appearance), name)
                try data.write(to: url.appendingPathComponent("shortcuts-\(name)-\(suffix).png"))
            }
        }

        for scheme in [OverlayScheme.light, .dark] {
            let suffix = scheme == .light ? "light" : "dark"
            let view = SuggestionSample(scheme: scheme, preview: ShortcutPreview.text(list[0].expansion))
            let appearance: NSAppearance.Name = scheme == .light ? .aqua : .darkAqua
            // No AppKit controls here, and `cacheDisplay` mis-draws the pill's stroked capsule: SwiftUI draws it.
            let data = try XCTUnwrap(OnboardingRenderTests.png(of: view, size: SuggestionSample.size, appearance: appearance))
            try data.write(to: url.appendingPathComponent("shortcuts-suggestion-\(suffix).png"))
        }
    }

    /// Draws through a real hosting view at 2x, so the AppKit-backed text field and editor are drawn too
    /// (`ImageRenderer` leaves them out).
    static func png<V: View>(of view: V, size: CGSize, appearance: NSAppearance.Name) -> Data? {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI settle its first layout pass.
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}

/// A line being typed with a shortcut's suggestion after it, inline and as the floating pill.
private struct SuggestionSample: View {
    static let size = CGSize(width: 560, height: 200)
    let scheme: OverlayScheme
    let preview: String

    var body: some View {
        let ink = scheme == .dark ? Color(white: 0.92) : Color(white: 0.1)
        let metrics = OverlayMetrics(fontSize: 14, caretHeight: 18)
        let inlineWidth = TextMeasurer.width(of: preview, font: metrics.font)
        let pill = metrics.pill
        let pillWidth = min(TextMeasurer.width(of: preview, font: pill.font), pill.bubbleMaxTextWidth)
        let pillSize = pill.bubbleSize(textWidth: pillWidth)
        let margin = pill.bubbleShadowMargin
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 0) {
                Text(verbatim: "Please send it to ;addr")
                    .font(.system(size: 14))
                    .foregroundStyle(ink)
                Rectangle().fill(Color.accentColor).frame(width: 1.5, height: 17)
                OverlayContentView(content: OverlayContent(line: .ghost(preview), textWidth: inlineWidth, metrics: metrics,
                                                           scheme: scheme, style: .inline))
                    .frame(width: inlineWidth + 60, height: 18)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text(verbatim: "Please send it to ;addr")
                        .font(.system(size: 14))
                        .foregroundStyle(ink)
                    Rectangle().fill(Color.accentColor).frame(width: 1.5, height: 17)
                }
                OverlayContentView(content: OverlayContent(line: .ghost(preview), textWidth: pillWidth, metrics: pill,
                                                           scheme: scheme, style: .bubble))
                    .frame(width: pillSize.width + 2 * margin, height: pillSize.height + 2 * margin)
                    .padding(.leading, -margin)
            }
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.11) : Color.white)
    }
}
