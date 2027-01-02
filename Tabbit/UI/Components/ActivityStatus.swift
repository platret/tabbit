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
        formatTime: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }
    ) -> ActivityStatus {
        if !suggestionsEnabled {
            return ActivityStatus(state: .off, summary: "Off", headline: "\(Brand.name) is off")
        }
        if let until = pausedUntil, until > now {
            return ActivityStatus(state: .paused,
                                  summary: "Paused until \(formatTime(until))",
                                  headline: "\(Brand.name) is paused")
        }
        if let gap {
            return ActivityStatus(state: .notReady, summary: gap.title,
                                  headline: gap.needsAction ? "\(Brand.name) isn’t ready yet" : "\(Brand.name) is getting ready")
        }
        return ActivityStatus(state: .on,
                              summary: "On · \(wordsTodayText(wordsToday))",
                              headline: "\(Brand.name) is on")
    }

    static func wordsTodayText(_ count: Int) -> String {
        count == 1 ? "1 word today" : "\(count.formatted()) words today"
    }
}

/// The durations offered by "Pause for".
enum PauseOption: CaseIterable, Identifiable {
    case fifteenMinutes, oneHour, fourHours, untilTomorrow

    var id: Self { self }

    var title: String {
        switch self {
        case .fifteenMinutes: return "15 minutes"
        case .oneHour: return "1 hour"
        case .fourHours: return "4 hours"
        case .untilTomorrow: return "Until tomorrow"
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
