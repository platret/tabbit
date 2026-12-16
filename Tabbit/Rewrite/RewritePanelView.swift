import SwiftUI

/// What the panel's buttons do. The controller supplies these; previews use `.inert`.
struct RewritePanelActions {
    var replace: () -> Void
    var copy: () -> Void
    var close: () -> Void

    static let inert = RewritePanelActions(replace: {}, copy: {}, close: {})
}

/// The rewrite panel: original excerpt, tone chips (or the Translate row's languages), a custom instruction field and
/// the streamed result.
struct RewritePanelView: View {
    static let width: CGFloat = 392
    static let cornerRadius: CGFloat = 14

    @Bindable var session: RewriteSession
    let actions: RewritePanelActions
    /// Reports the ideal size whenever the content changes, so the window can follow it.
    var onSizeChange: (CGSize) -> Void = { _ in }

    @FocusState private var isInstructionFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            originalExcerpt
            RewriteFlowLayout(spacing: 6) {
                if session.isPickingLanguage {
                    RewriteChip(title: RewriteTranslation.title, symbolName: RewriteTranslation.symbolName,
                                number: RewriteTranslation.shortcutNumber, isActive: true) { session.toggleLanguages() }
                    ForEach(Array(session.offeredLanguages.enumerated()), id: \.element) { index, language in
                        RewriteChip(title: language.nativeName, symbolName: nil, number: index + 1,
                                    isActive: session.activeLanguage == language) { session.translate(into: language) }
                    }
                } else {
                    ForEach(RewriteTone.allCases) { tone in
                        RewriteChip(title: tone.title, symbolName: tone.symbolName, number: tone.shortcutNumber,
                                    isActive: session.activeTone == tone) { session.choose(tone) }
                    }
                    RewriteChip(title: RewriteTranslation.title, symbolName: RewriteTranslation.symbolName,
                                number: RewriteTranslation.shortcutNumber,
                                isActive: session.activeLanguage != nil) { session.toggleLanguages() }
                }
            }
            instructionField
            if session.phase != .choosing {
                RewriteResultSection(session: session, actions: actions)
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        // The window follows the content's height (a result arriving, the language row). A size preference read
        // from a background GeometryReader never reached the panel on current macOS, so the result was cut off.
        .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { onSizeChange($0) })
        .onChange(of: session.instructionFocusRequest) { isInstructionFocused = true }
    }

    private var header: some View {
        HStack(spacing: 7) {
            RewriteMascot(size: 18)
            Text("Rewrite")
                .font(.system(size: 13, weight: .semibold))
            if let app = session.sourceAppName {
                Text("in \(app)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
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
            .help("Close")
            .accessibilityLabel("Close")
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
        .accessibilityLabel("Selected text")
    }

    private var instructionField: some View {
        HStack(spacing: 7) {
            Image(systemName: "text.cursor")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Describe a change…", text: $session.customInstruction)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($isInstructionFocused)
                .onSubmit { session.submitCustomInstruction() }
            if !session.customInstruction.isEmpty {
                RewriteKeycap(label: "↩")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isInstructionFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1), lineWidth: 0.75)
                )
        )
    }
}

/// The preview of the rewrite and the buttons that act on it.
private struct RewriteResultSection: View {
    let session: RewriteSession
    let actions: RewritePanelActions

    private static let maxPreviewHeight: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 6) {
                Text(session.lastInstruction?.label ?? "")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if session.isStreaming {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            preview
            footer
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch session.phase {
        case .choosing:
            EmptyView()
        case .streaming(let text) where text.isEmpty:
            RewriteShimmer()
                .padding(.vertical, 3)
        case .streaming(let text), .done(let text):
            ScrollView {
                Text(text)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: Self.maxPreviewHeight)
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

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                session.retry()
            } label: {
                Label("Try again", systemImage: "arrow.clockwise")
            }
            .disabled(session.isStreaming || session.lastInstruction == nil)
            .help("Try again (⌘R)")

            Button {
                actions.copy()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .disabled(session.result == nil)
            .help("Copy (⌘C)")

            Spacer(minLength: 0)

            Button(action: actions.replace) {
                HStack(spacing: 6) {
                    Text("Replace")
                    Text("↩")
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(0.75)
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.result == nil)
            .help("Replace the selection (Return)")
        }
        .controlSize(.regular)
        .labelStyle(.titleAndIcon)
        .font(.system(size: 12))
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
