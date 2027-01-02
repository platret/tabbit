import SwiftUI

/// The rewrite panel's choices: the built-in tones, Translate and the user's own presets. Orders, hides, edits and
/// adds them. The list lives only in Preferences.
struct RewritePage: View {
    @Bindable private var preferences: Preferences
    /// The preset being written, or nil while the editor is closed.
    @State private var draft: RewritePresetEditing.Draft?
    /// The row being dragged by its handle, and how far it is from where it started.
    @State private var drag: (id: RewritePreset.ID, distance: CGFloat)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let editorID = "editor"
    /// Every row is the same height, so a drag's distance says how many places it moved.
    private static let rowHeight: CGFloat = 52

    /// - Parameters:
    ///   - preferences: Where the presets are kept; the app's settings unless a test passes its own.
    ///   - draft: Opens the editor with this draft (for previews and review renders).
    @MainActor
    init(preferences: Preferences? = nil, draft: RewritePresetEditing.Draft? = nil) {
        self.preferences = preferences ?? .shared
        _draft = State(initialValue: draft)
    }

    var body: some View {
        ScrollViewReader { proxy in
            SettingsPageScroll {
                SettingsSection(title: tr("Presets"),
                                note: tr("What the rewrite panel offers, in this order. The first nine that show get the number keys. A shortcut rewrites the selected text right away, without the panel.")) {
                    SettingsCard {
                        ForEach(Array(preferences.rewritePresets.enumerated()), id: \.element.id) { index, preset in
                            row(preset, at: index)
                        }
                    }

                    if let current = draft {
                        PresetEditor(draft: Binding(get: { draft ?? current }, set: { draft = $0 }),
                                     existing: preferences.rewritePresets,
                                     onCancel: { draft = nil },
                                     onSave: save)
                            // A fresh editor per preset, so its name field takes the focus again.
                            .id(current.original?.id)
                            .id(Self.editorID)
                    } else {
                        HStack(spacing: 12) {
                            if isFull {
                                ProblemLine(text: RewritePresetRules.Problem.tooMany.message)
                            }
                            Spacer()
                            Button {
                                draft = RewritePresetEditing.Draft()
                            } label: {
                                Label(tr("Add Preset…"), systemImage: "plus")
                            }
                            .buttonStyle(.soft)
                            .disabled(isFull)
                        }
                        .padding(.top, 4)
                    }
                }
            }
            // The list is taller than the page once there are a few presets, so the editor would open out of sight.
            .onChange(of: draft.map { $0.original?.id }) { _, opened in
                guard opened != nil else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(Self.editorID, anchor: .bottom) }
            }
        }
    }

    private var isFull: Bool { RewritePresetRules.isFull(preferences.rewritePresets) }

    // MARK: Rows

    private func row(_ preset: RewritePreset, at index: Int) -> some View {
        let isDragged = drag?.id == preset.id
        return PresetRow(preset: preset,
                         number: RewritePresetKeys.number(of: preset.id, in: preferences.rewritePresets.filter { !$0.isHidden }),
                         allPresets: preferences.rewritePresets,
                         isEditing: draft?.original?.id == preset.id,
                         onEdit: { draft = RewritePresetEditing.Draft(editing: preset) },
                         onToggleHidden: {
                             preferences.rewritePresets = RewritePresetEditing.settingHidden(!preset.isHidden, for: preset.id,
                                                                                            in: preferences.rewritePresets)
                         },
                         handle: { handle(for: preset.id) },
                         menu: { menu(for: preset, at: index) })
            .frame(height: Self.rowHeight)
            .background {
                if isDragged {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.card)
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                }
            }
            .overlay(alignment: .top) {
                if index > 0, !isDragged { CardDivider() }
            }
            .offset(y: offset(of: index))
            .animation(reduceMotion || isDragged ? nil : .easeOut(duration: 0.15), value: dragSteps)
            .zIndex(isDragged ? 1 : 0)
    }

    private func handle(for id: RewritePreset.ID) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.tertiary)
            .frame(width: 20, height: 28)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { drag = (id, $0.translation.height) }
                    .onEnded { _ in endDrag() }
            )
            .help(tr("Drag to reorder"))
            // Move Up and Move Down in the menu do the same without a mouse.
            .accessibilityHidden(true)
    }

    @ViewBuilder private func menu(for preset: RewritePreset, at index: Int) -> some View {
        Button(tr("Move Up")) { move(preset.id, by: -1) }
            .disabled(index == 0)
        Button(tr("Move Down")) { move(preset.id, by: 1) }
            .disabled(index == preferences.rewritePresets.count - 1)
        if preset.id != .translate {
            Divider()
            Button(tr("Duplicate")) {
                preferences.rewritePresets = RewritePresetEditing.duplicating(preset.id, in: preferences.rewritePresets)
            }
            .disabled(isFull)
        }
        if preset.isChangedBuiltIn {
            Button(tr("Restore Default")) {
                closeEditor(of: preset.id)
                preferences.rewritePresets = RewritePresetEditing.restoringDefault(preset.id, in: preferences.rewritePresets)
            }
        }
        if preset.isCustom {
            Divider()
            Button(tr("Delete"), role: .destructive) {
                closeEditor(of: preset.id)
                preferences.rewritePresets = RewritePresetEditing.removing(preset.id, from: preferences.rewritePresets)
            }
        }
    }

    // MARK: Reordering

    /// How many places the dragged row is away from where it started.
    private var dragSteps: Int { drag.map { Int(($0.distance / Self.rowHeight).rounded()) } ?? 0 }

    /// The dragged row follows the pointer inside the card; the rows it passes make room.
    private func offset(of index: Int) -> CGFloat {
        guard let drag, let from = preferences.rewritePresets.firstIndex(where: { $0.id == drag.id }) else { return 0 }
        if index == from {
            let last = preferences.rewritePresets.count - 1
            return min(max(drag.distance, -CGFloat(from) * Self.rowHeight), CGFloat(last - from) * Self.rowHeight)
        }
        if index > from, index <= from + dragSteps { return -Self.rowHeight }
        if index < from, index >= from + dragSteps { return Self.rowHeight }
        return 0
    }

    private func endDrag() {
        guard let id = drag?.id else { return }
        let steps = dragSteps
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            drag = nil
            move(id, by: steps)
        }
    }

    private func move(_ id: RewritePreset.ID, by steps: Int) {
        preferences.rewritePresets = RewritePresetEditing.moving(id, by: steps, in: preferences.rewritePresets)
    }

    // MARK: Editor

    private func closeEditor(of id: RewritePreset.ID) {
        if draft?.original?.id == id { draft = nil }
    }

    private func save() {
        guard var current = draft else { return }
        if let saved = RewritePresetEditing.saving(current, into: preferences.rewritePresets) {
            preferences.rewritePresets = saved
            draft = nil
        } else {
            current.triedToSave = true
            draft = current
        }
    }
}

