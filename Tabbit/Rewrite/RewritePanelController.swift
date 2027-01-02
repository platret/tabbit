import AppKit
import SwiftUI

/// Shows the rewrite panel next to the selection and routes its keyboard shortcuts.
///
/// The panel is non-activating: it becomes key so number keys, Return and Esc reach it, but Tabbit never
/// becomes the active app, so the app the user is writing in stays frontmost with its selection intact.
@MainActor
final class RewritePanelController: NSObject, NSWindowDelegate {
    /// Called when the panel lost key status because the user clicked somewhere else.
    var onResignKey: (() -> Void)?

    private var panel: RewritePanelWindow?
    private var session: RewriteSession?
    private var actions: RewritePanelActions = .inert
    private var keyMonitor: Any?
    private var firstResponderObservation: NSKeyValueObservation?
    /// The session's last focus request before the latest key press, see `firstResponderChanged`.
    private var settledFocusRequest = 0
    private var anchor: CGRect = .zero
    private var side: RewritePlacement.Side = .below

    private var layout = RewritePanelLayout()
    private var rememberSize: (RewritePanelSize) -> Void = { _ in }
    private var resizeArea: RewriteResizeArea?
    private var contentSize: CGSize = .zero
    /// Where the user put the panel. nil until they move or resize it: it then follows the selection.
    private var pin: RewritePlacement.Pin?
    private var resize: RewritePanelResize?
    private var restingEdgeAfterResize: RewritePanelEdges = .top
    /// The frame set last from here, to tell the user's moves from the panel's own.
    private var placedFrame: CGRect = .zero

    private static let gap: CGFloat = 8
    /// Height of the panel without its result; with the result's largest height it picks a side it will not outgrow.
    private static let expectedHeightWithoutResult: CGFloat = 220
    /// The panel's content is inset by its padding; shift it left so the text lines up with the selection.
    private static let leadingInset: CGFloat = 14

    var isVisible: Bool { panel?.isVisible ?? false }

    /// - Parameters:
    ///   - anchor: the selection in AppKit global coordinates.
    ///   - size: the size the user gave the panel last time.
    ///   - rememberSize: called when they change it.
    func show(session: RewriteSession, actions: RewritePanelActions, anchor: CGRect,
              size panelSize: RewritePanelSize = .standard, rememberSize: @escaping (RewritePanelSize) -> Void = { _ in }) {
        close()
        self.session = session
        self.actions = actions
        self.anchor = anchor
        self.rememberSize = rememberSize
        pin = nil
        let visible = RewriteSelectionGeometry.visibleFrame(containing: anchor)
        layout = RewritePanelLayout(size: panelSize)
        layout.limit.width = visible.width - 2 * RewritePlacement.screenMargin

        let hostingView = NSHostingView(
            rootView: RewritePanelView(session: session, actions: actions, layout: layout,
                                       onSizeChange: { [weak self] in self?.contentSizeChanged($0) },
                                       onResultHeightChange: { [weak self] in self?.resultHeightChanged($0) })
        )
        contentSize = hostingView.fittingSize
        side = RewritePlacement.side(forHeight: Self.expectedHeightWithoutResult + layout.resultHeight,
                                     anchor: anchor, visible: visible, gap: Self.gap)
        let frame = placement(for: contentSize, visible: visible)
        placedFrame = frame

        let panel = RewritePanelWindow(contentRect: frame, allowsKey: true)
        panel.setContent(hostingView, cornerRadius: RewritePanelView.cornerRadius)
        panel.delegate = self
        addResizeArea(to: panel)
        panel.setAccessibilityTitle(tr("Rewrite"))
        self.panel = panel

        panel.makeKeyAndOrderFront(nil)
        // Keep keyboard focus off the instruction field so number keys pick presets; typing still lands in it.
        panel.makeFirstResponder(nil)
        followFirstResponder(of: panel, for: session)
        installKeyMonitor()
    }

    /// Internal for tests, which use a window of their own.
    func followFirstResponder(of panel: NSWindow, for session: RewriteSession) {
        settledFocusRequest = session.instructionFocusRequest
        firstResponderObservation = panel.observe(\.firstResponder) { [weak self, weak session] panel, _ in
            MainActor.assumeIsolated {
                guard let session else { return }
                self?.firstResponderChanged(in: panel, session: session)
            }
        }
    }

    func close() {
        removeKeyMonitor()
        firstResponderObservation = nil
        guard let panel else { return }
        panel.delegate = nil
        panel.orderOut(nil)
        self.panel = nil
        resizeArea = nil
        resize = nil
        session = nil
        actions = .inert
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        onResignKey?()
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel, resize == nil, panel.frame != placedFrame else { return }
        placedFrame = panel.frame
        pin = RewritePlacement.Pin([.top, .left], of: panel.frame)
        updateLimit()
    }

    // MARK: Layout

    private func contentSizeChanged(_ size: CGSize) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        contentSize = size
        updateLimit()
        let frame = placement(for: size, visible: visibleFrame)
        guard frame != panel.frame else { return }
        placedFrame = frame
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func resultHeightChanged(_ height: CGFloat?) {
        layout.shownResultHeight = height
        resizeArea?.resizesHeight = height != nil
        updateLimit()
    }

