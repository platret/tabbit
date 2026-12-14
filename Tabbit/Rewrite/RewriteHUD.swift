import AppKit
import SwiftUI

/// A short message in a pill near the caret that fades away on its own ("Select some text first").
@MainActor
final class RewriteHUD {
    private var panel: RewritePanelWindow?
    private var dismissal: Task<Void, Never>?

    private static let displayDuration: Duration = .seconds(2.2)
    private static let fadeDuration: TimeInterval = 0.18

    /// - Parameter anchor: caret or mouse rect in AppKit global coordinates.
    func show(_ message: String, near anchor: CGRect) {
        hide()
        let hostingView = NSHostingView(rootView: RewriteHUDView(message: message))
        let size = hostingView.fittingSize
        let frame = RewritePlacement.centeredFrame(
            size: size,
            anchor: anchor,
            preferred: .below,
            visible: RewriteSelectionGeometry.visibleFrame(containing: anchor),
            gap: 8
        )
        let panel = RewritePanelWindow(contentRect: frame, allowsKey: false)
        panel.ignoresMouseEvents = true
        panel.setContent(hostingView, cornerRadius: size.height / 2)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAccessibility.post(
            element: panel,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        dismissal = Task { [weak self] in
            try? await Task.sleep(for: Self.displayDuration)
            guard !Task.isCancelled else { return }
            self?.fadeOut()
        }
    }

    func hide() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func fadeOut() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard self?.panel === panel else { return }
                self?.hide()
            }
        }
    }
}

struct RewriteHUDView: View {
    let message: String

    var body: some View {
        HStack(spacing: 7) {
            RewriteMascot(size: 16)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
        }
        .padding(.leading, 9)
        .padding(.trailing, 13)
        .padding(.vertical, 7)
        .fixedSize()
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

#Preview("HUD") {
    RewriteHUDView(message: "Select some text first")
        .background(.regularMaterial, in: Capsule())
        .padding(24)
}
