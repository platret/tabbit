import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os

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
                    AddApplicationMenu { app in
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

private struct RemoveButton: View {
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 14))
                .foregroundStyle(Theme.destructive)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// "+ Add Application…": apps that are running now, or any app chosen from /Applications.
private struct AddApplicationMenu: View {
    var onAdd: (BlockedApp) -> Void

    var body: some View {
        Menu {
            let running = runningApps
            if !running.isEmpty {
                Section("Running Apps") {
                    ForEach(running, id: \.bundleID) { app in
                        Button {
                            onAdd(app)
                        } label: {
                            Label {
                                Text(app.name)
                            } icon: {
                                if let icon = AppIconView.icon(for: app.bundleID) {
                                    Image(nsImage: Self.menuIcon(icon))
                                }
                            }
                        }
                    }
                }
                Divider()
            }
            Button("Choose…", action: chooseApplication)
        } label: {
            Label("Add Application…", systemImage: "plus")
                .font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .fixedSize()
    }

    private var runningApps: [BlockedApp] {
        let blocked = Set(Preferences.shared.blockedApps.map(\.bundleID))
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> BlockedApp? in
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier,
                  !blocked.contains(bundleID)
            else { return nil }
            return BlockedApp(bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose an App to Block"
        panel.prompt = "Block"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            Logger.settingsUI.error("Chosen app has no bundle identifier")
            return
        }
        let name = FileManager.default.displayName(atPath: url.path)
        onAdd(BlockedApp(bundleID: bundleID, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name))
    }

    private static func menuIcon(_ icon: NSImage) -> NSImage {
        let resized = icon.copy() as? NSImage ?? icon
        resized.size = NSSize(width: 16, height: 16)
        return resized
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