    /// Height of everything but the result area, nil without one.
    private var otherHeight: CGFloat? {
        layout.shownResultHeight.map { contentSize.height - $0 }
    }

    /// The screen the panel is on: the selection's, until the user moves it to another one.
    private var visibleFrame: CGRect {
        RewriteSelectionGeometry.visibleFrame(containing: pin == nil ? anchor : placedFrame)
    }

    /// Keeps the buttons under the result on the screen, however tall the panel was on a larger one.
    private func updateLimit() {
        let visible = visibleFrame
        var limit = layout.limit
        limit.width = visible.width - 2 * RewritePlacement.screenMargin
        if let otherHeight { limit.height = visible.height - 2 * RewritePlacement.screenMargin - otherHeight }
        if limit != layout.limit { layout.limit = limit }
    }

    private func placement(for size: CGSize, visible: CGRect) -> CGRect {
        if let pin { return RewritePlacement.frame(size: size, pin: pin, visible: visible) }
        return RewritePlacement.frame(size: size, anchor: anchor, side: side, visible: visible, gap: Self.gap, leadingInset: Self.leadingInset)
    }

    // MARK: Resizing

    private func addResizeArea(to panel: RewritePanelWindow) {
        guard let content = panel.contentView else { return }
        let area = RewriteResizeArea(frame: content.bounds)
        area.autoresizingMask = [.width, .height]
        area.resizesHeight = layout.shownResultHeight != nil
        area.onBegin = { [weak self] in self?.beginResize($0) }
        area.onDrag = { [weak self] in self?.continueResize($0) }
        area.onEnd = { [weak self] in self?.endResize() }
        content.addSubview(area)
        resizeArea = area
    }

    /// The edge that stays when only the width changes, or the content's height: the one next to the selection.
    private var restingEdge: RewritePanelEdges {
        guard let pin else { return side == .below ? .top : .bottom }
        return pin.edges.intersection([.top, .bottom])
    }

    private func beginResize(_ edges: RewritePanelEdges) {
        guard let panel else { return }
        resize = RewritePanelResize(edges: edges, startFrame: panel.frame, visible: visibleFrame)
        restingEdgeAfterResize = restingEdge
        var fixed: RewritePanelEdges = edges.contains(.left) ? .right : .left
        if edges.contains(.top) {
            fixed.insert(.bottom)
        } else {
            fixed.formUnion(edges.contains(.bottom) ? .top : restingEdge)
        }
        pin = RewritePlacement.Pin(fixed, of: panel.frame)
    }

    /// The view takes the new size, and the window follows in `contentSizeChanged`.
    private func continueResize(_ translation: CGSize) {
        guard let resize else { return }
        let size = resize.size(from: layout.size, translation: translation, otherHeight: otherHeight)
        if otherHeight != nil, !resize.edges.isDisjoint(with: [.top, .bottom]) { layout.keepsResultHeight = true }
        if size != layout.size { layout.size = size }
    }

    private func endResize() {
        guard let panel, resize != nil else { return }
        resize = nil
        pin = RewritePlacement.Pin(restingEdgeAfterResize.union(.left), of: panel.frame)
        rememberSize(layout.size)
    }

    // MARK: Keyboard

    /// AppKit selects the whole field when it takes focus, so the next key would replace what was just typed. When the
    /// session asked for the focus, the caret goes after the text instead. That holds until the next key, not just for
    /// the first field: on Return the name field takes the focus once more before the instruction field gets it.
    /// The select-all happens after the responder changes, hence the extra turn of the run loop.
    private func firstResponderChanged(in panel: NSWindow, session: RewriteSession) {
        guard settledFocusRequest != session.instructionFocusRequest, let editor = panel.firstResponder as? NSTextView else { return }
        DispatchQueue.main.async {
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Returns true when the event was a panel shortcut and must not reach the responder chain.
    private func handle(_ event: NSEvent) -> Bool {
        guard let panel, let session, event.window === panel else { return false }
        settledFocusRequest = session.instructionFocusRequest
        let command = RewriteKeyCommand.command(
            keyCode: event.keyCode,
            characters: event.characters,
            modifiers: event.modifierFlags,
            isRepeat: event.isARepeat,
            isEditingText: panel.firstResponder is NSText,
            hasResult: session.result != nil,
            canRetry: session.lastInstruction != nil && !session.isStreaming,
            canShowChanges: session.canShowChanges,
            isNaming: session.isNamingPreset,
            presets: session.presets,
            languages: session.isPickingLanguage ? session.offeredLanguages : nil
        )
        switch command {
        case .choosePreset(let id): session.choose(id)
        case .toggleLanguages: session.toggleLanguages()
        case .chooseLanguage(let language): session.translate(into: language)
        case .replace: actions.replace()
        case .copy: actions.copy()
        case .retry: session.retry()
        case .toggleChanges: session.showsChanges.toggle()
        case .close: actions.close()
        case .cancelNaming: session.cancelNamingPreset()
        case .typeInstruction(let characters): session.typeIntoInstruction(characters)
        case .ignore: break
        case nil: return false
        }
        return true
    }
}
