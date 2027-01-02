import SwiftUI

/// "Your month with Tabbit" on the Statistics page: words Tabbit wrote this month, the time that saved,
/// suggestions and days, and buttons to share it as a picture. The arrows step back through the last 12 months.
struct TimeSavedCard: View {
    var store: StatsStore = .shared

    /// 0 is this month, 1 the month before, and so on.
    @State private var monthsBack = 0

    var body: some View {
        let recaps = store.monthlyRecap()
        let back = min(monthsBack, max(recaps.count - 1, 0))
        VStack(alignment: .leading, spacing: 14) {
            if let recap = recaps.dropLast(back).last {
                let model = TimeSavedCardModel(recap: recap, calendar: store.calendar)
                header(model: model, back: back, count: recaps.count)
                if model.isEmpty {
                    empty(back == 0
                          ? tr("Nothing yet this month. Accept a few suggestions and your month shows up here.")
                          : tr("No suggestions accepted in \(model.monthTitle)."))
                } else {
                    filled(model)
                }
            }
        }
        .statsCard(padding: 18)
    }

    private func header(model: TimeSavedCardModel, back: Int, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(tr("Your month with \(Brand.name)")).font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                stepButton("chevron.left", label: tr("Previous month"), enabled: back < count - 1) { monthsBack = back + 1 }
                Text(model.monthTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                stepButton("chevron.right", label: tr("Next month"), enabled: back > 0) { monthsBack = back - 1 }
            }
        }
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(label)
        .accessibilityLabel(label)
    }

    private func empty(_ text: String) -> some View {
        HStack(spacing: 14) {
            ClappingMascot(size: 40)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func filled(_ model: TimeSavedCardModel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(model.wordsNumber)
                            .font(.system(size: 34, weight: .semibold))
                            .contentTransition(.numericText())
                        Text(tr("\(model.wordsUnit) written with \(Brand.name)"))
                            .font(.system(size: 15))
                    }
                    Text(model.timeSavedText)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BunnyStyle.brandOrange)
                    Text(model.detailText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                ClappingMascot(size: 56)
            }
            TimeSavedShareButtons(model: model)
        }
    }
}

#if DEBUG
#Preview("Your month") {
    TimeSavedCard(store: .sample())
        .padding()
        .frame(width: 600)
}

#Preview("Your month, empty") {
    TimeSavedCard(store: StatsStore(fileURL: nil))
        .padding()
        .frame(width: 600)
}
#endif
