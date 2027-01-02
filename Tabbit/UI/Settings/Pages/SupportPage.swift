import AppKit
import SwiftUI

/// Tabbit is free: this page says so and points to ways of helping the project.
struct SupportPage: View {
    private let stats = StatsStore.shared
    private let context = MenuBarContext.shared

    var body: some View {
        SettingsPageScroll {
            hero

            SettingsSection(title: tr("Help the Project")) {
                SettingsCard {
                    LinkRow(title: tr("Star on GitHub"),
                            subtitle: tr("The easiest way to help: more stars, more people find \(Brand.name)."),
                            url: Brand.repoURL)
                    CardDivider()
                    LinkRow(title: tr("Report a bug"),
                            subtitle: tr("Something off? Open an issue; it helps more than you think."),
                            url: Brand.issuesURL)
                    CardDivider()
                    CheckupRow(app: context.frontmostApp)
                }
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            MascotBadge(size: 56)
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("\(Brand.name) is free"))
                    .font(.system(size: 26, weight: .bold))
                Text(tr("No word limits, no account, no subscription. Suggestions are made by a model on your Mac and your writing never leaves it."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(tr("\(ActivityStatus.wordsTodayText(stats.wordsAcceptedToday)) · no daily limit"))
                .font(.system(size: 13, weight: .semibold))
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topTrailing) {
                Theme.card
                DotPattern()
                    .frame(width: 260, height: 170)
            }
        }
        .overlay(alignment: .topTrailing) {
            StatusPill(text: tr("Free"), tint: .primary)
                .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.cardStroke)
        }
    }
}

/// A row with an "Open" button that opens a link in the browser.
struct LinkRow: View {
    var title: String
    var subtitle: String
    var url: URL
    var buttonTitle = tr("Open")

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            Button(buttonTitle) { NSWorkspace.shared.open(url) }
                .buttonStyle(.soft)
                .help(url.absoluteString)
        }
    }
}

/// "Not working here?": a short report about the app the user was in before Settings (`MenuBarContext` skips
/// Tabbit itself), to copy or send on GitHub.
struct CheckupRow: View {
    var app: MenuBarContext.FrontmostApp?

    var body: some View {
        SettingsRow(title: tr("Not working here?"), subtitle: Self.subtitle(appName: app?.name)) {
            Button(tr("Check…")) {
                if let app { DiagnosticReportWindowController.shared.show(for: app) }
            }
            .buttonStyle(.soft)
            .disabled(app == nil)
        }
    }

    static func subtitle(appName: String?) -> String {
        guard let appName else {
            return tr("Make a short report about the app you were just in (no text from it), to copy or send on GitHub.")
        }
        return tr("Make a short report about \(appName) (no text from it), to copy or send on GitHub.")
    }
}

/// Halftone dots that fade toward the bottom-left, a quiet texture behind the hero's corner.
private struct DotPattern: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 9
            let maxDistance = hypot(size.width, size.height)
            for x in stride(from: spacing / 2, to: size.width, by: spacing) {
                for y in stride(from: spacing / 2, to: size.height, by: spacing) {
                    let distance = hypot(size.width - x, y)
                    let strength = max(0, 1 - distance / (maxDistance * 0.85))
                    guard strength > 0.05 else { continue }
                    let radius = 1.3 * strength + 0.3
                    let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: dot), with: .color(.primary.opacity(0.22 * strength)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview("Support") {
    SupportPage()
        .frame(width: 620, height: 560)
        .background(Theme.canvas)
}
