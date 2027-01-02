import AppKit
import SwiftUI

/// How suggestions sound: a default style, and a style per app and per website (built-in ones the user can change or reset).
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
            SettingsSection(title: tr("Your instructions"),
                            note: tr("Say who you are, then add a short message the way you’d write it. An example works better than a rule like “never say dear”. It’s a hint, not an order.")) {
                SettingsCard {
                    InstructionsField(title: tr("Instructions for all apps"),
                                      prompt: tr("I’m an apprentice in software development.\n\nHey Tom, the fix is in. Can you have a look?\n\nCheers,\nMaya"),
                                      stored: preferences.writingInstructions) { preferences.writingInstructions = $0 }
                }
            }

            SettingsSection(title: tr("Default style"), note: tr("Used in apps and on websites you haven't set below.")) {
                SettingsCard {
                    StylePickerRow(title: tr("Everywhere else"), style: $preferences.writingStyleDefault) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 17))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                    } accessory: {
                        EmptyView()
                    } action: {
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }

            SettingsSection(title: tr("Apps"),
                            note: tr("Each app can sound its own way. The pencil adds a note for just that app.")) {
                SettingsCard {
                    if rows.isEmpty {
                        EmptyStateRow(text: tr("No apps yet. Add one to give it its own style."))
                    } else {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { CardDivider() }
                            AppStyleRow(row: row, preferences: preferences)
                        }
                    }
                }
                HStack {
                    Spacer()
                    AddApplicationMenu(panelTitle: tr("Choose an App"), panelPrompt: tr("Add"),
                                       excluding: Set(rows.map(\.bundleID))) { app in
                        // No style is picked yet, so adding an app changes nothing until one is.
                        preferences.addWritingStyleApp(app)
                    }
                }
                .padding(.top, 4)
            }

            SettingsSection(title: tr("Websites"),
                            note: tr("For sites in your browser, and their subdomains. Gmail and Outlook on the web are Professional; add them to change that.")) {
                SiteStylesCard(preferences: preferences)
            }
        }
    }

    static func installedBuiltInApps() -> Set<String> {
        Set(WritingStyleDefaults.apps.keys.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
    }
}

/// The websites with their style menus, and a field to add one.
private struct SiteStylesCard: View {
    @Bindable var preferences: Preferences
    @State private var draft = ""
    @State private var showsInvalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsCard {
                if preferences.writingStyleSites.isEmpty {
                    EmptyStateRow(text: tr("No websites yet. Add one to give it its own style."))
                } else {
                    ForEach(Array(preferences.writingStyleSites.enumerated()), id: \.element.id) { index, site in
                        if index > 0 { CardDivider() }
                        StylePickerRow(title: site.host, style: Binding(
                            get: { site.style },
                            set: { preferences.setWritingStyle($0, forSite: site.host) })) {
                            Image(systemName: "globe")
                                .font(.system(size: 17))
                                .foregroundStyle(.secondary)
                                .frame(width: 30, height: 30)
                        } accessory: {
                            EmptyView()
                        } action: {
                            RemoveButton(label: tr("Remove \(site.host)")) { preferences.removeWritingStyleSite(site.host) }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("linkedin.com", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                    .onChange(of: draft) { showsInvalid = false }
                    .accessibilityLabel(tr("Website to add"))
                Button(tr("Add"), action: add)
                    .buttonStyle(.soft)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if showsInvalid {
                Text(tr("That does not look like a website address."))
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
        preferences.addWritingStyleSite(host)
        draft = ""
    }
}

/// One app with its style menu and, when there is one, its Reset or remove button.
private struct AppStyleRow: View {
    var row: WritingStyleEditing.StyleRow
    var preferences: Preferences
    @State private var showsNote = false

    private var note: String { preferences.appInstructions(bundleID: row.bundleID) }

    var body: some View {
        VStack(spacing: 0) {
            picker
            if showsNote {
                InstructionsField(title: tr("Instructions for \(row.name)"), prompt: tr("Only for \(row.name), on top of the note above."),
                                  stored: note) { preferences.setAppInstructions($0, bundleID: row.bundleID) }
            }
        }
        .onAppear { showsNote = !note.isEmpty }
    }

    private var picker: some View {
        StylePickerRow(title: row.name, style: Binding(
            get: { row.style },
            set: { preferences.setWritingStyle($0, for: BlockedApp(bundleID: row.bundleID, name: row.name)) })) {
            AppIconView(bundleID: row.bundleID, size: 30)
        } accessory: {
            Button { showsNote.toggle() } label: {
                Image(systemName: note.isEmpty ? "square.and.pencil" : "square.and.pencil.circle.fill")
                    .font(.system(size: 14))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(note.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.highlight))
            .help(tr("Instructions for \(row.name)"))
            .accessibilityLabel(tr("Instructions for \(row.name)"))
        } action: {
            switch row.action {
            case .none:
                Color.clear.frame(width: 0, height: 0)
            case .reset(let style):
                Button(tr("Reset")) { preferences.resetWritingStyle(bundleID: row.bundleID) }
                    .buttonStyle(.soft)
                    .fixedSize()
                    .help(tr("Back to \(style.title)"))
                    .accessibilityLabel(tr("Reset \(row.name) to \(style.title)"))
            case .remove:
                RemoveButton(label: tr("Remove \(row.name)")) {
                    preferences.resetWritingStyle(bundleID: row.bundleID)
                    preferences.setAppInstructions("", bundleID: row.bundleID)
                }
            }
        }
    }
}

/// Icon, name, what the style means, the style menu and a fixed slot for a button, so every menu lines up.
private struct StylePickerRow<Leading: View, Accessory: View, Action: View>: View {
    var title: String
    @Binding var style: WritingStyle
    @ViewBuilder var leading: Leading
    @ViewBuilder var accessory: Accessory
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
            Picker(tr("Style for \(title)"), selection: $style) {
                ForEach(WritingStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            accessory
            action
                .frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }
}

/// A note of a few lines, saved as it is typed and cut at `WritingInstructions.maxLength`.
private struct InstructionsField: View {
    var title: String
    var prompt: String
    var stored: String
    var save: (String) -> Void
    @State private var draft = ""

    var body: some View {
        // Not a TextField: Return has to start a new line, for an example with a greeting and a sign-off.
        TextEditor(text: $draft)
            .font(.body)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.automatic)
            .padding(.horizontal, 3)
            .padding(.vertical, 6)
            .frame(height: 112)
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(prompt)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
            .accessibilityLabel(title)
            .accessibilityHint(draft.isEmpty ? prompt : "")
            .padding(.horizontal, Theme.rowHorizontalPadding)
            .padding(.vertical, 12)
            .onAppear { draft = stored }
            .onChange(of: draft) { _, new in
                if new.count > WritingInstructions.maxLength {
                    draft = String(new.prefix(WritingInstructions.maxLength))
                } else {
                    save(new)
                }
            }
    }
}

#Preview("Style") {
    StylePage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
