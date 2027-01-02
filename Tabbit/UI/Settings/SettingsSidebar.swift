import SwiftUI

/// Rounded inset sidebar: app header with live status, settings search and the page list.
struct SettingsSidebar: View {
    var navigator: SettingsNavigator
    @State private var query = ""

    private var results: [SettingsSearchEntry] { SettingsSearchIndex.search(query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SidebarHeader()
                .padding(.top, 52) // room for the traffic lights

            SearchField(prompt: tr("Search Settings"), text: $query, onSubmit: openFirstResult)

            if query.isEmpty {
                pageList
            } else {
                searchResults
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.cardStroke)
        }
    }

    private var pageList: some View {
        VStack(spacing: 2) {
            ForEach(SettingsPage.allCases) { page in
                SidebarItem(title: page.title, symbol: page.symbol, isSelected: navigator.current == page) {
                    navigator.go(to: page)
                }
            }
        }
    }

    @ViewBuilder private var searchResults: some View {
        if results.isEmpty {
            Text(tr("No settings match “\(query)”."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(results) { entry in
                        SidebarItem(title: entry.title, subtitle: entry.subtitle, symbol: entry.page.symbol,
                                    isSelected: false) {
                            open(entry)
                        }
                    }
                }
            }
        }
    }

    private func openFirstResult() {
        if let first = results.first { open(first) }
    }

    private func open(_ entry: SettingsSearchEntry) {
        navigator.go(to: entry.page)
        query = ""
    }
}

/// Mascot, app name and "On · N words today".
private struct SidebarHeader: View {
    private let preferences = Preferences.shared
    private let stats = StatsStore.shared

    var body: some View {
        HStack(spacing: 10) {
            MascotBadge(size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(Brand.name)
                    .font(.system(size: 15, weight: .bold))
                // Re-evaluated every 30 s so "Paused until" disappears when the pause ends.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let status = ActivityStatus.make(suggestionsEnabled: preferences.suggestionsEnabled,
                                                     pausedUntil: preferences.pausedUntil,
                                                     wordsToday: stats.wordsAcceptedToday,
                                                     gap: SetupGap.current().first,
                                                     now: context.date)
                    HStack(spacing: 5) {
                        StatusDot(color: dotColor(for: status.state))
                        Text(status.summary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        .refreshesPermissions()
    }

    private func dotColor(for state: ActivityStatus.State) -> Color {
        switch state {
        case .on: return Theme.positive
        case .notReady: return Theme.highlight
        case .paused, .off: return Color.secondary.opacity(0.6)
        }
    }
}

private struct SidebarItem: View {
    var title: String
    var subtitle: String?
    var symbol: String
    var isSelected: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .frame(width: 22)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 34)
            .background(background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected { return Theme.sidebarSelection }
        return isHovered ? Theme.sidebarSelection.opacity(0.5) : .clear
    }
}

#Preview("Sidebar") {
    SettingsSidebar(navigator: SettingsNavigator())
        .frame(width: 228, height: 600)
        .padding()
}
