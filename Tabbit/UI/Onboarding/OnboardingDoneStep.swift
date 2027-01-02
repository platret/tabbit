import AppKit
import SwiftUI

// MARK: - Done

/// The bunny looks up at its home in the menu bar; on the left, the four keys worth remembering, or what is
/// still missing before Tabbit can suggest anything.
struct DoneContent: View {
    var keys: PlaygroundKeys
    /// The user's first name; empty keeps the plain title.
    var firstName: String = ""
    var gaps: [SetupGap] = []
    /// Goes back to the step that fixes a gap.
    var onFix: (OnboardingStep) -> Void = { _ in }

    private var missing: [SetupGap] { gaps.filter(\.needsAction) }

    /// The keycaps sit in a fixed column on the title's left edge, so the descriptions line up too.
    private static let keyColumn: CGFloat = 88

    var body: some View {
        ZStack(alignment: .topLeading) {
            StageColumn(top: 84, leading: 48, width: 340) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                        .onboardingEntrance(0)
                    Text(!missing.isEmpty ? tr("\(Brand.name) can’t suggest anything without this.")
                         : keys.rewrite == nil ? tr("Three keys. That’s all of it.") : tr("Four keys. That’s all of it."))
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                        .onboardingEntrance(1)
                    if missing.isEmpty { keyList } else { gapList }
                }
            }
            MiniMenuBar()
                .onboardingEntrance(1)
                .offset(x: 416, y: 32)
        }
        .refreshesPermissions()
    }

    private var title: String {
        let start = missing.isEmpty ? tr("You’re all set") : tr("Almost there")
        return firstName.isEmpty ? "\(start)." : "\(start), \(firstName)."
    }

    private var keyList: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 14) {
                row(keys.acceptWord, tr("Take the next word"))
                    .onboardingEntrance(2)
                row(keys.acceptAll, tr("Take the rest of the line"))
                    .onboardingEntrance(3)
                row(keys.undo, tr("Undo, right after a take"))
                    .onboardingEntrance(4)
                if let rewrite = keys.rewrite {
                    row(rewrite, tr("Say the selection another way"))
                        .onboardingEntrance(5)
                }
            }
            if let download = gaps.first(where: { !$0.needsAction }) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "arrow.down.circle")
                    Text("\(download.title). \(download.detail)")
                        .monospacedDigit()
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .onboardingEntrance(5)
            }
        }
        .padding(.top, 30)
    }

    /// One row per step to go back to; only the first has the orange button.
    private var gapList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach([OnboardingStep.permissions, .model].filter { step in missing.contains { $0.step == step } },
                    id: \.self) { step in
                gapRow(step, isFirst: missing.first?.step == step)
                    .onboardingEntrance(step == .permissions ? 2 : 3)
            }
        }
        .padding(.top, 26)
    }

    @ViewBuilder
    private func gapRow(_ step: OnboardingStep, isFirst: Bool) -> some View {
        let here = missing.filter { $0.step == step }
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(here.count > 1 ? tr("Two permissions are off") : here[0].title)
                    .font(.system(size: 14, weight: .semibold))
                Text(here.count > 1 ? tr("\(Brand.name) can’t see where or when you type.") : here[0].detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            let label = switch here[0] {
            case .accessibility, .inputMonitoring: tr("Turn on")
            case .restart: tr("Restart")
            case .modelFailed: tr("Fix it")
            case .model, .appleIntelligence, .downloading: tr("Choose")
            }
            if isFirst {
                Button(label) { onFix(step) }.buttonStyle(OnboardingPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(label) { onFix(step) }.buttonStyle(.soft)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(OnboardingPalette.sheetStroke)
        }
        .accessibilityElement(children: .contain)
    }

    private func row(_ combo: KeyCombo, _ text: String) -> some View {
        HStack(spacing: 14) {
            BigKeyCapGroup(combo: combo, height: 34, minCapWidth: 40)
                .frame(width: Self.keyColumn, alignment: .leading)
            Text(text)
                .font(.system(size: 14))
        }
    }
}

/// A slice of the menu bar with the bunny's icon in it, so the user knows what to look for. The icon sends
/// out two soft rings once the bunny has said where it lives.
private struct MiniMenuBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot
    @State private var ping: CGFloat = 0

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Image(nsImage: MenuBarMarkImages.image(clap: 0, pointSize: 18))
                .renderingMode(.template)
                .padding(5)
                .background(OnboardingPalette.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(OnboardingPalette.orange.opacity(0.7), lineWidth: 1.2)
                }
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(OnboardingPalette.orange, lineWidth: 1.5)
                        .scaleEffect(1 + 0.9 * ping)
                        .opacity(ping > 0 && ping < 1 ? Double(1 - ping) * 0.7 : 0)
                }
                .task {
                    guard !reduceMotion, !snapshot else { return }
                    // Two rings, after the bubble has had a moment; then still.
                    for wait in [900_000_000, 1_000_000_000] as [UInt64] {
                        try? await Task.sleep(nanoseconds: wait)
                        guard !Task.isCancelled else { return }
                        ping = 0
                        withAnimation(.easeOut(duration: 0.9)) { ping = 1 }
                    }
                }
            Text(tr("Mon 9:41"))
                .font(.system(size: 13, weight: .medium))
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.primary.opacity(0.85))
        .padding(.horizontal, 16)
        .frame(width: 264, height: 36)
        .background {
            RoundedRectangle(cornerRadius: 18)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(OnboardingPalette.sheetStroke) }
        .accessibilityHidden(true)
    }
}
