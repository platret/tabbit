import AppKit
import Observation
import SwiftUI

// A small floating card above the Dock, shown while System Settings asks for one of Tabbit's permissions. It holds
// the real Tabbit icon, which can be dragged straight into the list in Privacy & Security, the same as dropping
// the app there from Finder. It slides away by itself once the permission is on.

// MARK: - Asking with the helper

extension PermissionsCenter {
    /// `request(_:)` (macOS's own prompt the first time, System Settings after that), then the drag helper:
    /// at once when System Settings opens, or once it comes forward after the prompt. `window` is the window the
    /// request came from (the key window when nil); closing it takes the helper away too. `source` is the screen
    /// that asked: it calls `PermissionDragHelper.shared.ownerLeft(source)` when it goes away.
    func requestWithDragHelper(_ kind: PermissionKind, source: PermissionDragHelperSource,
                               from window: NSWindow? = nil) {
        let window = window ?? NSApp.keyWindow
        let outcome = request(kind)
        let listed = PermissionDragHelperRules.probablyListed(after: outcome)
        switch PermissionDragHelperRules.plan(after: outcome) {
        case .none:
            break
        case .showNow:
            PermissionDragHelper.shared.show(for: kind, from: window, permissions: self, source: source,
                                             listed: listed)
        case .showWhenSystemSettingsOpens:
            PermissionDragHelper.shared.showWhenSystemSettingsOpens(for: kind, from: window, permissions: self,
                                                                    source: source, listed: listed)
        }
    }
}

// MARK: - Controller

/// Owns the one helper card. A new request replaces the card that is up.
@MainActor
final class PermissionDragHelper {
    static let shared = PermissionDragHelper()

    /// The permission the card is up for; nil when hidden.
    var kind: PermissionKind? { state?.kind }
    /// Where the card is in its little story; nil when hidden.
    var phase: PermissionDragHelperPhase? { state?.phase }
    var isShowing: Bool { panel != nil }
    /// Why the last card went away (for tests and logs).
    private(set) var lastDismissal: PermissionDragHelperDismissal?
    /// The card's frame (also when built off screen for tests); nil when hidden.
    var panelFrame: NSRect? { panel?.frame }
    /// True while a request that went through macOS's prompt waits for System Settings.
    var isArmed: Bool { armed != nil }

    private let ordersFront: Bool
    private var panel: NSPanel?
    private var state: PermissionDragHelperState?
    private var permissions: PermissionsCenter?
    private var shownAt = Date()
    /// The screen that asked for the card on screen.
    private var source: PermissionDragHelperSource?
    private weak var ownerWindow: NSWindow?
    private var hasOwnerWindow = false
    private var ownerCloseObserver: NSObjectProtocol?
    private var tick: Timer?
    private var isPolling = false
    /// Where the step-by-step card was last put. Somewhere else means the user moved it: then it stays there.
    private var guideOrigin: CGPoint?
    private var guideSettlesAt = Date()
    /// Bumped on every show and hide, so a late callback from an older card does nothing.
    private var generation = 0
    /// A request that went through macOS's prompt, waiting for System Settings to come forward.
    private var armed: ArmedRequest?
    private var workspaceObservers: [NSObjectProtocol] = []

    /// `ordersFront: false` builds the card without putting it on screen (unit tests).
    init(ordersFront: Bool = true) {
        self.ordersFront = ordersFront
    }

    /// Shows the card for `kind`, replacing any card that is up. Does nothing if the permission is already on.
    func show(for kind: PermissionKind, from window: NSWindow?, permissions: PermissionsCenter,
              source: PermissionDragHelperSource? = nil, listed: Bool = false) {
        armed = nil
        permissions.refresh()
        guard !permissions.isGranted(kind) else { return }
        if isShowing { tearDown(.replaced, animated: false) }
        watchWorkspace()

        generation += 1
        self.permissions = permissions
        self.source = source
        let state = PermissionDragHelperState(kind: kind, listed: listed, hasOverrideList: permissions.hasOverrideList,
                                              step: ordersFront ? PermissionGuideRules.step(windows: Self.systemSettingsWindows()) : .add,
                                              isLimited: permissions.isLimitedToChosenApps)
        self.state = state
        shownAt = Date()
        lastDismissal = nil
        follow(ownerWindow: window)

        let panel = makePanel(state: state)
        self.panel = panel
        if !isPolling {
            permissions.startPolling()
            isPolling = true
        }
        startTicking()
        guard ordersFront else { return }
        present(panel)
        // System Settings may still be starting up, with no window to find yet: look again for a little while.
        if !state.isGuide { followSystemSettingsScreen() }
    }

