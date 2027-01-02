import AppKit
import Observation
import SwiftUI

// A small floating card above the Dock, shown while System Settings asks for one of Tabbit's permissions. It holds
// the real Tabbit icon, which can be dragged straight into the list in Privacy & Security, the same as dropping
// the app there from Finder. It slides away by itself once the permission is on.

// MARK: - Rules (pure)

/// What to do with the helper after asking macOS for a permission.
enum PermissionDragHelperPlan: Equatable {
    /// Nothing to help with: the permission is already on.
    case none
    /// System Settings is opening on the right pane: show the helper now.
    case showNow
    /// macOS is showing its own prompt first. Show the helper once System Settings comes forward (the prompt's
    /// "Open System Settings" button), not over the prompt.
    case showWhenSystemSettingsOpens
}

/// Why the helper went away.
enum PermissionDragHelperDismissal: Equatable {
    case granted, closedByUser, ownerWindowClosed, timedOut, systemSettingsQuit, replaced
    /// The screen that asked went away (the tour moved on from its permissions step, or Settings changed page).
    case ownerLeft
    /// The user left System Settings while a card that cannot see the grant was up (Screen Recording).
    case systemSettingsLeft
}

/// Which screen asked for the card. Leaving that screen takes the card away.
enum PermissionDragHelperSource: Equatable {
    /// The welcome tour's permissions step.
    case tour
    /// Settings › Permissions.
    case settingsPermissions
    /// Settings › General (the Screen Recording "Grant" next to "Use what's on screen").
    case settingsGeneral
}

enum PermissionDragHelperRules {
    /// The helper gives up after this long (five minutes).
    static let lifetime: TimeInterval = 5 * 60
    /// How long a request that went through macOS's own prompt waits for System Settings to come forward.
    static let armedLifetime: TimeInterval = 2 * 60
    /// How long the "All set" card stays before it slides away.
    static let grantedLinger: TimeInterval = 1.3
    /// How often, and how many times, the card looks for System Settings' window to sit on its screen.
    static let placementRetryInterval: TimeInterval = 0.25
    static let placementAttempts = 8
    /// System Settings (System Preferences before macOS 13 had the same bundle id).
    static let systemSettingsBundleID = "com.apple.systempreferences"

    /// macOS's own prompt puts Tabbit in the list with its switch off, so after it the card leads with the switch.
    static func probablyListed(after outcome: PermissionRequestOutcome) -> Bool {
        outcome == .showedSystemPrompt
    }

    /// Screen Recording only reads as on after Tabbit restarts, so its card cannot see the switch flip. It goes
    /// away once the user leaves System Settings instead of waiting the full five minutes.
    static func leavesWithSystemSettings(_ kind: PermissionKind) -> Bool {
        kind == .screenRecording
    }

    static func plan(after outcome: PermissionRequestOutcome) -> PermissionDragHelperPlan {
        switch outcome {
        case .alreadyGranted: return .none
        case .openedSystemSettings: return .showNow
        case .showedSystemPrompt: return .showWhenSystemSettingsOpens
        }
    }

    /// Checked every second while the helper is up. Granted wins over everything else, so the user sees
    /// "All set" rather than the card just vanishing.
    static func dismissal(granted: Bool, shownAt: Date, now: Date, ownerWindowOpen: Bool) -> PermissionDragHelperDismissal? {
        if granted { return .granted }
        if !ownerWindowOpen { return .ownerWindowClosed }
        if now.timeIntervalSince(shownAt) >= lifetime { return .timedOut }
        return nil
    }
}

/// Where the card sits: centred at the bottom of the screen System Settings is on, just above the Dock.
enum PermissionDragHelperLayout {
    static let width: CGFloat = 384
    static let cornerRadius: CGFloat = 18
    /// Gap between the card and the Dock (the bottom of the screen's visible frame).
    static let bottomMargin: CGFloat = 22
    /// How far below its resting place the card starts (and ends) its slide.
    static let slideDistance: CGFloat = 18

    /// The card's resting frame for a screen's visible frame (which already leaves out the Dock and menu bar).
    static func frame(size: CGSize, visibleFrame: CGRect) -> CGRect {
        let x = visibleFrame.width > size.width
            ? (visibleFrame.midX - size.width / 2).rounded()
            : visibleFrame.minX
        let y = visibleFrame.minY + bottomMargin
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// Where the slide-in starts and the slide-out ends: the same spot, a little lower.
    static func offscreenFrame(for frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: -slideDistance)
    }

