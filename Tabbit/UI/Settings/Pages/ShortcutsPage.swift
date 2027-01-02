import SwiftUI

/// Text shortcuts: a short trigger like ";addr" that Tab turns into the user's own text. Lists them, adds,
/// edits and removes them. The list lives only in Preferences.
struct ShortcutsPage: View {
    @Bindable private var preferences: Preferences
    /// The shortcut being written, or nil while the editor is closed.
    @State private var draft: TextShortcutEditing.Draft?

    /// - Parameters:
    ///   - preferences: Where the shortcuts are kept; the app's settings unless a test passes its own.
    ///   - draft: Opens the editor with this draft (for previews and review renders).
    @MainActor
    init(preferences: Preferences? = nil, draft: TextShortcutEditing.Draft? = nil) {
        self.preferences = preferences ?? .shared
        _draft = State(initialValue: draft)
    }

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: tr("Text Shortcuts"),
                            note: tr("Type a shortcut like ;addr and Tab turns it into your text. Works with no model, never in password fields.")) {
                SettingsCard {
                    if preferences.textShortcuts.isEmpty {
                        EmptyStateRow(text: tr("No shortcuts yet. Try ;addr for your address."))
                    } else {
                        ForEach(Array(preferences.textShortcuts.enumerated()), id: \.element.id) { index, shortcut in
                            if index > 0 { CardDivider() }
                            ShortcutRow(shortcut: shortcut, isEditing: draft?.original?.id == shortcut.id) {
                                draft = TextShortcutEditing.Draft(editing: shortcut)
                            } onRemove: {
                                if draft?.original?.id == shortcut.id { draft = nil }
                                preferences.textShortcuts = TextShortcutEditing.removing(shortcut, from: preferences.textShortcuts)
                            }
                        }
                    }
                }

                if let current = draft {
                    ShortcutEditor(draft: Binding(get: { draft ?? current }, set: { draft = $0 }),
                                   existing: preferences.textShortcuts,
                                   onCancel: { draft = nil },
                                   onSave: save)
                } else {
                    HStack(spacing: 12) {
                        if TextShortcutEditing.isFull(preferences.textShortcuts) {
                            ProblemLine(text: TextShortcutRules.Problem.tooMany.message)
                        }
                        Spacer()
                        Button {
                            draft = TextShortcutEditing.Draft()
                        } label: {
                            Label(tr("Add Shortcut…"), systemImage: "plus")
                        }
                        .buttonStyle(.soft)
                        .disabled(TextShortcutEditing.isFull(preferences.textShortcuts))
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func save() {
        guard var current = draft else { return }
        if let saved = TextShortcutEditing.saving(current, into: preferences.textShortcuts) {
            preferences.textShortcuts = saved
            draft = nil
        } else {
            current.triedToSave = true
            draft = current
        }
    }
}

private struct ShortcutRow: View {
    var shortcut: TextShortcut
    var isEditing: Bool
    var onEdit: () -> Void
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(shortcut.trigger)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .frame(minWidth: 90, alignment: .leading)
                .fixedSize()
            Text(TextShortcutEditing.summary(shortcut.expansion))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(shortcut.expansion)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(tr("Edit"), action: onEdit)
                .buttonStyle(.soft)
                .disabled(isEditing)
                .accessibilityLabel(tr("Edit \(shortcut.trigger)"))
            RemoveButton(label: tr("Remove \(shortcut.trigger)"), action: onRemove)
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, 9)
    }
}

/// The trigger field, the multi-line text it turns into, what is wrong (in red), and Save / Cancel.
private struct ShortcutEditor: View {
    @Binding var draft: TextShortcutEditing.Draft
    var existing: [TextShortcut]
    var onCancel: () -> Void
    var onSave: () -> Void

    var body: some View {
        let problems = draft.visibleProblems(in: existing)
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(draft.original == nil ? tr("New Shortcut") : tr("Edit \(draft.original?.trigger ?? "")"))
                    .font(.system(size: 13, weight: .semibold))

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: tr("Shortcut"))
                    TextField(tr("Shortcut"), text: $draft.trigger, prompt: Text(verbatim: ";addr"))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(maxWidth: 220)
                        .labelsHidden()
                        .accessibilityLabel(tr("Shortcut"))
                }

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: tr("Turns into"))
                    TextEditor(text: $draft.expansion)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 6)
                        .frame(minHeight: 96, maxHeight: 180)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Theme.cardStroke)
                        }
                        .accessibilityLabel(tr("Text the shortcut turns into"))
                    Text(verbatim: tr("{date}, {time} and {weekday} fill themselves in. {date+7} is a week from now."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                if !problems.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(problems.map(\.message), id: \.self) { ProblemLine(text: $0) }
                    }
                }

                HStack(spacing: 8) {
                    Spacer()
                    Button(tr("Cancel"), action: onCancel)
                        .buttonStyle(.soft)
                        .keyboardShortcut(.cancelAction)
                    Button(tr("Save"), action: onSave)
                        .buttonStyle(.softProminent)
                        .disabled(!problems.isEmpty)
                }
            }
            .padding(Theme.rowHorizontalPadding)
        }
    }
}

#Preview("Shortcuts") {
    ShortcutsPage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
