import Foundation

/// Today's numbers for the "Get Today's Stats" action, plus a sentence Siri can read out.
/// Counts only, like everything in Stats.
struct IntentStatsReport: Equatable {
    var wordsAccepted: Int
    var suggestionsShown: Int
    var suggestionsAccepted: Int
    /// Accepted suggestions out of those shown, 0...1. nil when none were shown.
    var acceptanceRate: Double?
    var timeSaved: TimeInterval

    init(day: DayStats) {
        wordsAccepted = day.wordsAccepted
        suggestionsShown = day.suggestionsShown
        suggestionsAccepted = day.suggestionsAccepted
        acceptanceRate = StatsMath.ratio(day.suggestionsAccepted, of: day.suggestionsShown)
        timeSaved = day.timeSaved
    }

    /// Acceptance rate as a whole-number percentage, 0 when nothing was shown (Shortcuts wants a plain number).
    var acceptancePercent: Double { ((acceptanceRate ?? 0) * 100).rounded() }

    var minutesSaved: Double { (timeSaved / 60 * 10).rounded() / 10 }

    /// One sentence, e.g. "Today you accepted 42 words and 30% of suggestions, saving 3m of typing."
    var summary: String {
        guard wordsAccepted > 0 || suggestionsAccepted > 0 else {
            return suggestionsShown > 0
                ? tr("You haven’t accepted any of today’s \(StatsFormat.count(suggestionsShown, "suggestion")) yet.")
                : tr("You haven’t accepted any suggestions today yet.")
        }
        let words = StatsFormat.count(wordsAccepted, "word")
        guard let acceptanceRate else { return tr("Today you accepted \(words), saving \(spokenDuration) of typing.") }
        return tr("Today you accepted \(words) and \(StatsFormat.percent(acceptanceRate)) of suggestions, saving \(spokenDuration) of typing.")
    }

    /// `StatsFormat.duration`, except that "<1m" reads badly in a sentence.
    private var spokenDuration: String {
        timeSaved < 60 ? tr("less than a minute") : StatsFormat.duration(timeSaved)
    }
}
