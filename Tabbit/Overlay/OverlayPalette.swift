import SwiftUI

/// Whether the field under the overlay is light or dark.
enum OverlayScheme: Equatable {
    case light
    case dark

    /// Uses the sampled background luminance (0 = black, 1 = white) when there is one,
    /// otherwise the system appearance.
    static func resolve(backgroundLuminance: Double?, systemIsDark: Bool) -> OverlayScheme {
        guard let luminance = backgroundLuminance else { return systemIsDark ? .dark : .light }
        return luminance < 0.5 ? .dark : .light
    }

    static var system: OverlayScheme {
        resolve(backgroundLuminance: nil, systemIsDark: systemIsDark)
    }

    static var systemIsDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

/// Colours of the overlay for one scheme.
struct OverlayPalette {
    /// Suggestion text, the Tab chip and unchanged letters of a typo fix.
    var ghost: Color
    /// The part of the word already typed, repeated in the pill before the suggestion.
    var ink: Color
    /// Letters a typo fix removes.
    var removed: Color
    /// Letters a typo fix adds.
    var added: Color
    /// Suggestion text inside the pill: a little darker than `ghost`, since the pill's own fill guarantees contrast.
    var bubbleGhost: Color
    var bubbleFill: Color
    /// Hairline around the pill, dark enough to hold its edge on a white page.
    var bubbleBorder: Color
    /// A dark line just outside the hairline in dark mode, so the pill holds its edge on dark grey pages
    /// (the dark outer and light inner line of native dark panels). Clear in light mode.
    var bubbleOuterRing: Color
    /// Tight shadow where the pill meets the page.
    var bubbleContactShadow: Color
    /// Soft, wider shadow that lifts the pill.
    var bubbleShadow: Color

    init(_ scheme: OverlayScheme) {
        switch scheme {
        case .dark:
            ghost = Color(white: 1, opacity: 0.45)
            ink = Color(white: 1, opacity: 0.92)
            removed = Color(red: 1.0, green: 0.45, blue: 0.42)
            added = Color(red: 0.36, green: 0.86, blue: 0.47)
            bubbleGhost = Color(white: 1, opacity: 0.55)
            bubbleFill = Color(white: 0.21, opacity: 0.98)
            bubbleBorder = Color(white: 1, opacity: 0.14)
            bubbleOuterRing = Color(white: 0, opacity: 0.55)
            bubbleContactShadow = Color(white: 0, opacity: 0.45)
            bubbleShadow = Color(white: 0, opacity: 0.4)
        case .light:
            ghost = Color(white: 0, opacity: 0.4)
            ink = Color(white: 0, opacity: 0.86)
            removed = Color(red: 0.84, green: 0.19, blue: 0.17)
            added = Color(red: 0.1, green: 0.58, blue: 0.24)
            bubbleGhost = Color(white: 0, opacity: 0.55)
            bubbleFill = Color(white: 0.99, opacity: 0.98)
            bubbleBorder = Color(white: 0, opacity: 0.45)
            bubbleOuterRing = .clear
            bubbleContactShadow = Color(white: 0, opacity: 0.08)
            bubbleShadow = Color(white: 0, opacity: 0.12)
        }
    }
}
