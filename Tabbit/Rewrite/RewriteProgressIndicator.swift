import AppKit
import SwiftUI

/// The bunny next to the selection while a preset shortcut rewrites it: it thinks, then looks pleased once the text is in.
/// Clicks go through it. Problems show as a `RewriteHUD` message instead.
@MainActor
final class RewriteProgressIndicator: RewriteProgressPresenting {
    private let hud = RewriteHUD()
    private var panel: RewritePanelWindow?
    private var state: RewriteProgressState?
    private var dismissal: Task<Void, Never>?

    private static let size = CGSize(width: 32, height: 32)
    private static let successDuration: Duration = .seconds(1)

    func begin(at selectionEnd: CGRect) {
        hide()
        let anchor = CGRect(x: selectionEnd.maxX, y: selectionEnd.minY, width: 0, height: selectionEnd.height)
        let frame = RewritePlacement.centeredFrame(
            size: Self.size,
            anchor: anchor,
            preferred: .above,
            visible: RewriteSelectionGeometry.visibleFrame(containing: anchor),
            gap: 4
        )
        let state = RewriteProgressState()
        let panel = RewritePanelWindow(contentRect: frame, allowsKey: false)
        panel.ignoresMouseEvents = true
        panel.setContent(NSHostingView(rootView: RewriteProgressView(state: state)), cornerRadius: Self.size.width / 2)
        panel.orderFrontRegardless()
        self.panel = panel
        self.state = state
        announce(tr("Rewriting…"))
    }

    func succeed() {
        MascotClap.shared.clap()
        state?.isDone = true
        announce(tr("Rewritten"))
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: Self.successDuration)
            guard !Task.isCancelled else { return }
            self?.hidePanel()
        }
    }

    func end(message: String, near anchor: CGRect) {
        hidePanel()
        hud.show(message, near: anchor)
    }

    func hide() {
        hidePanel()
        hud.hide()
    }

    private func hidePanel() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
        state = nil
    }

    private func announce(_ message: String) {
        guard let panel else { return }
        NSAccessibility.post(
            element: panel,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
        )
    }
}

@MainActor
@Observable
final class RewriteProgressState {
    var isDone = false
}

struct RewriteProgressView: View {
    var state: RewriteProgressState

    var body: some View {
        BunnyView(mood: state.isDone ? .happy() : .thinking, size: 21,
                  style: .painted(BunnyStyle.brandOrange, eyes: .white))
            .frame(width: 32, height: 32)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

#Preview("Progress") {
    RewriteProgressView(state: RewriteProgressState())
        .background(.regularMaterial, in: Circle())
        .padding(24)
}
