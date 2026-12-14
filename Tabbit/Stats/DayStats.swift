import Foundation

/// Counts for one local calendar day. Numbers and app names only, never text.
struct DayStats: Codable, Equatable {
    var wordsAccepted = 0
    var suggestionsShown = 0
    var suggestionsAccepted = 0
    var wordsTyped = 0
    var typosOffered = 0
    var typosAccepted = 0
    var keystrokesSaved = 0
    /// Words accepted in each hour of the day, index 0 = midnight.
    var hourlyWordsAccepted = Array(repeating: 0, count: 24)
    var wordsAcceptedByApp: [String: Int] = [:]

    init() {}

    /// Share of everything written this day that came from accepted suggestions.
    var writtenShare: Double? {
        StatsMath.ratio(wordsAccepted, of: wordsAccepted + wordsTyped)
    }

    var timeSaved: TimeInterval { StatsMath.timeSaved(keystrokes: keystrokesSaved) }

    static func + (lhs: DayStats, rhs: DayStats) -> DayStats {
        var sum = lhs
        sum.wordsAccepted += rhs.wordsAccepted
        sum.suggestionsShown += rhs.suggestionsShown
        sum.suggestionsAccepted += rhs.suggestionsAccepted
        sum.wordsTyped += rhs.wordsTyped
        sum.typosOffered += rhs.typosOffered
        sum.typosAccepted += rhs.typosAccepted
        sum.keystrokesSaved += rhs.keystrokesSaved
        for hour in 0..<24 {
            sum.hourlyWordsAccepted[hour] += rhs.hourlyWordsAccepted[hour]
        }
        sum.wordsAcceptedByApp.merge(rhs.wordsAcceptedByApp, uniquingKeysWith: +)
        return sum
    }

    // Tolerant decoding: fields added in later versions must not make older files unreadable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ key: CodingKeys) throws -> Int { try container.decodeIfPresent(Int.self, forKey: key) ?? 0 }
        wordsAccepted = try count(.wordsAccepted)
        suggestionsShown = try count(.suggestionsShown)
        suggestionsAccepted = try count(.suggestionsAccepted)
        wordsTyped = try count(.wordsTyped)
        typosOffered = try count(.typosOffered)
        typosAccepted = try count(.typosAccepted)
        keystrokesSaved = try count(.keystrokesSaved)
        let hourly = try container.decodeIfPresent([Int].self, forKey: .hourlyWordsAccepted) ?? []
        hourlyWordsAccepted = (0..<24).map { $0 < hourly.count ? hourly[$0] : 0 }
        wordsAcceptedByApp = try container.decodeIfPresent([String: Int].self, forKey: .wordsAcceptedByApp) ?? [:]
    }
}

/// Day keys are local calendar dates written as "yyyy-MM-dd", so they sort chronologically as strings.
enum StatsDay {
    static func key(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Start of the day named by `key`, or nil for a malformed key.
    static func date(forKey key: String, calendar: Calendar) -> Date? {
        let numbers = key.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
    }
}

enum StatsMath {
    /// Rough time a keystroke takes when typing at an everyday pace.
    static let secondsPerKeystroke: TimeInterval = 0.2

    static func timeSaved(keystrokes: Int) -> TimeInterval {
        TimeInterval(keystrokes) * secondsPerKeystroke
    }

    /// `part / whole` clamped to 0...1, or nil when there is nothing to divide by.
    static func ratio(_ part: Int, of whole: Int) -> Double? {
        guard whole > 0 else { return nil }
        return min(1, max(0, Double(part) / Double(whole)))
    }
}
