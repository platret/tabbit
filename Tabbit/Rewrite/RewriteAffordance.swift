import AppKit
import KeyboardShortcuts
import SwiftUI

/// A tiny mascot button just above the end of a mouse selection. Clicking it opens the rewrite panel.
/// It hides itself after a few seconds, or when the user types.
@MainActor
final class RewriteAffordance {
    var onClick: (() -> Void)?

    private var panel: RewritePanelWindow?
    private var autoHide: Task<Void, Never>?

    private static let size = CGSize(width: 28, height: 28)
    private static let lifetime: Duration = .seconds(4)

    /// - Parameter selectionEnd: the last selected character in AppKit global coordinates.
    func show(above selectionEnd: CGRect) {
        hide()
        let anchor = CGRect(x: selectionEnd.maxX, y: selectionEnd.minY, width: 0, height: selectionEnd.height)
        let frame = RewritePlacement.centeredFrame(
            size: Self.size,
            anchor: anchor,
            preferred: .above,
            visible: RewriteSelectionGeometry.visibleFrame(containing: anchor),
            gap: 4
        )
        let button = RewriteAffordanceButton(shortcut: KeyboardShortcuts.getShortcut(for: .rewriteSelection)?.description) { [weak self] in
            self?.onClick?()
        }
        let panel = RewritePanelWindow(contentRect: frame, allowsKey: false)
        panel.setContent(RewriteFirstMouseHostingView(rootView: button), cornerRadius: Self.size.width / 2)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        autoHide = Task { [weak self] in
            try? await Task.sleep(for: Self.lifetime)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        autoHide?.cancel()
        autoHide = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct RewriteAffordanceButton: View {
    let shortcut: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            RewriteMascot(size: 19)
                .scaleEffect(isHovered ? 1.1 : 1)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay(Circle().strokeBorder(Color.primary.opacity(isHovered ? 0.25 : 0.12), lineWidth: 0.5))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .help(shortcut.map { tr("Rewrite the selection (\($0))") } ?? tr("Rewrite the selection"))
        .accessibilityLabel(tr("Rewrite the selection"))
    }
}

#Preview("Affordance") {
    RewriteAffordanceButton(shortcut: "⌥`", action: {})
        .background(.regularMaterial, in: Circle())
        .padding(24)
}
