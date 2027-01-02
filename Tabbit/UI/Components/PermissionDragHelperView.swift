import AppKit
import SwiftUI

// MARK: - Card

/// The card's content. `snapshot` draws it without the AppKit parts (drag source, material) for review renders.
struct PermissionDragHelperView: View {
    var state: PermissionDragHelperState
    var icon: NSImage
    var snapshot = false
    var onClose: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 at rest, 1 at the top of a nudge.
    @State private var lift: CGFloat = 0

    private var phase: PermissionDragHelperPhase { state.phase }
    private var canDrag: Bool { !state.hasOverrideList }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            iconWell
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: phase == .granted ? "checkmark.circle.fill" : "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(phase == .granted ? Theme.positive : BunnyStyle.brandOrange)
                        .offset(y: -4 * lift)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                    Text(PermissionDragHelperCopy.headline(phase, listed: state.listed, canDrag: canDrag))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .contentTransition(.opacity)
                }
                Text(PermissionDragHelperCopy.detail(phase, kind: state.kind, listed: state.listed,
                                                     canDrag: canDrag))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 14)
        .padding(.trailing, 36)
        .padding(.vertical, 14)
        .frame(width: PermissionDragHelperLayout.width)
        .background {
            if snapshot {
                RoundedRectangle(cornerRadius: PermissionDragHelperLayout.cornerRadius, style: .continuous)
                    .fill(Theme.card)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: PermissionDragHelperLayout.cornerRadius, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        }
        .overlay(alignment: .topTrailing) { HelperCloseButton(snapshot: snapshot, action: onClose) }
        .task(id: phase) { await nudge() }
        .accessibilityElement(children: .contain)
    }

    private var iconWell: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: 56, height: 56)
            .opacity(state.isDragging ? 0.35 : 1)
            // VoiceOver reads the drag source on top of it instead, which says what to do with it.
            .accessibilityHidden(true)
            .overlay {
                if !snapshot && phase != .granted && canDrag {
                    PermissionDragSource(icon: icon,
                                         label: PermissionDragHelperCopy.iconLabel(phase),
                                         onDragChanged: { dragging in state.isDragging = dragging },
                                         onDropped: {
                                             guard state.phase == .waiting else { return }
                                             withAnimation(.easeOut(duration: 0.25)) { state.phase = .dropped }
                                         })
                }
            }
            .offset(y: -7 * lift)
            .rotationEffect(.degrees(-4 * lift), anchor: .bottom)
            .frame(width: 60, height: 60)
    }

    /// A few gentle hops of the icon (and its arrow) to say "pick me up", then rest. None with Reduce Motion.
    private func nudge() async {
        guard !snapshot, !reduceMotion, phase == .waiting, canDrag else {
            lift = 0
            return
        }
        var last: TimeInterval = 0
        for time in PermissionDragHelperMotion.nudgeTimes {
            try? await Task.sleep(for: .seconds(time - last))
            last = time
            guard !Task.isCancelled else { return }
            if state.isDragging { continue }
            withAnimation(.easeOut(duration: 0.2)) { lift = 1 }
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.spring(response: 0.45, dampingFraction: 0.42)) { lift = 0 }
        }
    }
}

/// An 18 pt circle drawn, a 36 pt square to click: the card is reached from another app, by mouse.
struct HelperCloseButton: View {
    var snapshot: Bool
    var action: () -> Void

    var body: some View {
        Image(systemName: "xmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 18, height: 18)
            .background(Theme.control, in: Circle())
            .accessibilityHidden(true)
            .padding(9)
            .overlay {
                if !snapshot { ClickTarget(label: tr("Close helper"), action: action) }
            }
    }
}

// MARK: - AppKit pieces

/// The icon as a real drag source: an AppKit view, because System Settings' privacy lists take a dragged app
/// bundle the way Finder hands it over, which SwiftUI's `onDrag` does not reliably do.
private struct PermissionDragSource: NSViewRepresentable {
    var icon: NSImage
    var label: String
    var onDragChanged: (Bool) -> Void
    var onDropped: () -> Void

    func makeNSView(context: Context) -> DragSourceView {
        let view = DragSourceView()
        update(view)
        return view
    }

    func updateNSView(_ view: DragSourceView, context: Context) { update(view) }

    private func update(_ view: DragSourceView) {
        view.icon = icon
        view.setAccessibilityLabel(label)
        view.onDragChanged = onDragChanged
        view.onDropped = onDropped
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    var icon: NSImage?
    var bundleURL: URL = Bundle.main.bundleURL
    var onDragChanged: (Bool) -> Void = { _ in }
    var onDropped: () -> Void = {}
    private var mouseDownEvent: NSEvent?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(PermissionDragHelperCopy.iconLabel(.waiting))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.cursorUpdate, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.openHand.set() }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - start.locationInWindow.x
        let dy = event.locationInWindow.y - start.locationInWindow.y
        guard dx * dx + dy * dy >= 9 else { return }
        mouseDownEvent = nil
        let item = NSDraggingItem(pasteboardWriter: PermissionDragPayload.writer(for: bundleURL))
        item.setDraggingFrame(bounds, contents: icon)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
        onDragChanged(true)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? PermissionDragPayload.operations : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragChanged(false)
        if !operation.isEmpty { onDropped() }
    }
}

/// A plain click target for a non-key panel: acts on mouse up inside, on the first click, and to VoiceOver.
private struct ClickTarget: NSViewRepresentable {
    var label: String
    var action: () -> Void

    func makeNSView(context: Context) -> ClickTargetView {
        let view = ClickTargetView()
        view.setAccessibilityLabel(label)
        view.action = action
        return view
    }

    func updateNSView(_ view: ClickTargetView, context: Context) {
        view.action = action
    }
}

private final class ClickTargetView: NSView {
    var action: () -> Void = {}

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        action()
    }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}
