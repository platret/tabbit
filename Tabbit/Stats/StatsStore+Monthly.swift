import Foundation

extension StatsStore {
    /// This month and the ones before it (oldest first, `limit` in all), summed from the daily counts.
    func monthlyRecap(limit: Int = MonthlyRecap.monthLimit) -> [MonthRecap] {
        let today = StatsDay.date(forKey: todayKey, calendar: calendar) ?? Date()
        return MonthlyRecap.months(from: days, today: today, calendar: calendar, limit: limit)
    }
}
