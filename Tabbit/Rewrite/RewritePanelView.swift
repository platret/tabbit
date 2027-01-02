import SwiftUI

/// What the panel's buttons do. The controller supplies these; previews use `.inert`.
struct RewritePanelActions {
    var replace: () -> Void
    var copy: () -> Void
    var close: () -> Void

    static let inert = RewritePanelActions(replace: {}, copy: {}, close: {})
}

/// The rewrite panel: original excerpt, the presets' chips (or the Translate row's languages), a custom instruction
/// field that can be saved as a preset, and the streamed result.
struct RewritePanelView: View {
    static let cornerRadius: CGFloat = 14

    @Bindable var session: RewriteSession
    let actions: RewritePanelActions
    /// The size the user gave the panel.
    var layout = RewritePanelLayout()
    /// Reports the ideal size whenever the content changes, so the window can follow it.
    var onSizeChange: (CGSize) -> Void = { _ in }
    /// Reports the height of the result area, nil when it goes away.
    var onResultHeightChange: (CGFloat?) -> Void = { _ in }

    @FocusState private var isInstructionFocused: Bool
    @FocusState private var isPresetNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            originalExcerpt
            // With every preset hidden there is no row at all, so no gap either.
            if !session.presets.isEmpty {
                chips
            }
            VStack(alignment: .leading, spacing: 8) {
                instructionField
                if session.isNamingPreset {
                    presetNameRow
                } else if session.showsPresetSaved {
                    presetSavedNote
                }
            }
            if session.phase != .choosing {
                RewriteResultSection(session: session, actions: actions, layout: layout,
                                     onHeightChange: onResultHeightChange)
            }
        }
        .padding(14)
        .frame(width: layout.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        // Any spot without a control moves the panel.
        .background { WindowMoveArea() }
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        // The window follows the content's height (a result arriving, the language row). A size preference read
        // from a background GeometryReader never reached the panel on current macOS, so the result was cut off.
        .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { onSizeChange($0) })
        .onChange(of: session.instructionFocusRequest) { isInstructionFocused = true }
    }

    private var chips: some View {
        RewriteFlowLayout(spacing: 6) {
            if session.isPickingLanguage {
                RewriteChip(title: RewriteTranslation.title, symbolName: RewriteTranslation.symbolName,
                            number: RewritePresetKeys.backNumber(in: session.presets, languageCount: session.offeredLanguages.count),
                            isActive: true) { session.toggleLanguages() }
                ForEach(Array(session.offeredLanguages.enumerated()), id: \.element) { index, language in
                    RewriteChip(title: language.nativeName, symbolName: nil, number: index + 1,
                                isActive: session.activeLanguage == language) { session.translate(into: language) }
                }
            } else {
                ForEach(session.presets) { preset in
                    RewriteChip(title: preset.name, symbolName: preset.symbolName,
                                number: RewritePresetKeys.number(of: preset.id, in: session.presets),
                                isActive: session.activePreset == preset.id) { session.choose(preset.id) }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            HStack(spacing: 7) {
                RewriteMascot(size: 18)
                Text(tr("Rewrite"))
                    .font(.system(size: 13, weight: .semibold))
                if let app = session.sourceAppName {
                    Text(tr("in \(app)"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .allowsHitTesting(false)
            Spacer(minLength: 8)
            Button(action: actions.close) {
                HStack(spacing: 5) {
                    RewriteKeycap(label: "esc")
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Close"))
            .accessibilityLabel(tr("Close"))
        }
    }

    private var originalExcerpt: some View {
        HStack(alignment: .top, spacing: 8) {
            Capsule()
                .fill(Color.primary.opacity(0.18))
                .frame(width: 2.5)
            Text(session.originalText.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .allowsHitTesting(false)
        .accessibilityLabel(tr("Selected text"))
    }

    private var instructionField: some View {
        HStack(spacing: 7) {
            Image(systemName: "text.cursor")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(tr("Describe a change…"), text: $session.customInstruction)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($isInstructionFocused)
                .onSubmit { session.submitCustomInstruction() }
            if session.canSaveAsPreset {
                Button(action: session.startNamingPreset) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 15)
                        // Easier to hit than it looks, without making the field taller.
                        .contentShape(Rectangle().inset(by: -5))
                }
                .buttonStyle(.plain)
                .help(tr("Save as preset"))
                .accessibilityLabel(tr("Save as preset"))
            }
            // While a preset is being named, Return saves it instead.
            if !session.customInstruction.isEmpty, !session.isNamingPreset {
                RewriteKeycap(label: "↩")
            }
        }
        .modifier(RewriteFieldBackground(isFocused: isInstructionFocused))
    }

    /// Names the instruction as a preset, right under it.
    private var presetNameRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        // As wide as the text cursor above it, so the two texts line up.
                        .frame(width: 14)
                    TextField(tr("Name this preset"), text: $session.presetName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .focused($isPresetNameFocused)
                        .onSubmit { session.saveAsPreset() }
                        .accessibilityLabel(tr("Preset name"))
                }
                .modifier(RewriteFieldBackground(isFocused: isPresetNameFocused))
                Button(tr("Cancel")) { session.cancelNamingPreset() }
                Button(tr("Save")) { session.saveAsPreset() }
                    .disabled(session.presetProblem != nil)
            }
            .font(.system(size: 12))
            if let problem = session.presetProblem {
                ProblemLine(text: problem.message)
            }
        }
        // Asked for while the field is still being added, the focus often stays in the instruction field, and the name
        // is typed over the instruction.
        .onAppear { DispatchQueue.main.async { isPresetNameFocused = true } }
    }

    private var presetSavedNote: some View {
        Label(tr("Saved. You’ll see it the next time you open this panel."), systemImage: "checkmark")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .onAppear { AccessibilityNotification.Announcement(tr("Preset saved")).post() }
    }
}

/// The rounded box around the panel's text fields.
private struct RewriteFieldBackground: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1), lineWidth: 0.75)
                    )
            )
    }
}

