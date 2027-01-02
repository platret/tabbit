import AppKit
import SwiftUI

// MARK: - Permissions

/// Two big switches, each with one line on why, that turn green by themselves once granted.
struct PermissionsContent: View {
    var permissions: PermissionsCenter
    /// Review renders only: the permissions drawn as granted.
    var grantedOverride: Set<PermissionKind>?
    /// Review renders only: drawn as needing a restart (nil reads the real state).
    var restartOverride: Bool?

    private var allGranted: Bool {
        grantedOverride.map { $0.isSuperset(of: [.accessibility, .inputMonitoring]) } ?? permissions.hasRequired
    }

    private func isGranted(_ kind: PermissionKind) -> Bool {
        grantedOverride.map { $0.contains(kind) } ?? permissions.isGranted(kind)
    }

    /// Both on, but macOS lets Tabbit use them only after it starts again.
    private var needsRestart: Bool {
        if let restartOverride { return restartOverride }
        return grantedOverride == nil && permissions.needsRestart
    }

    /// The one orange action on the page: the first switch still off.
    private var nextKind: PermissionKind? {
        [PermissionKind.accessibility, .inputMonitoring].first { !isGranted($0) }
    }

    var body: some View {
        StageColumn(top: 178) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 16) {
                    PermissionTile(kind: .accessibility, symbol: "accessibility",
                                   why: tr("So I can find the text cursor and put my guesses right next to it."),
                                   granted: isGranted(.accessibility), isNext: nextKind == .accessibility,
                                   permissions: permissions)
                        .onboardingEntrance(1)
                    PermissionTile(kind: .inputMonitoring, symbol: "keyboard",
                                   why: tr("So I notice when you type, in any app, and know when to suggest."),
                                   granted: isGranted(.inputMonitoring), isNext: nextKind == .inputMonitoring,
                                   permissions: permissions)
                        .onboardingEntrance(2)
                }
                if allGranted && needsRestart {
                    RestartNote(text: tr("It takes a second, and your setup stays just as it is."))
                        .transition(.opacity)
                        .onboardingEntrance(3)
                } else if grantedOverride == nil && permissions.isLimitedToChosenApps {
                    RestartNote(text: PermissionGuideCopy.limitedDetail)
                        .transition(.opacity)
                        .onboardingEntrance(3)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(allGranted
                             ? tr("You can turn these off any time in System Settings › Privacy & Security.")
                             : permissions.hasOverrideList
                             ? tr("macOS shows a big warning for the first one. I’ll show you each click, and what I really do with it.")
                             : tr("Switch \(Brand.name) on in System Settings, then come back. This page notices by itself."))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                    .padding(.horizontal, 4)
                    .onboardingEntrance(3)
                }
            }
        }
        .refreshesPermissions()
        // Coming back from System Settings: check at once, so the switch flips as the window comes forward.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard grantedOverride == nil else { return }
            permissions.refresh()
        }
        // Skipped, Continue or a dot: the helper card for this step goes with it.
        .onDisappear {
            guard grantedOverride == nil else { return }
            PermissionDragHelper.shared.ownerLeft(.tour)
        }
    }
}

/// Under the tiles once both are on but Tabbit has to start again to use them: a line and the Restart button.
/// The tour saved this step, so it opens right here again.
private struct RestartNote: View {
    var text: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(tr("Restart \(Brand.name)")) { AppRelauncher.relaunch() }
                .buttonStyle(OnboardingPrimaryButtonStyle())
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
    }
}

/// One permission as a big tile. The whole tile (switch included) is the button that opens System Settings,
/// so the switch never pretends to be a control it is not. Only the next tile to switch on gets the orange
/// action; the other waits in a quiet style.
private struct PermissionTile: View {
    var kind: PermissionKind
    var symbol: String
    var why: String
    var granted: Bool
    var isNext: Bool
    var permissions: PermissionsCenter

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot
    /// 0 when the switch just flipped on, 1 at rest: a green ring swells out of the tile and fades, once.
    @State private var ring: CGFloat = 1
    /// Bumped once the check is on screen, so its symbol bounces (a value it was born with would never change).
    @State private var checkBounce = 0

    var body: some View {
        Button { permissions.requestWithDragHelper(kind, source: .tour) } label: { tile }
            .buttonStyle(PermissionTileButtonStyle())
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.positive, lineWidth: 2)
                    .scaleEffect(1 + 0.06 * ring)
                    .opacity(ring < 1 ? 0.55 * (1 - ring) : 0)
                    .allowsHitTesting(false)
            }
            .onChange(of: granted) { _, isOn in
                guard isOn, !reduceMotion, !snapshot else { return }
                ring = 0
                withAnimation(.easeOut(duration: 0.75)) { ring = 1 }
                // After the check has been inserted, as it scales in.
                DispatchQueue.main.async { checkBounce += 1 }
            }
            .disabled(granted)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(kind.title), \(granted ? tr("on") : tr("off"))")
            .accessibilityHint(granted ? "" : tr("Opens System Settings"))
            .accessibilityAddTraits(.isButton)
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(granted ? Theme.positive : .primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28, alignment: .leading)
                Spacer()
                LiveSwitch(isOn: granted)
            }
            Text(kind.title)
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.primary)
                .padding(.top, 16)
            Text(why)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            Spacer(minLength: 14)
            ZStack(alignment: .leading) {
                if granted {
                    // The check pops in and gives a little bounce.
                    Label {
                        Text(tr("Switched on."))
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolEffect(.bounce, value: checkBounce)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.positive)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.4, anchor: .leading).combined(with: .opacity))
                } else {
                    OnboardingActionLabel(title: tr("Open System Settings"), prominent: isNext)
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 34, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 196)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(granted ? Theme.positive.opacity(0.45) : OnboardingPalette.sheetStroke,
                              lineWidth: granted ? 1.5 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: granted)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: isNext)
    }
}

/// Lifts the whole tile a hair under the pointer and presses it in on click; a granted (disabled) tile stays
/// as it is. The "Make it yours" switches share it.
struct PermissionTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration)
    }

    private struct Tile: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let lifted = hovering && isEnabled && !configuration.isPressed
            configuration.label
                .shadow(color: OnboardingPalette.shadow.opacity(lifted ? 0.9 : 0), radius: 14, x: 0, y: 8)
                .offset(y: lifted && !reduceMotion ? -2 : 0)
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
                .animation(reduceMotion ? nil : OnboardingMotion.hover, value: lifted)
                .onHover { hovering = $0 }
        }
    }
}
