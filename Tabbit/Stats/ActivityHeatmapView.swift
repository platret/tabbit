import SwiftUI

/// The "Activity" card: words accepted per day over the last six months.
struct ActivityCard: View {
    var heatmap: ActivityHeatmap
    var calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatsCardHeader(
                title: tr("Activity"),
                note: tr("\(StatsFormat.count(heatmap.totalWords, "word")) in the last 6 months")
            )
            ActivityHeatmapGrid(heatmap: heatmap, calendar: calendar)
            HStack(spacing: 6) {
                Text(tr("Words accepted each day"))
                Spacer(minLength: 8)
                Text(tr("Less"))
                ForEach(0..<ActivityHeatmap.levelCount, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(StatsPalette.level(level))
                        .frame(width: 11, height: 11)
                }
                Text(tr("More"))
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
        .statsCard(padding: 18)
    }
}

/// Weeks as columns, weekdays as rows. Square cells sized to fill the available width.
private struct ActivityHeatmapGrid: View {
    var heatmap: ActivityHeatmap
    var calendar: Calendar

    @State private var width: CGFloat = 0

    private let spacing: CGFloat = 3.5
    private let labelWidth: CGFloat = 30
    private let maxCellSize: CGFloat = 20
    /// Weekdays that get a row label (Tue, Thu, Sat), as in most contribution calendars.
    private let labelledWeekdays: Set<Int> = [3, 5, 7]

    var body: some View {
        let size = cellSize
        VStack(alignment: .leading, spacing: 6) {
            monthRow(cellSize: size)
            HStack(alignment: .top, spacing: spacing) {
                weekdayLabels(cellSize: size)
                ForEach(heatmap.columns.indices, id: \.self) { column in
                    VStack(spacing: spacing) {
                        ForEach(0..<7, id: \.self) { row in
                            cell(heatmap.columns[column][row])
                                .frame(width: size, height: size)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Activity over the last 6 months"))
        .accessibilityValue(StatsFormat.count(heatmap.totalWords, "word"))
    }

    private var cellSize: CGFloat {
        let columns = CGFloat(max(heatmap.columns.count, 1))
        guard width > 0 else { return 12 }
        let fitted = (width - labelWidth - spacing * columns) / columns
        return min(maxCellSize, max(6, fitted.rounded(.down)))
    }

    private func monthRow(cellSize: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(heatmap.monthLabels, id: \.column) { label in
                Text(label.month.formatted(.dateTime.month(.abbreviated).locale(AppTexts.shared.locale)))
                    .fixedSize()
                    .offset(x: labelWidth + spacing + CGFloat(label.column) * (cellSize + spacing))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 14, alignment: .topLeading)
    }

    private func weekdayLabels(cellSize: CGFloat) -> some View {
        var calendar = calendar
        calendar.locale = AppTexts.shared.locale
        let symbols = calendar.shortWeekdaySymbols
        return VStack(alignment: .leading, spacing: spacing) {
            ForEach(heatmap.rowWeekdays, id: \.self) { weekday in
                Text(labelledWeekdays.contains(weekday) ? symbols[weekday - 1] : "")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: labelWidth, height: cellSize, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func cell(_ cell: ActivityHeatmap.Cell?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        if let cell {
            shape
                .fill(StatsPalette.level(cell.level))
                .overlay {
                    if cell.isToday {
                        shape.inset(by: -1.5).strokeBorder(Color.primary.opacity(0.9), lineWidth: 1.5)
                    }
                }
                .help(tr("\(StatsFormat.count(cell.words, "word")) on \(cell.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppTexts.shared.locale)))"))
        } else {
            Color.clear
        }
    }
}

#if DEBUG
#Preview("Activity") {
    let store = StatsStore.sample()
    return ActivityCard(heatmap: store.activityHeatmap(), calendar: store.calendar)
        .padding()
        .frame(width: 600)
}
#endif
