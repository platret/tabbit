import AppKit
import SwiftUI

/// How suggestions sound: a default style, and a style per app (built-in ones the user can change or reset).
struct StylePage: View {
    @Bindable var preferences: Preferences
    /// Built-in apps found on this Mac. Looked up once when the page opens; tests pass their own.
    @State private var installed: Set<String>

    @MainActor
    init(preferences: Preferences? = nil, installed: Set<String>? = nil) {
        self.preferences = preferences ?? .shared
        _installed = State(initialValue: installed ?? Self.installedBuiltInApps())
    }

    var body: some View {
        let rows = WritingStyleEditing.rows(overrides: preferences.writingStyleApps, installed: installed,
                                            globalDefault: preferences.writingStyleDefault)
        SettingsPageScroll {
            SettingsSection(title: "Default style", note: "Used in apps you haven't set below.") {
                SettingsCard {
                    StylePickerRow(title: "All other apps", style: $preferences.writingStyleDefault) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 17))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                    } action: {
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }

            SettingsSection(title: "Apps",
                            note: "Each app can sound its own way. In browsers, Gmail and Outlook on the web are Professional.") {
                SettingsCard {
                    if rows.isEmpty {
                        EmptyStateRow(text: "No apps yet. Add one to give it its own style.")
                    } else {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { CardDivider() }
                            AppStyleRow(row: row, preferences: preferences)
                        }
                    }
                }
                HStack {
                    Spacer()
                    AddApplicationMenu(panelTitle: "Choose an App", panelPrompt: "Add",
                                       excluding: Set(rows.map(\.bundleID))) { app in
                        // No style is picked yet, so adding an app changes nothing until one is.
                        preferences.addWritingStyleApp(app)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    static func installedBuiltInApps() -> Set<String> {
        Set(WritingStyleDefaults.apps.keys.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
    }
}

/// One app with its style menu and, when there is one, its Reset or remove button.
private struct AppStyleRow: View {
    var row: WritingStyleEditing.StyleRow
    var preferences: Preferences

    var body: some View {
        StylePickerRow(title: row.name, style: Binding(
            get: { row.style },
            set: { preferences.setWritingStyle($0, for: BlockedApp(bundleID: row.bundleID, name: row.name)) })) {
            AppIconView(bundleID: row.bundleID, size: 30)
        } action: {
            switch row.action {
            case .none:
                Color.clear.frame(width: 0, height: 0)
            case .reset(let style):
                Button("Reset") { preferences.resetWritingStyle(bundleID: row.bundleID) }
                    .buttonStyle(.soft)
                    .fixedSize()
                    .help("Back to \(style.title)")
                    .accessibilityLabel("Reset \(row.name) to \(style.title)")
            case .remove:
                RemoveButton(label: "Remove \(row.name)") { preferences.resetWritingStyle(bundleID: row.bundleID) }
            }
        }
    }
}

/// Icon, name, what the style means, the style menu and a fixed slot for a button, so every menu lines up.
private struct StylePickerRow<Leading: View, Action: View>: View {
    var title: String
    @Binding var style: WritingStyle
    @ViewBuilder var leading: Leading
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                Text(style.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Style for \(title)", selection: $style) {
                ForEach(WritingStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            action
                .frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }
}

#Preview("Style") {
    StylePage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