    /// Shows the card once System Settings comes forward, within a couple of minutes.
    func showWhenSystemSettingsOpens(for kind: PermissionKind, from window: NSWindow?,
                                     permissions: PermissionsCenter,
                                     source: PermissionDragHelperSource? = nil, listed: Bool = false) {
        watchWorkspace()
        armed = ArmedRequest(kind: kind, window: window, permissions: permissions, source: source, listed: listed,
                             until: Date().addingTimeInterval(PermissionDragHelperRules.armedLifetime))
    }

    /// The screen that asked went away (another tour step, another Settings page): its card, or its request
    /// waiting for System Settings, goes too. A card asked for by another screen stays.
    func ownerLeft(_ source: PermissionDragHelperSource) {
        if armed?.source == source { armed = nil }
        guard isShowing, self.source == source else { return }
        tearDown(.ownerLeft, animated: true)
    }

    /// Takes the card away (and forgets a request waiting for System Settings).
    func hide() {
        armed = nil
        guard isShowing else { return }
        tearDown(.closedByUser, animated: true)
    }

    /// One check of the rules: granted, owner window gone or timed out. Runs every second while the card is up.
    func evaluate(now: Date = Date()) {
        guard let state, state.phase != .granted else { return }
        let ownerOpen = !hasOwnerWindow || (ownerWindow.map { $0.isVisible || $0.isMiniaturized } ?? false)
        guard let reason = PermissionDragHelperRules.dismissal(granted: permissions?.isGranted(state.kind) ?? false,
                                                               shownAt: shownAt, now: now,
                                                               ownerWindowOpen: ownerOpen) else { return }
        if reason == .granted {
            celebrateThenLeave()
        } else {
            tearDown(reason, animated: true)
        }
    }

    // MARK: Lifecycle

