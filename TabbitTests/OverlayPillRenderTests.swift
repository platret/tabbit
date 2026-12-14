import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// Renders the pill offscreen at 2x. The renders are checked for size, for actually drawing the capsule (on a
/// mid-grey page, which neither fill matches) and for the shadow fading out inside the panel; with
/// `TABBIT_RENDER_DIR` set (pass `TEST_RUNNER_TABBIT_RENDER_DIR=<dir>` to xcodebuild) they are also
/// written there as PNGs for visual review.
@MainActor
final class OverlayPillRenderTests: XCTestCase {
    private struct Case {
        var name: String
        var scheme: OverlayScheme
        var typed: String
        var line: OverlayContent.Line
    }

    private let cases: [Case] = [
        Case(name: "pill-light-short", scheme: .light, typed: "I", line: .ghost("t can be useful")),
        Case(name: "pill-dark-short", scheme: .dark, typed: "I", line: .ghost("t can be useful")),
        Case(name: "pill-light-long", scheme: .light, typed: "Thanks", line: .ghost(
            " for sending the notes from Monday, I will go through them tonight and get back to you with questions")),
        Case(name: "pill-dark-long", scheme: .dark, typed: "Thanks", line: .ghost(
            " for sending the notes from Monday, I will go through them tonight and get back to you with questions")),
        Case(name: "pill-light-typo", scheme: .light, typed: "",
             line: .typo(CharacterDiff.segments(from: "recieve", to: "receive"))),
        Case(name: "pill-dark-typo", scheme: .dark, typed: "",
             line: .typo(CharacterDiff.segments(from: "recieve", to: "receive"))),
    ]

    func testPillRendersForEveryCase() throws {
        let directory = ProcessInfo.processInfo.environment["TABBIT_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        if let directory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        for item in cases {
            let content = pillContent(item)
            let size = OverlayLayout.pillPanelFrame(
                CGRect(origin: .zero, size: content.metrics.bubbleSize(textWidth: content.textWidth)),
                metrics: content.metrics).size
            let page = item.scheme == .dark ? Color(white: 0.12) : Color(white: 0.96)
            let image = try XCTUnwrap(render(pill(content, size: size, on: page)), item.name)

            XCTAssertEqual(CGFloat(image.width), size.width * 2, accuracy: 2, item.name)
            XCTAssertEqual(CGFloat(image.height), size.height * 2, accuracy: 2, item.name)

            // On mid-grey the capsule's fill (sampled in its left padding, clear of the text) is far lighter in
            // light mode and darker in dark mode than the panel's corner, where the page shows through.
            let grey = try XCTUnwrap(render(pill(content, size: size, on: Color(white: 0.5))), item.name)
            let inside = Int((content.metrics.bubbleShadowMargin + 5) * 2)
            let centre = try XCTUnwrap(luminance(grey, x: inside, y: grey.height / 2), item.name)
            let corner = try XCTUnwrap(luminance(grey, x: 2, y: 2), item.name)
            if item.scheme == .light {
                XCTAssertGreaterThan(centre, corner + 0.3, item.name)
            } else {
                XCTAssertLessThan(centre, corner - 0.1, item.name)
            }

            // The shadow has faded out before the panel's bottom edge, so no straight edge shows under the pill.
            let pageLuminance = try XCTUnwrap(luminance(image, x: 2, y: 2), item.name)
            let bottom = try XCTUnwrap(luminance(image, x: image.width / 2, y: image.height - 1), item.name)
            XCTAssertEqual(bottom, pageLuminance, accuracy: 2.5 / 255, item.name)

            if let directory {
                try write(image, to: directory.appendingPathComponent("\(item.name).png"))
            }
        }

        if let directory {
            for scheme in [OverlayScheme.light, .dark] {
                let name = scheme == .light ? "context-light" : "context-dark"
                let image = try XCTUnwrap(render(PillInContext(scheme: scheme, content: pillContent(cases[scheme == .light ? 0 : 1]))))
                try write(image, to: directory.appendingPathComponent("\(name).png"))
            }
        }
    }

    // MARK: Helpers

    private func pill(_ content: OverlayContent, size: CGSize, on page: Color) -> some View {
        OverlayContentView(content: content)
            .frame(width: size.width, height: size.height)
            .background(page)
    }

    /// The pill's content as the controller builds it: long completions cut at a word, typo fixes without
    /// the removed letters.
    private func pillContent(_ item: Case) -> OverlayContent {
        let metrics = OverlayMetrics(fontSize: 14, caretHeight: 18).pill
        let maxTextWidth = metrics.bubbleMaxTextWidth
        let line: OverlayContent.Line
        let text: String
        switch item.line {
        case .ghost(let ghost):
            let fitted = SuggestionPill.fitted(ghost, after: item.typed, font: metrics.font, maxWidth: maxTextWidth)
            line = .ghost(fitted)
            text = item.typed + fitted
        case .typo(let segments):
            let kept = segments.filter { $0.kind != .removed }
            line = .typo(kept)
            text = kept.map(\.text).joined()
        }
        return OverlayContent(
            line: line,
            textWidth: min(TextMeasurer.width(of: text, font: metrics.font), maxTextWidth),
            metrics: metrics,
            scheme: item.scheme,
            style: .bubble,
            typedPrefix: item.typed
        )
    }

    private func render<V: View>(_ view: V) -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.cgImage
    }

    private func luminance(_ image: CGImage, x: Int, y: Int) -> CGFloat? {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
    }

    private func write(_ image: CGImage, to url: URL) throws {
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}

/// A mock page with the pill under the word being typed, for reviewing the pill in place.
private struct PillInContext: View {
    let scheme: OverlayScheme
    let content: OverlayContent

    var body: some View {
        let ink = scheme == .dark ? Color(white: 0.92) : Color(white: 0.1)
        let pillSize = content.metrics.bubbleSize(textWidth: content.textWidth)
        let margin = content.metrics.bubbleShadowMargin
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "Notes from Monday")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.bottom, 10)
            Text(verbatim: "We looked at the new onboarding and the first-run checklist.")
                .font(.system(size: 14))
                .foregroundStyle(ink)
            HStack(spacing: 0) {
                Text(verbatim: "I")
                    .font(.system(size: 14))
                    .foregroundStyle(ink)
                Rectangle().fill(Color.accentColor).frame(width: 1.5, height: 17)
            }
            .padding(.top, 2)
            OverlayContentView(content: content)
                .frame(width: pillSize.width + 2 * margin, height: pillSize.height + 2 * margin)
                // Pill text starts under the typed word, 5 pt below the line (shadow margin cancelled out).
                .padding(.leading, -margin - content.metrics.bubbleHorizontalPadding)
                .padding(.top, content.metrics.bubbleOffset - margin)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        .frame(width: 560, alignment: .leading)
        .background(scheme == .dark ? Color(white: 0.11) : Color.white)
    }
}
