import SwiftUI

/// A rounded group of rows. Put a `CardDivider()` between rows.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.cardStroke)
        }
    }
}

/// Inset hairline between two rows of a card.
struct CardDivider: View {
    var body: some View {
        Theme.separator
            .frame(height: 1)
            .padding(.horizontal, Theme.rowHorizontalPadding)
    }
}

/// Title, grey explanation and a trailing control: the basic settings line.
struct SettingsRow<Leading: View, Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, Theme.rowVerticalPadding)
        .frame(minHeight: 52)
        .accessibilityElement(children: .contain)
    }
}

extension SettingsRow where Leading == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, subtitle: subtitle, leading: { EmptyView() }, trailing: trailing)
    }
}

/// A row whose trailing control is a switch.
struct SettingsToggleRow: View {
    var title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

/// Bold label above a card.
struct SectionHeader: View {
    var title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .bold))
            .padding(.horizontal, Theme.rowHorizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Grey explanation between a header and its card.
struct SectionNote: View {
    var text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.rowHorizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A header, optional note and content, spaced like the screenshots.
struct SettingsSection<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { SectionHeader(title) }
            if let note { SectionNote(note) }
            content
        }
    }
}

/// Centered grey text inside a card, for empty lists.
struct EmptyStateRow: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, Theme.rowHorizontalPadding)
    }
}

/// Scrollable page body with the standard padding and section spacing.
struct SettingsPageScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                content
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, Theme.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }
}

#Preview("Card") {
    SettingsPageScroll {
        SettingsSection(title: "Suggestions", note: "Grey text appears at the caret.") {
            SettingsCard {
                SettingsToggleRow(title: "Fix typos", subtitle: "Shows the corrected word.", isOn: .constant(true))
                CardDivider()
                SettingsRow(title: "Version", subtitle: "App version and build.") {
                    Text("0.1.0 (1)").monospaced()
                }
            }
        }
        SettingsCard {
            EmptyStateRow(text: "Nothing here yet")
        }
    }
    .frame(width: 600, height: 360)
    .background(Theme.canvas)
}
