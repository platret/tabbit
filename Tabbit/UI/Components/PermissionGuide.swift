import AppKit
import SwiftUI

// macOS 27.3 replaced the Accessibility list with "System & App Protection Override". It has no switch and takes no
// dragged app: an app is added with +, then through two sheets and a password. This card stands beside System
// Settings and lists those four steps, with the current one open.

// MARK: - Rules (pure)

enum PrivacySettings {
    /// macOS 27.3 and later: apps are added through System & App Protection Override.
    static let hasOverrideList = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
}

enum PermissionGuideStep: Int, CaseIterable {
    case add, choose, review, confirm

    var number: Int { rawValue + 1 }
}

enum PermissionGuideRules {
    /// How often the card looks at System Settings' windows.
    static let checkInterval: TimeInterval = 0.25
    /// Narrower than this is the Touch ID or password prompt (260 pt; the other sheets are 540 pt).
    static let confirmMaxWidth: CGFloat = 400
    /// The sheet with the choice is 338 pt tall, in some languages perhaps a little more, and centred on the window.
    /// The one with the five lines is 752 pt or more, but only 395 to 440 pt over a small window. It hangs from the
    /// toolbar then, off centre. So: lower than the first is the choice, taller than the second the five lines.
    static let chooseHeight: CGFloat = 360
    static let chooseMaxHeight: CGFloat = 500
    static let centredWithin: CGFloat = 6

    /// System Settings' own window: the widest one. Not the largest, which can be the sheet with the five lines.
    static func mainWindow(of windows: [CGRect]) -> CGRect? {
        windows.max { $0.width < $1.width }
    }

    /// The step the user is at, told by the size of the sheet over System Settings. Nothing in it is read.
    static func step(windows: [CGRect]) -> PermissionGuideStep {
        guard let main = mainWindow(of: windows) else { return .add }
        let sheets = windows.filter { $0 != main && $0.width >= 200 && $0.height >= 200 }
        if sheets.contains(where: { $0.width < confirmMaxWidth }) { return .confirm }
        guard let sheet = sheets.first else { return .add }
        if sheet.height < chooseHeight { return .choose }
        if sheet.height >= chooseMaxHeight { return .review }
        return abs(sheet.midY - main.midY) <= centredWithin ? .choose : .review
    }
}

enum PermissionGuideLayout {
    static let width: CGFloat = 316
    static let gap: CGFloat = 12

    /// Beside `window`, tops aligned: on the right, else on the left, else on the roomier side, over its edge.
    static func frame(size: CGSize, beside window: CGRect, visibleFrame: CGRect) -> CGRect {
        let right = window.maxX + gap
        let left = window.minX - gap - size.width
        let roomRight = visibleFrame.maxX - window.maxX
        let roomLeft = window.minX - visibleFrame.minX
        var x = right
        if right + size.width > visibleFrame.maxX, left >= visibleFrame.minX || roomLeft > roomRight { x = left }
        x = max(visibleFrame.minX, min(x, visibleFrame.maxX - size.width))
        let y = max(visibleFrame.minY, min(window.maxY, visibleFrame.maxY) - size.height)
        return CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size)
    }
}

/// Button names are quoted as macOS writes them in English, with where they are for every other language.
enum PermissionGuideCopy {
    static var listName: String { tr("System & App Protection Override") }

    static func title(_ step: PermissionGuideStep) -> String {
        switch step {
        case .add: return tr("Click + and pick \(Brand.name)")
        case .choose: return tr("Click “Override System Protections”")
        case .review: return tr("Click OK on all five, then Allow")
        case .confirm: return tr("Confirm it’s you")
        }
    }

    static func detail(_ step: PermissionGuideStep) -> String {
        switch step {
        case .add:
            return tr("The + is under the list. I’m in its “Recently Requested” part. Not there? Take “Choose App…”.")
        case .choose:
            return tr("The grey button on the left. With the blue one, macOS won’t let me type the words you accept.")
        case .review:
            return tr("Scroll down for the last ones. macOS lists all this permission could allow. What I do with it:")
        case .confirm:
            return tr("With Touch ID or your Mac’s password. That stays between you and macOS.")
        }
    }

