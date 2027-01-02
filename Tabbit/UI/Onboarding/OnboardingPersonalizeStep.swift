import AppKit
import SwiftUI

// MARK: - Make it yours

/// What Tabbit may learn from your own writing: two switches as big tiles, like the permissions, then a slim one
/// for macOS's own grey suggestions and one plain line about where it all stays. Each writes the moment it flips.
struct PersonalizeContent: View {
    var model: OnboardingModel

    var body: some View {
        StageColumn(top: 178) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    LearningTile(kind: .words, symbol: "textformat.abc",
                                 why: tr("Names, acronyms and other words you use that a dictionary doesn’t know."),
                                 demo: (typed: tr("Loop in Pri"), ghost: tr("yanka and the QA team")),
                                 isOn: model.learns(.words), toggle: { model.toggleLearning(.words) })
                        .onboardingEntrance(1)
                    LearningTile(kind: .phrases, symbol: "text.quote",
                                 why: tr("Sentences you type again and again, so I can offer the rest after a few words."),
                                 demo: (typed: tr("Let me know "), ghost: tr("if you have any questions.")),
                                 isOn: model.learns(.phrases), toggle: { model.toggleLearning(.phrases) })
                        .onboardingEntrance(2)
                }
                SystemPredictionsRow(isOff: model.systemPredictionsOff, toggle: model.toggleSystemPredictions)
                    .onboardingEntrance(3)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(tr("What I learn stays on this Mac. You can see and delete it in Settings."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
                .onboardingEntrance(4)
            }
        }
        .onAppear { model.systemPredictions?.refresh() }
    }
}

/// macOS has grey suggestions of its own, in the very spot where Tabbit's go. The whole row is the switch.
private struct SystemPredictionsRow: View {
    var isOff: Bool
    var toggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SystemPredictionsCopy.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(SystemPredictionsCopy.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                LiveSwitch(isOn: isOff)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(OnboardingPalette.sheet)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isOff ? Theme.positive.opacity(0.45) : OnboardingPalette.sheetStroke,
                                  lineWidth: isOff ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: isOff)
        }
        .buttonStyle(PermissionTileButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(SystemPredictionsCopy.title), \(isOff ? tr("on") : tr("off"))")
        .accessibilityHint(SystemPredictionsCopy.detail)
        .accessibilityAddTraits(.isToggle)
    }
}

/// One thing Tabbit may learn, as a big tile. The whole tile is the switch (AppKit switches do not draw in
/// still renders, so it is a SwiftUI look-alike). At the bottom, a small example of what it makes possible,
/// in the grey of a suggestion; it dims while the switch is off.
private struct LearningTile: View {
    var kind: LearningKind
    var symbol: String
    var why: String
    var demo: (typed: String, ghost: String)
    var isOn: Bool
    var toggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) { tile }
            .buttonStyle(PermissionTileButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(kind.title), \(isOn ? tr("on") : tr("off"))")
            .accessibilityHint(why)
            .accessibilityAddTraits(.isToggle)
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(isOn ? Theme.positive : .primary)
                    .frame(width: 28, height: 28, alignment: .leading)
                Spacer()
                LiveSwitch(isOn: isOn)
            }
            Text(kind.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.top, 10)
            Text(why)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            Spacer(minLength: 6)
            // The user's own words in the system face, the guess in suggestion grey.
            (Text(demo.typed).foregroundStyle(.primary) + Text(demo.ghost).foregroundStyle(OnboardingPalette.ghost))
                .font(.system(size: 13))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .opacity(isOn ? 1 : 0.4)
                .frame(minHeight: 18, alignment: .leading)
                .accessibilityHidden(true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 172)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isOn ? Theme.positive.opacity(0.45) : OnboardingPalette.sheetStroke,
                              lineWidth: isOn ? 1.5 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: isOn)
    }
}
