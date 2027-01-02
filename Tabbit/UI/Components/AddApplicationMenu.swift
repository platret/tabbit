import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os

/// "+ Add Application…": apps that are running now, or any app chosen from /Applications. Used by the Blocklist
/// and Style pages; each passes the words for the file panel and the apps already on its list.
struct AddApplicationMenu: View {
    var title: String
    var panelTitle: String
    var panelPrompt: String
    /// Bundle IDs already on the page's list, left out of the running apps.
    var excluding: Set<String>
    var onAdd: (BlockedApp) -> Void

    init(title: String = tr("Add Application…"), panelTitle: String, panelPrompt: String, excluding: Set<String>,
         onAdd: @escaping (BlockedApp) -> Void) {
        self.title = title
        self.panelTitle = panelTitle
        self.panelPrompt = panelPrompt
        self.excluding = excluding
        self.onAdd = onAdd
    }

    var body: some View {
        Menu {
            let running = runningApps
            if !running.isEmpty {
                Section(tr("Running Apps")) {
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
            Button(tr("Choose…"), action: chooseApplication)
        } label: {
            Label(title, systemImage: "plus")
                .font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .fixedSize()
    }

    private var runningApps: [BlockedApp] {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> BlockedApp? in
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier,
                  !excluding.contains(bundleID)
            else { return nil }
            return BlockedApp(bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = panelTitle
        panel.prompt = panelPrompt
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
