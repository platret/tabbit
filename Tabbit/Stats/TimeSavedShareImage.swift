import AppKit
import SwiftUI

/// The shareable "My December with Tabbit" picture: 1200 × 630 points, always light, the happy bunny and
/// this month's counts. Counts only: no app names, no user name, nothing typed.
struct TimeSavedShareCard: View {
    static let size = CGSize(width: 1200, height: 630)

    var model: TimeSavedCardModel

    private static let paper = Color(red: 1, green: 0.973, blue: 0.949)
    private static let ink = Color(red: 0.12, green: 0.10, blue: 0.09)
    private static let muted = Color(red: 0.44, green: 0.41, blue: 0.39)
    private static let orange = BunnyStyle.brandOrange

    var body: some View {
        ZStack(alignment: .topLeading) {
            Self.paper
            Circle()
                .fill(Self.orange.opacity(0.11))
                .frame(width: 600, height: 600)
                .position(x: 1030, y: 300)
            Circle()
                .fill(Self.orange.opacity(0.08))
                .frame(width: 380, height: 380)
                .position(x: 960, y: 310)
            // A still of the bunny: ImageRenderer cannot draw the TimelineView-based BunnyView.
            Image(nsImage: BunnyRenderer.image(mood: .happy(), size: 230, style: .standing))
                .frame(width: 230, height: 230)
                .position(x: 960, y: 300)
            content
                .padding(.horizontal, 76)
                .padding(.vertical, 64)
                .frame(width: 780, height: Self.size.height, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("My \(model.monthName) with \(Brand.name)"))
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .foregroundStyle(Self.ink)
            Spacer(minLength: 24)
            if model.isEmpty {
                Text(tr("Just getting started"))
                    .font(.system(size: 76, weight: .bold, design: .rounded))
                    .foregroundStyle(Self.ink)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(model.wordsNumber)
                        .font(.system(size: 150, weight: .bold, design: .rounded))
                    Text(model.wordsUnit)
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(Self.ink)
                Text(model.timeSavedText)
                    .font(.system(size: 42, weight: .semibold, design: .rounded))
                    .foregroundStyle(Self.orange)
                    .padding(.top, 2)
                Text(model.detailText)
                    .font(.system(size: 28, weight: .medium, design: .rounded))
                    .foregroundStyle(Self.muted)
                    .padding(.top, 14)
            }
            Spacer(minLength: 24)
            Text(Brand.websiteLabel)
                .font(.system(size: 22, weight: .medium, design: .rounded))
                .foregroundStyle(Self.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

/// Draws `TimeSavedShareCard` into pixels for sharing, saving and copying.
@MainActor
enum TimeSavedShareImage {
    /// The card at 1200 × 630 pixels.
    static func render(_ model: TimeSavedCardModel) -> NSImage? {
        guard let image = cgImage(model) else { return nil }
        return NSImage(cgImage: image, size: TimeSavedShareCard.size)
    }

    static func pngData(_ model: TimeSavedCardModel) -> Data? {
        guard let image = cgImage(model) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private static func cgImage(_ model: TimeSavedCardModel) -> CGImage? {
        let renderer = ImageRenderer(content: TimeSavedShareCard(model: model))
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(TimeSavedShareCard.size)
        var image: CGImage?
        // Light even when the Mac is in dark mode.
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            image = renderer.cgImage
        }
        return image
    }
}