/// The preview of the rewrite and the buttons that act on it.
private struct RewriteResultSection: View {
    @Bindable var session: RewriteSession
    let actions: RewritePanelActions
    let layout: RewritePanelLayout
    let onHeightChange: (CGFloat?) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 6) {
                Text(session.lastInstruction?.label ?? "")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                if session.isStreaming {
                    ProgressView()
                        .controlSize(.mini)
                }
                Spacer(minLength: 0)
                changesSwitch
            }
            preview
            footer
        }
    }

    /// Marks the changes or shows the plain result. A rewrite that changed nothing says so instead.
    @ViewBuilder
    private var changesSwitch: some View {
        if session.canShowChanges {
            Picker(tr("Show"), selection: $session.showsChanges) {
                Text(tr("Changes")).tag(true)
                Text(tr("Result")).tag(false)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
            .help(tr("Show what changed, or just the result (⌘D)"))
        } else if session.changes != nil {
            Text(tr("No changes"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch session.phase {
        case .choosing:
            EmptyView()
        case .streaming(let text), .done(let text):
            // One container for the loading lines and the text: with a height of their own each, the lines going away
            // would report that the result is gone.
            ZStack(alignment: .top) {
                if text.isEmpty, session.isStreaming {
                    RewriteShimmer()
                        .padding(.vertical, 3)
                } else {
                    resultText(text)
                }
            }
            .modifier(RewriteResultHeight(layout: layout, onChange: onHeightChange))
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func resultText(_ text: String) -> some View {
        ScrollView {
            Group {
                if session.showsChanges, let changes = session.changes {
                    // Not selectable: a copied part would mix the old words with the new ones.
                    Text(RewriteChangesText.attributed(changes, scheme: colorScheme))
                        .accessibilityLabel(RewriteChangesText.spoken(changes))
                } else {
                    Text(text)
                        .textSelection(.enabled)
                }
            }
            .font(.system(size: 13))
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                session.retry()
            } label: {
                Label(tr("Try again"), systemImage: "arrow.clockwise")
            }
            .disabled(session.isStreaming || session.lastInstruction == nil)
            .help(tr("Try again (⌘R)"))

            Button {
                actions.copy()
            } label: {
                Label(tr("Copy"), systemImage: "doc.on.doc")
            }
            .disabled(session.result == nil)
            .help(tr("Copy (⌘C)"))

            Spacer(minLength: 0)

            Button(action: actions.replace) {
                HStack(spacing: 6) {
                    Text(tr("Replace"))
                    Text("↩")
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(0.75)
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.result == nil)
            .help(tr("Replace the selection (Return)"))
        }
        .controlSize(.regular)
        .labelStyle(.titleAndIcon)
        .font(.system(size: 12))
    }
}

/// As tall as the result, up to the height the user chose; exactly that height once they dragged it.
private struct RewriteResultHeight: ViewModifier {
    let layout: RewritePanelLayout
    let onChange: (CGFloat?) -> Void

    func body(content: Content) -> some View {
        content
            .frame(minHeight: layout.keepsResultHeight ? layout.resultHeight : nil, maxHeight: layout.resultHeight, alignment: .top)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { onChange($0) })
            .onDisappear { onChange(nil) }
    }
}

// MARK: - Previews

@MainActor
private func previewPanel(_ phase: RewriteSession.Phase, instruction: RewriteInstruction? = nil,
                          sourceLanguage: WritingLanguage? = nil, picksLanguage: Bool = false) -> some View {
    let session = RewriteSession(
        originalText: "hey, can u send me the numbers for q3 before friday? need them for the board deck. thx",
        sourceAppName: "Mail",
        backend: { nil },
        writerName: "",
        sourceLanguage: sourceLanguage,
        phase: phase,
        lastInstruction: instruction
    )
    if picksLanguage { session.toggleLanguages() }
    return RewritePanelView(session: session, actions: .inert)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: RewritePanelView.cornerRadius, style: .continuous))
        .padding(24)
}

#Preview("Choosing") {
    previewPanel(.choosing)
}

#Preview("Streaming") {
    previewPanel(.streaming(""), instruction: RewriteInstruction(tone: .professional, custom: nil))
}

#Preview("Done") {
    previewPanel(
        .done("Hi, could you send me the Q3 figures before Friday? I need them for the board presentation. Thank you!"),
        instruction: RewriteInstruction(tone: .professional, custom: nil)
    )
}

#Preview("Translate") {
    previewPanel(
        .done("Hallo, könntest du mir die Q3-Zahlen bis Freitag schicken? Ich brauche sie für die Präsentation. Danke!"),
        instruction: RewriteInstruction(translation: .german, custom: nil),
        sourceLanguage: .english,
        picksLanguage: true
    )
}

#Preview("Error") {
    previewPanel(
        .failed("Couldn’t rewrite this time. The model stopped unexpectedly."),
        instruction: RewriteInstruction(tone: .shorter, custom: "keep it under 20 words")
    )
}