    /// What Tabbit does with the permission. Every line has to stay true: see the privacy page.
    static var promises: [(does: Bool, text: String)] { [
        (true, tr("Read the text you’re writing and what’s around it, to guess the next words.")),
        (true, tr("Put words in only when you accept them.")),
        (false, tr("Read password fields, your photo library or your browsing history.")),
        (false, tr("Send what you type off your Mac.")),
    ] }

    /// Tabbit was added with "Choose Apps".
    static var limitedNotice: String { tr("“Choose Apps” isn’t enough for me. Click \(Brand.name) in the list, then −, and add me again.") }
    /// The same, for the tour and Settings. A grant made a moment ago may also only count after a restart.
    static var limitedDetail: String { tr("\(Brand.name) was added with “Choose Apps”, so it can’t type for you. Remove it with − in System Settings and add it again. Picked “Override System Protections”? Then restart.") }
}

// MARK: - Card

struct PermissionGuideView: View {
    var state: PermissionDragHelperState
    var icon: NSImage
    var snapshot = false
    var onClose: () -> Void = {}

    private var isDone: Bool { state.phase == .granted }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(isDone ? tr("All set. Thank you!") : tr("Let me help you type"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(isDone ? tr("I can type for you now.") : tr("Step \(state.step.number) of \(PermissionGuideStep.allCases.count)"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if state.isLimited && !isDone {
                Text(PermissionGuideCopy.limitedNotice)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.highlight)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 11) {
                ForEach(PermissionGuideStep.allCases, id: \.self) { row($0) }
            }
        }
        .padding(16)
        .frame(width: PermissionGuideLayout.width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        // Nothing in here takes a click, so all of it but the close button moves the card.
        .allowsHitTesting(false)
        .background {
            // Mostly solid: the small grey text has to stay readable over a dark window.
            RoundedRectangle(cornerRadius: PermissionDragHelperLayout.cornerRadius, style: .continuous)
                .fill(Theme.card.opacity(snapshot ? 1 : 0.85))
            if !snapshot { WindowMoveArea() }
        }
        .overlay {
            RoundedRectangle(cornerRadius: PermissionDragHelperLayout.cornerRadius, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        }
        .overlay(alignment: .topTrailing) { HelperCloseButton(snapshot: snapshot, action: onClose) }
        .accessibilityElement(children: .contain)
    }

    private func row(_ step: PermissionGuideStep) -> some View {
        let done = isDone || step.rawValue < state.step.rawValue
        let current = !isDone && step == state.step
        return HStack(alignment: .top, spacing: 10) {
            badge(step, done: done, current: current)
            VStack(alignment: .leading, spacing: 4) {
                Text(PermissionGuideCopy.title(step))
                    .font(.system(size: 13, weight: current ? .semibold : .regular))
                    .foregroundStyle(current ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                if current {
                    Text(PermissionGuideCopy.detail(step))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if step == .review { promises }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? tr("Done") : current ? tr("Current step") : "")
    }

    private func badge(_ step: PermissionGuideStep, done: Bool, current: Bool) -> some View {
        Circle()
            .fill(done ? Theme.positive : current ? BunnyStyle.brandOrange : Theme.control)
            .frame(width: 20, height: 20)
            .overlay {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                } else {
                    Text("\(step.number)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(current ? Color.white : Color.secondary)
                }
            }
            .accessibilityHidden(true)
    }

    private var promises: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(PermissionGuideCopy.promises, id: \.text) { promise in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: promise.does ? "checkmark" : "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(promise.does ? Theme.positive : Theme.destructive)
                        .frame(width: 10)
                        .accessibilityHidden(true)
                    ((promise.does ? Text("") : Text(tr("Never: ")).fontWeight(.semibold)) + Text(promise.text))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.top, 3)
    }
}
