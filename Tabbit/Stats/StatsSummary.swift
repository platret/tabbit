import Foundation

enum StatsRange: String, CaseIterable, Identifiable {
    case sevenDays
    case thirtyDays
    case allTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sevenDays: return tr("7 days")
        case .thirtyDays: return tr("30 days")
        case .allTime: return tr("All time")
        }
    }

    /// Number of days covered, ending today. nil for all time.
    var dayCount: Int? {
        switch self {
        case .sevenDays: return 7
        case .thirtyDays: return 30
        case .allTime: return nil
        }
    }

    /// Trailing phrase for totals, e.g. "in the last 30 days".
    var periodPhrase: String {
        switch self {
        case .sevenDays, .thirtyDays: return tr("in the last \(dayCount ?? 0) days")
        case .allTime: return tr("all time")
        }
    }
}

/// One bar of the "Words accepted" chart: a day, week or month starting at `start`.
struct WordsBucket: Identifiable, Equatable {
    var start: Date
    var words: Int
    var id: Date { start }
}

struct AppUsage: Identifiable, Equatable {
    var name: String
    var words: Int
    var id: String { name }
}

/// Everything the Statistics page shows for one range, computed from the daily counts.
struct StatsSummary: Equatable {
    static let topAppLimit = 5

    var range: StatsRange
    /// Counts summed over the range.
    var totals: DayStats
    var wordsAcceptedToday: Int
    var currentStreak: Int
    var longestStreak: Int
    var buckets: [WordsBucket]
    /// Size of one chart bar: `.day`, `.weekOfYear` or `.month`.
    var bucketUnit: Calendar.Component
    var topApps: [AppUsage]

    init(days: [String: DayStats], range: StatsRange, today: Date, calendar: Calendar) {
        let todayStart = calendar.startOfDay(for: today)
        let firstDay = Self.firstDay(of: range, days: days, today: todayStart, calendar: calendar)
        let firstKey = StatsDay.key(for: firstDay, calendar: calendar)
        let todayKey = StatsDay.key(for: todayStart, calendar: calendar)
        let inRange = days.filter { $0.key >= firstKey && $0.key <= todayKey }

        self.range = range
        totals = inRange.values.reduce(DayStats(), +)
        wordsAcceptedToday = days[todayKey]?.wordsAccepted ?? 0

        let activeDays = Set(days.filter { $0.value.wordsAccepted > 0 }.keys)
        let streaks = Self.streaks(activeDayKeys: activeDays, today: todayStart, calendar: calendar)
        currentStreak = streaks.current
        longestStreak = streaks.longest

        bucketUnit = Self.bucketUnit(from: firstDay, to: todayStart, calendar: calendar)
        buckets = Self.buckets(days: inRange, from: firstDay, to: todayStart, unit: bucketUnit, calendar: calendar)
        topApps = totals.wordsAcceptedByApp
            .filter { $0.value > 0 }
            .map { AppUsage(name: $0.key, words: $0.value) }
            .sorted { $0.words != $1.words ? $0.words > $1.words : $0.name < $1.name }
            .prefix(Self.topAppLimit)
            .map { $0 }
    }

    var acceptanceRate: Double? { StatsMath.ratio(totals.suggestionsAccepted, of: totals.suggestionsShown) }
    var writtenShare: Double? { totals.writtenShare }
    var timeSaved: TimeInterval { totals.timeSaved }

    /// Hour of the day (0...23) with the most accepted words, nil when nothing was accepted.
    var busiestHour: Int? {
        let hourly = totals.hourlyWordsAccepted
        guard let best = hourly.max(), best > 0 else { return nil }
        return hourly.firstIndex(of: best)
    }

    // MARK: - Calculation

    /// Days with at least one accepted word count towards a streak. An empty today does not
    /// break the streak yet: it continues from yesterday until the day is over.
    static func streaks(activeDayKeys: Set<String>, today: Date, calendar: Calendar) -> (current: Int, longest: Int) {
        func key(_ offset: Int) -> String? {
            calendar.date(byAdding: .day, value: offset, to: today).map { StatsDay.key(for: $0, calendar: calendar) }
        }

        var current = 0
        var offset = activeDayKeys.contains(key(0) ?? "") ? 0 : -1
        while let dayKey = key(offset), activeDayKeys.contains(dayKey) {
            current += 1
            offset -= 1
        }

        let dates = activeDayKeys.compactMap { StatsDay.date(forKey: $0, calendar: calendar) }.sorted()
        var longest = 0
        var run = 0
        var previous: Date?
        for date in dates {
            if let previous, calendar.dateComponents([.day], from: previous, to: date).day == 1 {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            previous = date
        }
        return (current, max(longest, current))
    }

    private static func firstDay(of range: StatsRange, days: [String: DayStats], today: Date, calendar: Calendar) -> Date {
        if let count = range.dayCount {
            return calendar.date(byAdding: .day, value: -(count - 1), to: today) ?? today
        }
        let earliest = days.keys.sorted().lazy.compactMap { StatsDay.date(forKey: $0, calendar: calendar) }.first
        return min(earliest ?? today, today)
    }

    /// Daily bars up to two months, weekly up to about a year, monthly beyond.
    static func bucketUnit(from start: Date, to end: Date, calendar: Calendar) -> Calendar.Component {
        let span = (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
        switch span {
        case ...62: return .day
        case ...370: return .weekOfYear
        default: return .month
        }
    }

    private static func buckets(
        days: [String: DayStats],
        from start: Date,
        to end: Date,
        unit: Calendar.Component,
        calendar: Calendar
    ) -> [WordsBucket] {
        func bucketStart(_ date: Date) -> Date {
            calendar.dateInterval(of: unit, for: date)?.start ?? calendar.startOfDay(for: date)
        }

        var wordsByStart: [Date: Int] = [:]
        for (key, day) in days {
            guard let date = StatsDay.date(forKey: key, calendar: calendar) else { continue }
            wordsByStart[bucketStart(date), default: 0] += day.wordsAccepted
        }

        var result: [WordsBucket] = []
        var cursor = bucketStart(start)
        let last = bucketStart(end)
        while cursor <= last {
            result.append(WordsBucket(start: cursor, words: wordsByStart[cursor] ?? 0))
            guard let next = calendar.date(byAdding: unit, value: 1, to: cursor) else { break }
            cursor = bucketStart(next)
        }
        return result
    }
}
