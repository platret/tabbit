import Foundation

/// A contribution-style grid of the last months: one column per week, one row per weekday
/// (in the calendar's week order), and an intensity level per day.
struct ActivityHeatmap: Equatable {
    static let levelCount = 5

    struct Cell: Equatable {
        var date: Date
        var words: Int
        /// 0 for no words, 1...4 relative to the busiest day shown.
        var level: Int
        var isToday: Bool
    }

    struct MonthLabel: Equatable {
        var column: Int
        /// First day of the month the label names.
        var month: Date
    }

    /// `columns[week][row]`; nil for days after today.
    var columns: [[Cell?]]
    var monthLabels: [MonthLabel]
    /// Weekday numbers (1 = Sunday … 7 = Saturday) of each row, top to bottom.
    var rowWeekdays: [Int]
    var totalWords: Int

    init(days: [String: DayStats], today: Date, calendar: Calendar, months: Int = 6) {
        let todayStart = calendar.startOfDay(for: today)
        let rangeStart = calendar.date(byAdding: .month, value: -months, to: todayStart) ?? todayStart
        let firstColumnStart = calendar.dateInterval(of: .weekOfYear, for: rangeStart)?.start ?? rangeStart
        let weeks = (calendar.dateComponents([.day], from: firstColumnStart, to: todayStart).day ?? 0) / 7 + 1

        rowWeekdays = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }

        var grid: [[(date: Date, words: Int)?]] = []
        for week in 0..<weeks {
            grid.append((0..<7).map { row in
                guard let date = calendar.date(byAdding: .day, value: week * 7 + row, to: firstColumnStart),
                      date <= todayStart else { return nil }
                return (date, days[StatsDay.key(for: date, calendar: calendar)]?.wordsAccepted ?? 0)
            })
        }

        let shown = grid.joined().compactMap { $0 }
        let busiest = shown.map(\.words).max() ?? 0
        totalWords = shown.reduce(0) { $0 + $1.words }
        columns = grid.map { week in
            week.map { day in
                day.map {
                    Cell(
                        date: $0.date,
                        words: $0.words,
                        level: Self.level(words: $0.words, busiest: busiest),
                        isToday: $0.date == todayStart
                    )
                }
            }
        }
        monthLabels = Self.monthLabels(columns: columns, calendar: calendar)
    }

    static func level(words: Int, busiest: Int) -> Int {
        guard words > 0, busiest > 0 else { return 0 }
        let scaled = Int((Double(words) / Double(busiest) * Double(levelCount - 1)).rounded(.up))
        return min(levelCount - 1, max(1, scaled))
    }

    /// A label sits above the week in which a month begins. The first column is labelled with its
    /// own month unless the next label follows too closely to fit.
    private static func monthLabels(columns: [[Cell?]], calendar: Calendar) -> [MonthLabel] {
        var labels: [MonthLabel] = []
        for (index, week) in columns.enumerated() {
            let dates = week.compactMap { $0?.date }
            if let monthStart = dates.first(where: { calendar.component(.day, from: $0) == 1 }) {
                labels.append(MonthLabel(column: index, month: monthStart))
            } else if index == 0, let first = dates.first,
                      let monthStart = calendar.dateInterval(of: .month, for: first)?.start {
                labels.append(MonthLabel(column: 0, month: monthStart))
            }
        }
        if labels.count > 1, labels[1].column - labels[0].column < 3 {
            labels.removeFirst()
        }
        return labels
    }
}
