import AppKit
import SwiftUI

/// The Tabbit mascot, optionally with a small green check in the corner (suggestions active).
struct MascotBadge: View {
    var size: CGFloat = 44
    var showsCheck = false

    var body: some View {
        ClappingMascot(size: size)
            .overlay(alignment: .bottomTrailing) {
                if showsCheck {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.2, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: size * 0.4, height: size * 0.4)
                        .background(Theme.positive, in: Circle())
                        .overlay { Circle().strokeBorder(Theme.card, lineWidth: 2) }
                        .offset(x: size * 0.06, y: size * 0.04)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .accessibilityHidden(true)
    }
}

/// A neutral marker for a model family: a tinted rounded tile with the family's initial (Gemma, Qwen, Llama) or a symbol.
/// Deliberately not the vendors' logos; the tint and initial are enough to tell rows apart at a glance.
struct VendorBadge: View {
    var vendor: ModelEntry.Vendor
    var size: CGFloat = 22
    /// Neutral glyph on a neutral tile, for screens that keep to one accent colour (onboarding).
    var monochrome = false

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(monochrome ? Color.primary.opacity(0.06) : style.tint.opacity(0.16))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(monochrome ? Color.primary.opacity(0.1) : style.tint.opacity(0.35), lineWidth: 1)
            }
            .overlay { glyph.foregroundStyle(monochrome ? Color.primary.opacity(0.75) : style.tint) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        switch style.mark {
        case .letter(let letter):
            Text(letter)
                .font(.system(size: size * 0.6, weight: .heavy, design: .rounded))
                // Rounded caps sit slightly low in their box, and an L carries its weight on the left;
                // nudge both to the optical centre.
                .offset(x: letter == "L" ? -size * 0.03 : 0, y: -size * 0.02)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.5, weight: .bold))
        }
    }

    private enum Mark { case letter(String), symbol(String) }

    private var style: (tint: Color, mark: Mark) {
        switch vendor {
        case .google: return (.blue, .letter("G"))
        case .qwen: return (.purple, .letter("Q"))
        case .meta: return (.teal, .letter("L"))
        case .apple: return (.pink, .symbol("sparkles"))
        case .custom: return (.gray, .symbol("doc.fill"))
        case .localServer: return (.indigo, .symbol("server.rack"))
        }
    }
}

/// The real icon of an installed app, or a dashed placeholder when it is not installed.
struct AppIconView: View {
    var bundleID: String
    var size: CGFloat = 30

    var body: some View {
        if let icon = Self.icon(for: bundleID) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .frame(width: size * 0.82, height: size * 0.82)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    static func icon(for bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

#Preview("Badges") {
    HStack(spacing: 14) {
        MascotBadge(size: 44, showsCheck: true)
        VendorBadge(vendor: .google)
        VendorBadge(vendor: .qwen)
        VendorBadge(vendor: .meta)
        VendorBadge(vendor: .apple)
        VendorBadge(vendor: .custom)
        AppIconView(bundleID: "com.apple.Terminal")
        AppIconView(bundleID: "com.example.missing")
    }
    .padding()
}
