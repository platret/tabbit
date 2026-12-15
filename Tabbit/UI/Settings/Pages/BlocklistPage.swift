import AppKit
import SwiftUI

struct BlocklistPage: View {
    @Bindable private var preferences = Preferences.shared

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: "Blocked Apps",
                            note: "\(Brand.name) suggests in every app except these. Common terminals are listed to start with; remove any you want suggestions in.") {
                SettingsCard {
                    if preferences.blockedApps.isEmpty {
                        EmptyStateRow(text: "No apps blocked")
                    } else {
                        ForEach(Array(preferences.blockedApps.enumerated()), id: \.element.id) { index, app in
                            if index > 0 { CardDivider() }
                            BlockedAppRow(app: app) {
                                preferences.blockedApps = BlocklistEditing.removing(bundleID: app.bundleID,
                                                                                    from: preferences.blockedApps)
                            }
                        }
                    }
                }
                HStack {
                    Spacer()
                    AddApplicationMenu(panelTitle: "Choose an App to Block", panelPrompt: "Block",
                                       excluding: Set(preferences.blockedApps.map(\.bundleID))) { app in
                        preferences.blockedApps = BlocklistEditing.adding(app, to: preferences.blockedApps)
                    }
                }
                .padding(.top, 4)
            }

            SettingsSection(title: "Blocked Websites",
                            note: "No suggestions on these sites or their subdomains. You can also block the site you are on from the menu bar icon.") {
                BlockedSitesCard(preferences: preferences)
            }
        }
    }
}

private struct BlockedAppRow: View {
    var app: BlockedApp
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(bundleID: app.bundleID, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.system(size: 13))
                Text(app.bundleID)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RemoveButton(label: "Unblock \(app.name)", action: onRemove)
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, 9)
    }
}

private struct BlockedSitesCard: View {
    @Bindable var preferences: Preferences
    @State private var draft = ""
    @State private var showsInvalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsCard {
                if preferences.blockedSites.isEmpty {
                    EmptyStateRow(text: "No websites blocked")
                } else {
                    ForEach(Array(preferences.blockedSites.enumerated()), id: \.element) { index, host in
                        if index > 0 { CardDivider() }
                        HStack(spacing: 12) {
                            Image(systemName: "globe")
                                .font(.system(size: 15))
                                .foregroundStyle(.secondary)
                                .frame(width: 30)
                            Text(host)
                                .font(.system(size: 13, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            RemoveButton(label: "Unblock \(host)") {
                                preferences.blockedSites.removeAll { $0 == host }
                            }
                        }
                        .padding(.horizontal, Theme.rowHorizontalPadding)
                        .padding(.vertical, 8)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("example.com", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                    .onChange(of: draft) { showsInvalid = false }
                    .accessibilityLabel("Website to block")
                Button("Add", action: add)
                    .buttonStyle(.soft)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if showsInvalid {
                Text("That does not look like a website address.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.destructive)
            }
        }
    }

    private func add() {
        guard let host = BlocklistEditing.normalizedHost(from: draft) else {
            showsInvalid = true
            return
        }
        preferences.blockedSites = BlocklistEditing.adding(host: host, to: preferences.blockedSites)
        draft = ""
    }
}

#Preview("Blocklist") {
    BlocklistPage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
