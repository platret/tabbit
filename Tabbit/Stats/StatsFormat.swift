import Foundation

/// Text formatting for statistics: short, glanceable values.
enum StatsFormat {
    /// "0m", "<1m", "12m", "1h 4m".
    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "0m" }
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "<1m" }
        let hours = minutes / 60
        if hours == 0 { return "\(minutes)m" }
        let rest = minutes % 60
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// Whole percent. Tiny and near-complete shares say so instead of rounding to 0% or 100%.
    static func percent(_ ratio: Double?) -> String {
        guard let ratio, ratio > 0 else { return "0%" }
        let percent = ratio * 100
        if percent < 1 { return "<1%" }
        if percent > 99, ratio < 1 { return ">99%" }
        return "\(Int(percent.rounded()))%"
    }

    /// "1 day", "3 days", in the app's language.
    static func count(_ value: Int, _ singular: String, _ plural: String? = nil) -> String {
        tr(AppText(key: value == 1 ? "1 \(singular)" : "%@ \(plural ?? singular + "s")", values: value == 1 ? [] : [number(value)]))
    }

    static func number(_ value: Int) -> String {
        value.formatted(.number)
    }

    /// Localised hour name, e.g. "12 AM" or "15 Uhr".
    static func hour(_ hour: Int, calendar: Calendar) -> String {
        // A fixed day without a daylight-saving switch, so no hour is skipped or repeated.
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour)) ?? Date()
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = calendar.timeZone
        style.locale = AppTexts.shared.language.locale ?? calendar.locale ?? .autoupdatingCurrent
        return date.formatted(style)
    }
}
