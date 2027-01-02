import Foundation

/// The one-line state shown in the sidebar header and the menu bar menu: "On · 12 words today", "Paused until 3:15 PM", "Off",
/// or what is still missing ("Accessibility is off").
struct ActivityStatus: Equatable {
    enum State: Equatable { case on, paused, off, notReady }

    var state: State
    /// Short line for the sidebar ("On · 12 words today").
    var summary: String
    /// Menu bar headline ("Tabbit is on").
    var headline: String

    static func make(
        suggestionsEnabled: Bool,
        pausedUntil: Date?,
        wordsToday: Int,
        gap: SetupGap? = nil,
        now: Date = Date(),
        formatTime: (Date) -> String = { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppTexts.shared.language.locale ?? .autoupdatingCurrent)) }
    ) -> ActivityStatus {
        if !suggestionsEnabled {
            return ActivityStatus(state: .off, summary: tr("Off"), headline: tr("\(Brand.name) is off"))
        }
        if let until = pausedUntil, until > now {
            return ActivityStatus(state: .paused,
                                  summary: tr("Paused until \(formatTime(until))"),
                                  headline: tr("\(Brand.name) is paused"))
        }
        if let gap {
            return ActivityStatus(state: .notReady, summary: gap.title,
                                  headline: gap.needsAction ? tr("\(Brand.name) isn’t ready yet") : tr("\(Brand.name) is getting ready"))
        }
        return ActivityStatus(state: .on,
                              summary: tr("On · \(wordsTodayText(wordsToday))"),
                              headline: tr("\(Brand.name) is on"))
    }

    static func wordsTodayText(_ count: Int) -> String {
        tr(count, one: "1 word today", other: "\(count.formatted()) words today")
    }
}

/// The durations offered by "Pause for".
enum PauseOption: CaseIterable, Identifiable {
    case fifteenMinutes, oneHour, fourHours, untilTomorrow

    var id: Self { self }

    var title: String {
        switch self {
        case .fifteenMinutes: return tr("15 minutes")
        case .oneHour: return tr("1 hour")
        case .fourHours: return tr("4 hours")
        case .untilTomorrow: return tr("Until tomorrow")
        }
    }

    /// When suggestions come back. "Until tomorrow" means the start of the next day.
    func resumeDate(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .fifteenMinutes: return now.addingTimeInterval(15 * 60)
        case .oneHour: return now.addingTimeInterval(60 * 60)
        case .fourHours: return now.addingTimeInterval(4 * 60 * 60)
        case .untilTomorrow:
            let startOfToday = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(24 * 60 * 60)
        }
    }
}
