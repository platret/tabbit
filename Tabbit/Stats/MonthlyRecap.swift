import Foundation

/// Counts for one calendar month, summed from the daily counts. Numbers only, never text or app names.
struct MonthRecap: Equatable, Identifiable {
    /// Start of the first day of the month, in the calendar it was bucketed with.
    var monthStart: Date
    /// Words inserted by accepting suggestions.
    var wordsWritten: Int
    var suggestionsAccepted: Int
    /// Days with at least one accepted suggestion or typo fix.
    var daysUsed: Int
    /// Keystrokes the accepted suggestions saved, the same count the Overview's "Time saved" is made from.
    var keystrokesSaved = 0

    var id: Date { monthStart }

    /// Estimated the same way as everywhere else in Statistics (`StatsMath.timeSaved`), so the month card and the
    /// "Time saved" tile agree.
    var timeSaved: TimeInterval { StatsMath.timeSaved(keystrokes: keystrokesSaved) }

    var isEmpty: Bool { wordsWritten == 0 && suggestionsAccepted == 0 && daysUsed == 0 }
}

/// Monthly numbers for the "Your month with Tabbit" card, derived from `StatsStore.days`
/// (which keeps every day), so nothing new is stored.
enum MonthlyRecap {
    /// This month and the 11 before it.
    static let monthLimit = 12

    /// Exactly `limit` months, oldest first, ending with the month that contains `today`.
    /// Months without data are included with zeros; days outside the window and malformed keys are ignored.
    static func months(from days: [String: DayStats], today: Date, calendar: Calendar,
                       limit: Int = monthLimit) -> [MonthRecap] {
        guard limit > 0, let thisMonth = monthStart(of: today, calendar: calendar) else { return [] }
        var recaps: [MonthRecap] = []
        var indexByMonth: [MonthKey: Int] = [:]
        for back in (0..<limit).reversed() {
            guard let start = calendar.date(byAdding: .month, value: -back, to: thisMonth) else { continue }
            indexByMonth[MonthKey(start, calendar: calendar)] = recaps.count
            recaps.append(MonthRecap(monthStart: start, wordsWritten: 0, suggestionsAccepted: 0, daysUsed: 0))
        }
        for (key, day) in days {
            guard let date = StatsDay.date(forKey: key, calendar: calendar),
                  let index = indexByMonth[MonthKey(date, calendar: calendar)] else { continue }
            recaps[index].wordsWritten += max(0, day.wordsAccepted)
            recaps[index].suggestionsAccepted += max(0, day.suggestionsAccepted)
            recaps[index].keystrokesSaved += max(0, day.keystrokesSaved)
            if isActive(day) { recaps[index].daysUsed += 1 }
        }
        return recaps
    }

    /// A day counts as used when something was accepted: words, a suggestion or a typo fix.
    static func isActive(_ day: DayStats) -> Bool {
        day.wordsAccepted > 0 || day.suggestionsAccepted > 0 || day.typosAccepted > 0
    }

    static func monthStart(of date: Date, calendar: Calendar) -> Date? {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date))
    }

    private struct MonthKey: Hashable {
        var year: Int
        var month: Int

        init(_ date: Date, calendar: Calendar) {
            let parts = calendar.dateComponents([.year, .month], from: date)
            year = parts.year ?? 0
            month = parts.month ?? 0
        }
    }
}
