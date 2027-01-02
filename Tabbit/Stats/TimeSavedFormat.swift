import Foundation

/// Time saved (`StatsMath.timeSaved`, the same estimate as the Overview's "Time saved") in friendly rounded words.
enum TimeSavedFormat {
    /// "no time yet", "less than a minute", "about 7 minutes", "about 1 hour 20 minutes", "about 13 hours".
    /// The rounding coarsens as the time grows: minutes, then 5 minutes, then 10 minutes, then hours.
    static func phrase(for seconds: TimeInterval) -> String {
        guard seconds > 0 else { return tr("no time yet") }
        let exact = seconds / 60
        if exact < 1 { return tr("less than a minute") }
        let rounded: Int
        if exact < 10 {
            rounded = Int(exact.rounded())
        } else if exact < 60 {
            rounded = Int((exact / 5).rounded()) * 5
        } else if exact < 600 {
            rounded = Int((exact / 10).rounded()) * 10
        } else {
            rounded = Int((exact / 60).rounded()) * 60
        }
        let hours = rounded / 60
        let rest = rounded % 60
        guard hours > 0 else { return tr("about \(unit(rest, "minute"))") }
        guard rest > 0 else { return tr("about \(unit(hours, "hour"))") }
        return tr("about \(unit(hours, "hour")) \(unit(rest, "minute"))")
    }

    private static func unit(_ value: Int, _ singular: String) -> String {
        tr(AppText(key: value == 1 ? "1 \(singular)" : "%@ \(singular)s", values: value == 1 ? [] : ["\(value)"]))
    }

    /// "December 2026" in the calendar's language.
    static func monthTitle(for date: Date, calendar: Calendar) -> String {
        format(date, template: "MMMMy", calendar: calendar)
    }

    /// "December" in the calendar's language.
    static func monthName(for date: Date, calendar: Calendar) -> String {
        format(date, template: "MMMM", calendar: calendar)
    }

    private static func format(_ date: Date, template: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = AppTexts.shared.language.locale ?? calendar.locale ?? .autoupdatingCurrent
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}

/// Everything the month card and its share image show, as ready-made text. Counts only: no app names,
/// no user name, nothing typed.
struct TimeSavedCardModel: Equatable {
    /// "December 2026".
    var monthTitle: String
    /// "December", for "My December with Tabbit".
    var monthName: String
    /// "1,240".
    var wordsNumber: String
    /// "words" or "word", the unit after `wordsNumber`.
    var wordsUnit: String
    /// "words written with Tabbit", after the number.
    var wordsLabel: String
    /// "1,240 words".
    var wordsText: String
    /// "About 31 minutes saved".
    var timeSavedText: String
    /// "86 suggestions accepted".
    var suggestionsText: String
    /// "used on 12 days".
    var daysText: String
    var isEmpty: Bool

    init(recap: MonthRecap, calendar: Calendar) {
        let locale = AppTexts.shared.language.locale ?? calendar.locale ?? .autoupdatingCurrent
        func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }
        monthTitle = TimeSavedFormat.monthTitle(for: recap.monthStart, calendar: calendar)
        monthName = TimeSavedFormat.monthName(for: recap.monthStart, calendar: calendar)
        wordsNumber = number(recap.wordsWritten)
        wordsUnit = tr(recap.wordsWritten, one: "word", other: "words")
        wordsLabel = tr(recap.wordsWritten, one: "word written with \(Brand.name)", other: "words written with \(Brand.name)")
        wordsText = "\(wordsNumber) \(wordsUnit)"
        let phrase = TimeSavedFormat.phrase(for: recap.timeSaved)
        timeSavedText = recap.timeSaved > 0
            ? tr("\(phrase.prefix(1).uppercased() + phrase.dropFirst()) saved")
            : tr("No time saved yet")
        suggestionsText = tr(recap.suggestionsAccepted, one: "1 suggestion accepted",
                             other: "\(number(recap.suggestionsAccepted)) suggestions accepted")
        daysText = tr(recap.daysUsed, one: "used on 1 day", other: "used on \(number(recap.daysUsed)) days")
        isEmpty = recap.isEmpty
    }

    /// "86 suggestions accepted · used on 12 days".
    var detailText: String { "\(suggestionsText) · \(daysText)" }

    /// Default name when saving the image: "Tabbit December 2026.png".
    var imageFileName: String { "\(Brand.name) \(monthTitle).png" }
}
