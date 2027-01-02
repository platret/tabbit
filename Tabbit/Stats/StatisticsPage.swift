import Charts
import SwiftUI

/// The Statistics settings page: overview cards, activity heatmap, daily chart, busiest hour and top apps.
struct StatisticsPage: View {
    var store: StatsStore = .shared

    @AppStorage("statisticsRange") private var range: StatsRange = .thirtyDays

    var body: some View {
        let summary = store.summary(for: range)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                OverviewGrid(summary: summary)
                TimeSavedCard(store: store)
                ActivityCard(heatmap: store.activityHeatmap(), calendar: store.calendar)
                WordsChartCard(summary: summary)
                HStack(alignment: .top, spacing: 12) {
                    BusiestHourCard(summary: summary, calendar: store.calendar)
                    TopAppsCard(apps: summary.topApps)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private var header: some View {
        HStack {
            Text(tr("Overview")).font(.system(size: 15, weight: .semibold))
            Spacer()
            Picker(tr("Range"), selection: $range) {
                ForEach(StatsRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

// MARK: - Overview

private struct OverviewGrid: View {
    var summary: StatsSummary

    var body: some View {
        let totals = summary.totals
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                MetricCard(
                    title: tr("Words accepted"),
                    value: StatsFormat.number(totals.wordsAccepted),
                    detail: tr("\(StatsFormat.number(summary.wordsAcceptedToday)) today")
                )
                MetricCard(
                    title: tr("Acceptance rate"),
                    value: StatsFormat.percent(summary.acceptanceRate),
                    detail: tr(totals.suggestionsShown, one: "\(StatsFormat.number(totals.suggestionsAccepted)) of 1 suggestion",
                               other: "\(StatsFormat.number(totals.suggestionsAccepted)) of \(StatsFormat.number(totals.suggestionsShown)) suggestions")
                )
                MetricCard(
                    title: tr("Typos fixed"),
                    value: StatsFormat.number(totals.typosAccepted),
                    detail: tr("of \(StatsFormat.number(totals.typosOffered)) offered")
                )
            }
            GridRow {
                MetricCard(
                    title: tr("Time saved"),
                    value: StatsFormat.duration(summary.timeSaved),
                    detail: StatsFormat.count(totals.keystrokesSaved, "keystroke")
                )
                MetricCard(
                    title: tr("Written with \(Brand.name)"),
                    value: StatsFormat.percent(summary.writtenShare),
                    detail: tr("of all the words you wrote")
                )
                MetricCard(
                    title: tr("Streak"),
                    value: StatsFormat.count(summary.currentStreak, "day"),
                    detail: tr("Longest: \(StatsFormat.count(summary.longestStreak, "day"))")
                )
            }
        }
    }
}

private struct MetricCard: View {
    var title: String
    var value: String
    var detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 28, weight: .semibold))
                .contentTransition(.numericText())
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .statsCard()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Words accepted chart

private struct WordsChartCard: View {
    var summary: StatsSummary

    var body: some View {
        let total = summary.buckets.reduce(0) { $0 + $1.words }
        VStack(alignment: .leading, spacing: 14) {
            StatsCardHeader(
                title: tr("Words accepted"),
                note: "\(StatsFormat.number(total)) \(summary.range.periodPhrase)"
            )
            Chart(summary.buckets) { bucket in
                BarMark(
                    x: .value("Date", bucket.start, unit: summary.bucketUnit),
                    y: .value("Words", bucket.words)
                )
                .foregroundStyle(StatsPalette.bar)
                .cornerRadius(3)
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel()
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) {
                    AxisValueLabel(format: xAxisFormat)
                }
            }
            .frame(height: 150)
        }
        .statsCard(padding: 18)
    }

    private var xAxisFormat: Date.FormatStyle {
        let format = Date.FormatStyle.dateTime.locale(AppTexts.shared.locale).month(.abbreviated)
        return summary.bucketUnit == .month ? format.year(.twoDigits) : format.day()
    }
}

// MARK: - Busiest hour

private struct BusiestHourCard: View {
    var summary: StatsSummary
    var calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr("Busiest hour"))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            if let hour = summary.busiestHour {
                Text(StatsFormat.hour(hour, calendar: calendar))
                    .font(.system(size: 28, weight: .semibold))
                Text(tr(summary.totals.hourlyWordsAccepted[hour], one: "1 word accepted in this hour",
                        other: "\(StatsFormat.number(summary.totals.hourlyWordsAccepted[hour])) words accepted in this hour"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Text("–").font(.system(size: 28, weight: .semibold))
                Text(tr("No accepted words yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            HourlyBars(hours: summary.totals.hourlyWordsAccepted, highlight: summary.busiestHour)
                .frame(height: 44)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .statsCard()
    }
}

/// 24 thin bars, one per hour. Empty hours show as a faint stub so the baseline stays readable.
struct HourlyBars: View {
    var hours: [Int]
    var highlight: Int?

    var body: some View {
        let busiest = max(hours.max() ?? 0, 1)
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(hours.indices, id: \.self) { hour in
                    let words = hours[hour]
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(fill(words: words, hour: hour))
                        .frame(height: words > 0 ? max(3, proxy.size.height * CGFloat(words) / CGFloat(busiest)) : 2)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    private func fill(words: Int, hour: Int) -> Color {
        guard words > 0 else { return StatsPalette.emptyBar }
        return highlight == nil || hour == highlight ? StatsPalette.bar : Color.primary.opacity(0.4)
    }
}

// MARK: - Top apps

private struct TopAppsCard: View {
    var apps: [AppUsage]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Top apps"))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            if apps.isEmpty {
                Text(tr("Apps where you accept suggestions show up here."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(apps) { app in
                    AppRow(app: app)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .statsCard()
    }
}

private struct AppRow: View {
    var app: AppUsage

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let icon = StatsAppIcon.image(forAppNamed: app.name) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
                }
            }
            .frame(width: 18, height: 18)
            Text(app.name)
                .font(.system(size: 13))
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(StatsFormat.count(app.words, "word"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("Statistics") {
    StatisticsPage(store: .sample())
        .frame(width: 600, height: 900)
}

#Preview("Statistics, empty") {
    StatisticsPage(store: StatsStore(fileURL: nil))
        .frame(width: 600, height: 900)
}
#endif
