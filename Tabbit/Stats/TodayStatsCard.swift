import SwiftUI

/// "N words accepted today" row for the General page, with an hourly sparkline.
/// Draws no background of its own: it is meant to sit inside a grouped settings card.
struct TodayStatsCard: View {
    var store: StatsStore = .shared
    var onOpenStatistics: () -> Void = {}

    var body: some View {
        let today = store.today
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(StatsFormat.number(today.wordsAccepted))
                        .font(.system(size: 30, weight: .semibold))
                        .contentTransition(.numericText())
                    Text(today.wordsAccepted == 1 ? tr("word accepted today") : tr("words accepted today"))
                        .font(.system(size: 15))
                }
                Text(detail(today))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Button(action: onOpenStatistics) {
                    HStack(spacing: 3) {
                        Text(tr("All statistics"))
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            .accessibilityElement(children: .contain)
            Spacer(minLength: 0)
            sparkline(today.hourlyWordsAccepted)
        }
        .padding(.vertical, 6)
    }

    private func detail(_ today: DayStats) -> String {
        [
            tr("\(StatsFormat.percent(today.writtenShare)) by \(Brand.name)"),
            tr(today.typosAccepted, one: "1 typo fixed", other: "\(StatsFormat.number(today.typosAccepted)) typos fixed"),
            tr("\(StatsFormat.duration(today.timeSaved)) saved"),
        ].joined(separator: " · ")
    }

    private func sparkline(_ hours: [Int]) -> some View {
        VStack(spacing: 6) {
            HourlyBars(hours: hours, highlight: nil)
                .frame(height: 56)
            HStack {
                Text(StatsFormat.hour(0, calendar: store.calendar))
                Spacer()
                Text(StatsFormat.hour(12, calendar: store.calendar))
                Spacer()
                Text(StatsFormat.hour(23, calendar: store.calendar))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .frame(width: 200)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Words accepted by hour today"))
    }
}

#if DEBUG
#Preview("Today") {
    TodayStatsCard(store: .sample())
        .padding()
        .frame(width: 560)
}
#endif