    private func celebrateThenLeave() {
        guard let state else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { state.phase = .granted }
        if state.isGuide { fitGuide() }
        tick?.invalidate()
        tick = nil
        let generation = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + PermissionDragHelperRules.grantedLinger) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.tearDown(.granted, animated: true)
        }
    }

    private func tearDown(_ reason: PermissionDragHelperDismissal, animated: Bool) {
        generation += 1
        lastDismissal = reason
        tick?.invalidate()
        tick = nil
        if let ownerCloseObserver { NotificationCenter.default.removeObserver(ownerCloseObserver) }
        ownerCloseObserver = nil
        ownerWindow = nil
        hasOwnerWindow = false
        source = nil
        if isPolling {
            permissions?.stopPolling()
            isPolling = false
        }
        state = nil
        guard let panel else { return }
        self.panel = nil
        guard animated, panel.isVisible else {
            panel.orderOut(nil)
            panel.close()
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.18 : 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if !reduceMotion {
                panel.animator().setFrame(PermissionDragHelperLayout.offscreenFrame(for: panel.frame), display: true)
            }
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                panel.close()
            }
        }
    }

    private func follow(ownerWindow window: NSWindow?) {
        if let ownerCloseObserver { NotificationCenter.default.removeObserver(ownerCloseObserver) }
        ownerCloseObserver = nil
        ownerWindow = window
        hasOwnerWindow = window != nil
        guard let window else { return }
        let generation = generation
        ownerCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == generation, self.isShowing else { return }
                self.tearDown(.ownerWindowClosed, animated: true)
            }
        }
    }

    private func startTicking() {
        tick?.invalidate()
        let isGuide = state?.isGuide == true
        let timer = Timer(timeInterval: isGuide ? PermissionGuideRules.checkInterval : 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluate()
                if isGuide { self?.updateGuide(windows: Self.systemSettingsWindows()) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
    }

    /// System Settings coming forward shows an armed card and moves a shown one to its screen; System Settings
    /// quitting takes the card away.
    private func watchWorkspace() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == PermissionDragHelperRules.systemSettingsBundleID else { return }
            MainActor.assumeIsolated { self?.systemSettingsCameForward() }
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == PermissionDragHelperRules.systemSettingsBundleID else { return }
            MainActor.assumeIsolated {
                guard let self, self.isShowing else { return }
                self.armed = nil
                self.tearDown(.systemSettingsQuit, animated: true)
            }
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == PermissionDragHelperRules.systemSettingsBundleID else { return }
            MainActor.assumeIsolated { self?.systemSettingsWentBack() }
        })
    }

    /// The user left System Settings. A card that cannot see its permission turn on until Tabbit restarts
    /// (Screen Recording) has done its job: it goes, instead of floating over every Space for minutes.
    func systemSettingsWentBack() {
        guard let state, state.phase != .granted,
              PermissionDragHelperRules.leavesWithSystemSettings(state.kind) else { return }
        tearDown(.systemSettingsLeft, animated: true)
    }

    private func systemSettingsCameForward() {
        if let armed {
            self.armed = nil
            guard armed.until > Date(), !armed.isStale else { return }
            // Give its window a moment to appear, so the card lands on the right screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard !armed.isStale else { return }
                self?.show(for: armed.kind, from: armed.window, permissions: armed.permissions,
                           source: armed.source, listed: armed.listed)
            }
            return
        }
        guard isShowing, state?.isGuide == false else { return }
        followSystemSettingsScreen()
    }

    // MARK: Step-by-step card (macOS 27.3 and later)

    /// Opens the step System Settings is at and keeps the card beside its window. `windows` are Quartz rects.
    func updateGuide(windows: [CGRect]) {
        guard let state, state.isGuide, state.phase != .granted else { return }
        let step = PermissionGuideRules.step(windows: windows)
        let limited = permissions?.isLimitedToChosenApps ?? false
        if state.step != step || state.isLimited != limited {
            withAnimation(.easeOut(duration: 0.2)) {
                state.step = step
                state.isLimited = limited
            }
            fitGuide()
        }
        placeGuide(windows: windows)
    }

    /// The open step decides how tall the card is. Its top edge stays where it is.
    private func fitGuide() {
        guard let panel, let state else { return }
        let height = Self.guideSize(state).height
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        if let origin = guideOrigin, origin == panel.frame.origin { guideOrigin = frame.origin }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func placeGuide(windows: [CGRect]) {
        guard let panel, ordersFront, Date() >= guideSettlesAt,
              let target = Self.guideFrame(size: panel.frame.size, windows: windows) else { return }
        if let guideOrigin, panel.frame.origin != guideOrigin { return }
        if panel.frame.origin != target.origin { panel.setFrame(target, display: true) }
        guideOrigin = panel.frame.origin
    }

    private static func guideFrame(size: CGSize, windows: [CGRect]) -> CGRect? {
        guard let main = NSScreen.screens.first, let window = PermissionGuideRules.mainWindow(of: windows) else { return nil }
        let rect = PermissionDragHelperLayout.cocoaRect(fromQuartz: window, mainScreenHeight: main.frame.height)
        let screens = NSScreen.screens
        guard let index = PermissionDragHelperLayout.screenIndex(showingMostOf: rect, screenFrames: screens.map(\.frame))
        else { return nil }
        return PermissionGuideLayout.frame(size: size, beside: rect, visibleFrame: screens[index].visibleFrame)
    }

    private static func guideSize(_ state: PermissionDragHelperState) -> CGSize {
        NSHostingView(rootView: PermissionGuideView(state: state, icon: NSImage())).fittingSize
    }

    /// Moves the card to the screen System Settings is on. A System Settings that is just starting often has no
    /// window on screen yet, so this looks again every quarter second for about two seconds until it finds one.
    private func followSystemSettingsScreen(attempt: Int = 0) {
        let generation = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + PermissionDragHelperRules.placementRetryInterval) { [weak self] in
            guard let self, self.generation == generation, self.isShowing else { return }
            if self.moveToSystemSettingsScreen() { return }
            guard attempt + 1 < PermissionDragHelperRules.placementAttempts else { return }
            self.followSystemSettingsScreen(attempt: attempt + 1)
        }
    }

    // MARK: Panel

    private func makePanel(state: PermissionDragHelperState) -> NSPanel {
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        let onClose: () -> Void = { [weak self] in self?.hide() }
        let content = Group {
            if state.isGuide {
                PermissionGuideView(state: state, icon: icon, onClose: onClose)
            } else {
                PermissionDragHelperView(state: state, icon: icon, onClose: onClose)
            }
        }
        let hosting = FirstMouseHostingView(rootView: content)
        // Measure first: with no sizing options the hosting view reports no size at all (0 x 0).
        let size = hosting.fittingSize
        hosting.sizingOptions = []
        let panel = DragHelperPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        // Above System Settings, which is an ordinary window.
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.worksWhenModal = true
        panel.isReleasedWhenClosed = false
        // On every Space and next to full screen System Settings; never in Cmd-` or the Window menu.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isExcludedFromWindowsMenu = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isMovableByWindowBackground = true
        panel.title = tr("\(Brand.name) permission helper")

        let material = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        material.material = .popover
        material.blendingMode = .behindWindow
        // Stays vibrant while System Settings is the active app.
        material.state = .active
        material.maskImage = Self.roundedMask(radius: PermissionDragHelperLayout.cornerRadius)
        material.autoresizingMask = [.width, .height]
        hosting.frame = material.bounds
        hosting.autoresizingMask = [.width, .height]
        material.addSubview(hosting)
        panel.contentView = material
        panel.setContentSize(size)
        return panel
    }

    private func present(_ panel: NSPanel) {
        let size = panel.frame.size
        let resting = PermissionDragHelperLayout.frame(size: size,
                                                       visibleFrame: Self.targetScreen(owner: ownerWindow).visibleFrame)
        let beside = state?.isGuide == true ? Self.guideFrame(size: size, windows: Self.systemSettingsWindows()) : nil
        let target = beside ?? resting
        guideOrigin = nil
        // Not moved while it slides in.
        guideSettlesAt = Date().addingTimeInterval(0.5)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduceMotion ? target : PermissionDragHelperLayout.offscreenFrame(for: target), display: false)
        panel.alphaValue = 0
        // Never activates Tabbit or takes the keyboard from System Settings.
        panel.orderFrontRegardless()
        panel.invalidateShadow()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.2 : 0.38
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
    }

    /// True once System Settings' window was found (whether or not the card had to move).
    @discardableResult
    private func moveToSystemSettingsScreen() -> Bool {
        guard let panel, let screen = Self.systemSettingsScreen() else { return false }
        let target = PermissionDragHelperLayout.frame(size: panel.frame.size, visibleFrame: screen.visibleFrame)
        guard target.origin != panel.frame.origin else { return true }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().setFrame(target, display: true)
        }
        return true
    }

    /// The screen System Settings is on, else the one the asking window is on, else the main one.
    private static func targetScreen(owner: NSWindow?) -> NSScreen {
        systemSettingsScreen() ?? owner?.screen ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private static func systemSettingsScreen() -> NSScreen? {
        guard let rect = systemSettingsWindowRect() else { return nil }
        let screens = NSScreen.screens
        guard let main = screens.first else { return nil }
        let cocoa = PermissionDragHelperLayout.cocoaRect(fromQuartz: rect, mainScreenHeight: main.frame.height)
        return PermissionDragHelperLayout.screenIndex(showingMostOf: cocoa, screenFrames: screens.map(\.frame))
            .map { screens[$0] }
    }

    private static func systemSettingsWindowRect() -> CGRect? {
        PermissionGuideRules.mainWindow(of: systemSettingsWindows())
    }

    /// System Settings' window and the sheets over it, in Quartz coordinates. Window bounds and owners can be
    /// read without Screen Recording; titles (which Tabbit does not read) cannot.
    private static func systemSettingsWindows() -> [CGRect] {
        let pids = Set(NSRunningApplication
            .runningApplications(withBundleIdentifier: PermissionDragHelperRules.systemSettingsBundleID)
            .map(\.processIdentifier))
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { info -> CGRect? in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A request that went through macOS's prompt. Holds the asking window weakly: if it closes meanwhile, the card
/// that follows goes away at once.
private final class ArmedRequest {
    let kind: PermissionKind
    weak var window: NSWindow?
    let hadWindow: Bool
    let permissions: PermissionsCenter
    let source: PermissionDragHelperSource?
    let listed: Bool
    let until: Date

    /// The asking window closed while macOS's prompt was up: nothing to come back to.
    var isStale: Bool { hadWindow && window == nil }

    init(kind: PermissionKind, window: NSWindow?, permissions: PermissionsCenter,
         source: PermissionDragHelperSource?, listed: Bool, until: Date) {
        self.kind = kind
        self.window = window
        self.hadWindow = window != nil
        self.permissions = permissions
        self.source = source
        self.listed = listed
        self.until = until
    }
}

/// Borderless, so it never becomes key or main: System Settings keeps the keyboard.
private final class DragHelperPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Clicks land on the first try, even though Tabbit is not the active app.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
