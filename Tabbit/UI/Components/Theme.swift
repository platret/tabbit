import AppKit
import SwiftUI
import os

/// Sizes and colours shared by the settings window, onboarding and their components.
enum Theme {
    static let cardRadius: CGFloat = 18
    static let rowHorizontalPadding: CGFloat = 16
    static let rowVerticalPadding: CGFloat = 11
    static let pagePadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 26

    /// Window background behind the pages.
    static let canvas = Color(light: NSColor(white: 0.955, alpha: 1), dark: NSColor(white: 0.085, alpha: 1))
    /// The inset sidebar panel.
    static let sidebar = Color(light: NSColor(white: 0.915, alpha: 1), dark: NSColor(white: 0.135, alpha: 1))
    static let card = Color(light: .white, dark: NSColor(white: 0.125, alpha: 1))
    static let cardStroke = Color(light: NSColor(white: 0, alpha: 0.07), dark: NSColor(white: 1, alpha: 0.06))
    static let separator = Color(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.07))
    /// Fill of secondary buttons, the search field and the history capsule.
    static let control = Color(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.09))
    static let controlPressed = Color(light: NSColor(white: 0, alpha: 0.11), dark: NSColor(white: 1, alpha: 0.15))
    static let sidebarSelection = Color(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.11))
    static let searchField = Color(light: NSColor(white: 0, alpha: 0.05), dark: NSColor(white: 0, alpha: 0.32))

    static let positive = Color(light: NSColor(srgbRed: 0.16, green: 0.65, blue: 0.29, alpha: 1),
                                dark: NSColor(srgbRed: 0.30, green: 0.82, blue: 0.40, alpha: 1))
    static let destructive = Color(light: NSColor(srgbRed: 0.86, green: 0.22, blue: 0.20, alpha: 1),
                                   dark: NSColor(srgbRed: 1.00, green: 0.42, blue: 0.38, alpha: 1))
    static let highlight = Color(light: NSColor(srgbRed: 0.78, green: 0.53, blue: 0.00, alpha: 1),
                                 dark: NSColor(srgbRed: 0.98, green: 0.80, blue: 0.30, alpha: 1))
}

extension Color {
    /// A colour that follows the effective appearance of the view it is drawn in.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

extension Logger {
    static let settingsUI = Logger(subsystem: "app.tabbit.Tabbit", category: "UI")
}