    /// Turns a window rect from Quartz window lists (origin at the top left of the main screen, y down) into
    /// Cocoa screen coordinates (origin at the bottom left of the main screen, y up).
    static func cocoaRect(fromQuartz rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The screen (an index into `screenFrames`, Cocoa coordinates) that shows most of `rect`; nil when none does.
    static func screenIndex(showingMostOf rect: CGRect, screenFrames: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (index, frame) in screenFrames.enumerated() {
            let overlap = frame.intersection(rect)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }
}

/// The nudges that invite a drag: one every few seconds, then it rests.
enum PermissionDragHelperMotion {
    static let firstNudgeDelay: TimeInterval = 1.1
    static let nudgeInterval: TimeInterval = 3.6
    static let nudgeCount = 7

    /// Seconds after the card appears at which each nudge starts.
    static var nudgeTimes: [TimeInterval] {
        (0..<nudgeCount).map { firstNudgeDelay + Double($0) * nudgeInterval }
    }
}

/// What a drag of the icon puts on the pasteboard: the app bundle's file URL, the same as dragging Tabbit.app
/// from Finder. NSURL also writes the older file name types, which the privacy lists understand too.
enum PermissionDragPayload {
    static func writer(for bundleURL: URL = Bundle.main.bundleURL) -> NSPasteboardWriting {
        bundleURL as NSURL
    }

    /// Accepted by the drop target as a copy, a link or a generic drop (the privacy lists take any of them).
    static let operations: NSDragOperation = [.copy, .link, .generic]
}

/// The words on the card. `listed` is true when Tabbit is most likely in the list already (right after macOS's
/// own prompt), so the card asks for the switch first and offers the drag second.
enum PermissionDragHelperCopy {
    /// `canDrag` is false since macOS 27.3, whose lists take no dragged app.
    static func headline(_ phase: PermissionDragHelperPhase, listed: Bool = false, canDrag: Bool = true) -> String {
        switch phase {
        case .waiting: return listed || !canDrag ? "Switch me on in the list above" : "Drag me into the list above"
        case .dropped: return "Now switch \(Brand.name) on"
        case .granted: return "All set!"
        }
    }

    static func detail(_ phase: PermissionDragHelperPhase, kind: PermissionKind, listed: Bool = false,
                       canDrag: Bool = true) -> String {
        switch phase {
        case .waiting:
            guard canDrag else { return "For \(kind.title). Not there? Click + and pick \(Brand.name)." }
            return listed
                ? "For \(kind.title). Not in the list? Drag me in."
                : "For \(kind.title). Already in the list? Just switch it on."
        case .dropped: return "Flip the switch next to \(Brand.name) in \(kind.title)."
        case .granted: return "\(kind.title) is on. Thank you!"
        }
    }

    /// What VoiceOver says for the draggable icon, kept in step with the card.
    static func iconLabel(_ phase: PermissionDragHelperPhase) -> String {
        switch phase {
        case .waiting: return "\(Brand.name) app icon. Drag it into the list in System Settings."
        case .dropped: return "\(Brand.name) app icon. Already added. Switch \(Brand.name) on in System Settings."
        case .granted: return "\(Brand.name) app icon. All set."
        }
    }
}

enum PermissionDragHelperPhase: Equatable {
    /// Waiting for the drag (or the switch).
    case waiting
    /// The icon was dropped somewhere that took it; the switch is still off.
    case dropped
    /// The permission is on; the card is about to leave.
    case granted
}

@MainActor
@Observable
final class PermissionDragHelperState {
    let kind: PermissionKind
    var phase: PermissionDragHelperPhase
    /// Tabbit is most likely in the list already: lead with the switch (see `PermissionDragHelperCopy`).
    let listed: Bool
    /// macOS 27.3 and later: no dragging, and Accessibility gets the step-by-step card (`PermissionGuideView`).
    let hasOverrideList: Bool
    /// True while the icon is being dragged (the original dims, as in Finder).
    var isDragging = false
    /// The step-by-step card only: where the user is, and whether Tabbit was added with "Choose Apps".
    var step: PermissionGuideStep
    var isLimited: Bool

    var isGuide: Bool { hasOverrideList && kind == .accessibility }

    init(kind: PermissionKind, phase: PermissionDragHelperPhase = .waiting, listed: Bool = false,
         hasOverrideList: Bool = false, step: PermissionGuideStep = .add, isLimited: Bool = false) {
        self.kind = kind
        self.phase = phase
        self.listed = listed
        self.hasOverrideList = hasOverrideList
        self.step = step
        self.isLimited = isLimited
    }
}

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
        panel.title = "\(Brand.name) permission helper"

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
                if !snapshot { ClickTarget(label: "Close helper", action: action) }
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
