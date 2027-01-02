import AppKit
import Observation
import SwiftUI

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
        case .waiting: return listed || !canDrag ? tr("Switch me on in the list above") : tr("Drag me into the list above")
        case .dropped: return tr("Now switch \(Brand.name) on")
        case .granted: return tr("All set!")
        }
    }

    static func detail(_ phase: PermissionDragHelperPhase, kind: PermissionKind, listed: Bool = false,
                       canDrag: Bool = true) -> String {
        switch phase {
        case .waiting:
            guard canDrag else { return tr("For \(kind.title). Not there? Click + and pick \(Brand.name).") }
            return listed
                ? tr("For \(kind.title). Not in the list? Drag me in.")
                : tr("For \(kind.title). Already in the list? Just switch it on.")
        case .dropped: return tr("Flip the switch next to \(Brand.name) in \(kind.title).")
        case .granted: return tr("\(kind.title) is on. Thank you!")
        }
    }

    /// What VoiceOver says for the draggable icon, kept in step with the card.
    static func iconLabel(_ phase: PermissionDragHelperPhase) -> String {
        switch phase {
        case .waiting: return tr("\(Brand.name) app icon. Drag it into the list in System Settings.")
        case .dropped: return tr("\(Brand.name) app icon. Already added. Switch \(Brand.name) on in System Settings.")
        case .granted: return tr("\(Brand.name) app icon. All set.")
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