/// Handle, number key, symbol, name over the prompt's start, its shortcut, and the buttons. The number keeps its space when there
/// is none, so the names line up.
private struct PresetRow<Handle: View, MenuItems: View>: View {
    var preset: RewritePreset
    var number: Int?
    /// For the recorder, which refuses a shortcut another preset has.
    var allPresets: [RewritePreset]
    var isEditing: Bool
    var onEdit: () -> Void
    var onToggleHidden: () -> Void
    @ViewBuilder var handle: Handle
    @ViewBuilder var menu: MenuItems

    var body: some View {
        let summary = RewritePresetEditing.summary(preset)
        HStack(spacing: 10) {
            handle
            ZStack {
                if let number { KeyCap("\(number)") }
            }
            .frame(width: 26)
            .accessibilityHidden(true)
            Image(systemName: preset.symbolName)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .opacity(preset.isHidden ? 0.6 : 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.name)
                    .font(.system(size: 13))
                    .foregroundStyle(preset.isHidden ? .secondary : .primary)
                    .accessibilityLabel(spokenName)
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(preset.id == .translate ? 2 : 1)
                    .help(summary)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            ShortcutRecorder(name: preset.id.shortcutName, presets: allPresets, width: 130)
                .help(preset.id == .translate ? tr("Opens the panel with the languages") : tr("Rewrites the selected text without the panel"))
                .accessibilityLabel(tr("Shortcut for \(preset.name)"))
            if preset.id != .translate {
                Button(tr("Edit"), action: onEdit)
                    .buttonStyle(.soft)
                    .disabled(isEditing)
                    .accessibilityLabel(tr("Edit \(preset.name)"))
            }
            HStack(spacing: 2) {
                Button(action: onToggleHidden) {
                    Image(systemName: preset.isHidden ? "eye.slash" : "eye")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(preset.isHidden ? tr("Show in the panel") : tr("Hide from the panel"))
                .accessibilityLabel(preset.isHidden ? tr("Show \(preset.name)") : tr("Hide \(preset.name)"))
                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(tr("More"))
                .accessibilityLabel(tr("More for \(preset.name)"))
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .accessibilityElement(children: .contain)
    }

    private var spokenName: String {
        if preset.isHidden { return tr("\(preset.name), hidden") }
        return number.map { tr("\(preset.name), key \($0)") } ?? preset.name
    }
}

/// The name, the multi-line prompt, what is wrong (in red), and Restore Default / Cancel / Save.
private struct PresetEditor: View {
    @Binding var draft: RewritePresetEditing.Draft
    var existing: [RewritePreset]
    var onCancel: () -> Void
    var onSave: () -> Void

    private enum Field { case name, prompt }
    @FocusState private var focusedField: Field?

    var body: some View {
        let problems = draft.visibleProblems(in: existing)
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(draft.original.map { tr("Edit \($0.name)") } ?? tr("New Preset"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: tr("Name"))
                    TextField(tr("Name"), text: $draft.name, prompt: Text(verbatim: tr("For my boss")))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                        .frame(maxWidth: 260)
                        .labelsHidden()
                        .focused($focusedField, equals: .name)
                        // Tab would skip the text box below and go to the settings search.
                        .onKeyPress(keys: [.tab]) { press in
                            guard press.modifiers.isEmpty else { return .ignored }
                            focusedField = .prompt
                            return .handled
                        }
                        .accessibilityLabel(tr("Name"))
                }

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: tr("Prompt"))
                    TextEditor(text: $draft.prompt)
                        .font(.system(size: 13))
                        .focused($focusedField, equals: .prompt)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 6)
                        .frame(minHeight: 96, maxHeight: 180)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Theme.cardStroke)
                        }
                        .accessibilityLabel(tr("Prompt"))
                    Text(verbatim: tr("Say what to do with the text, like “Make it polite and keep it under three sentences.”"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !problems.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(problems.map(\.message), id: \.self) { ProblemLine(text: $0) }
                    }
                }

                HStack(spacing: 8) {
                    if draft.canRestoreDefault {
                        Button(tr("Restore Default")) { draft.restoreDefault() }
                            .buttonStyle(.soft)
                    }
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
        // A turn later, because the field cannot always take the focus while it is still being added.
        .onAppear { DispatchQueue.main.async { focusedField = .name } }
    }
}

#Preview("Rewrite") {
    RewritePage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
