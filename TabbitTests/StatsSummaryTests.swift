import XCTest
@testable import Tabbit

final class StatsSummaryTests: XCTestCase {
    private let calendar = StatsFixtures.calendar
    private let today = StatsFixtures.date(2026, 12, 14, hour: 16)

    private func summary(_ days: [String: DayStats], _ range: StatsRange = .allTime) -> StatsSummary {
        StatsSummary(days: days, range: range, today: today, calendar: calendar)
    }

    private func key(_ offset: Int) -> String { StatsFixtures.key(offset, from: today) }

    // MARK: Ranges

    func testRangesCoverTodayAndThePrecedingDays() {
        let days: [String: DayStats] = [
            key(0): StatsFixtures.accepted(1),
            key(-6): StatsFixtures.accepted(10),
            key(-7): StatsFixtures.accepted(100),
            key(-29): StatsFixtures.accepted(1_000),
            key(-30): StatsFixtures.accepted(10_000),
            key(-400): StatsFixtures.accepted(100_000),
            key(1): StatsFixtures.accepted(1_000_000),
        ]
        XCTAssertEqual(summary(days, .sevenDays).totals.wordsAccepted, 11)
        XCTAssertEqual(summary(days, .thirtyDays).totals.wordsAccepted, 1_111)
        XCTAssertEqual(summary(days, .allTime).totals.wordsAccepted, 111_111, "Future days never count")
        XCTAssertEqual(summary(days, .sevenDays).wordsAcceptedToday, 1)
    }

    func testTotalsAddUpEveryCounter() {
        var a = DayStats()
        a.suggestionsShown = 5
        a.suggestionsAccepted = 1
        a.wordsAccepted = 2
        a.wordsTyped = 6
        a.typosOffered = 1
        a.keystrokesSaved = 6
        a.hourlyWordsAccepted[9] = 2
        a.wordsAcceptedByApp = ["Mail": 2]
        var b = DayStats()
        b.suggestionsShown = 4
        b.wordsTyped = 7
        b.typosOffered = 1
        b.wordsAcceptedByApp = ["Mail": 0, "Notes": 0]

        let result = summary([key(0): a, key(-1): b])
        XCTAssertEqual(result.totals.suggestionsShown, 9)
        XCTAssertEqual(result.totals.suggestionsAccepted, 1)
        XCTAssertEqual(result.totals.typosOffered, 2)
        XCTAssertEqual(result.totals.hourlyWordsAccepted[9], 2)
        XCTAssertEqual(StatsFormat.percent(result.acceptanceRate), "11%")
        XCTAssertEqual(StatsFormat.percent(result.writtenShare), "13%")
        XCTAssertEqual(result.timeSaved, 1.2, accuracy: 0.0001)
        XCTAssertEqual(result.topApps.map(\.name), ["Mail"], "Apps without accepted words are not listed")
    }

    func testRatesAreNilWithoutData() {
        let empty = summary([:])
        XCTAssertNil(empty.acceptanceRate)
        XCTAssertNil(empty.writtenShare)
        XCTAssertNil(empty.busiestHour)
        XCTAssertEqual(StatsFormat.percent(empty.acceptanceRate), "0%")
    }

    // MARK: Streaks

    private func streaks(_ offsets: [Int]) -> (current: Int, longest: Int) {
        StatsSummary.streaks(activeDayKeys: Set(offsets.map(key)), today: calendar.startOfDay(for: today), calendar: calendar)
    }

    func testStreakCountsTodayWhenActive() {
        let result = streaks([0, -1, -2])
        XCTAssertEqual(result.current, 3)
        XCTAssertEqual(result.longest, 3)
    }

    func testStreakContinuesFromYesterdayWhileTodayIsEmpty() {
        let result = streaks([-1, -2])
        XCTAssertEqual(result.current, 2)
        XCTAssertEqual(result.longest, 2)
    }

    func testStreakEndsAfterAMissedDay() {
        let result = streaks([-2, -3, -4, -5])
        XCTAssertEqual(result.current, 0)
        XCTAssertEqual(result.longest, 4)
    }

    func testLongestStreakAcrossGaps() {
        let result = streaks([0, -1, -3, -4, -5, -10])
        XCTAssertEqual(result.current, 2)
        XCTAssertEqual(result.longest, 3)
    }

    func testNoStreakWithoutActivity() {
        let result = streaks([])
        XCTAssertEqual(result.current, 0)
        XCTAssertEqual(result.longest, 0)
    }

    func testStreakSpansDaylightSavingChange() {
        // Berlin switches to summer time on 29 March 2026.
        let days = ["2026-03-28", "2026-03-29", "2026-03-30"]
        let result = StatsSummary.streaks(
            activeDayKeys: Set(days), today: StatsFixtures.date(2026, 3, 30), calendar: calendar)
        XCTAssertEqual(result.current, 3)
        XCTAssertEqual(result.longest, 3)
    }

    func testSummaryStreakIgnoresDaysWithoutAcceptedWords() {
        var typedOnly = DayStats()
        typedOnly.wordsTyped = 40
        let result = summary([key(0): typedOnly, key(-1): StatsFixtures.accepted(2)], .sevenDays)
        XCTAssertEqual(result.currentStreak, 1)
    }

    // MARK: Hours and apps

    func testBusiestHourPicksTheEarliestMaximum() {
        var day = DayStats()
        day.wordsAccepted = 12
        day.hourlyWordsAccepted[9] = 5
        day.hourlyWordsAccepted[14] = 5
        day.hourlyWordsAccepted[20] = 2
        XCTAssertEqual(summary([key(0): day]).busiestHour, 9)
    }

    func testTopAppsAreSortedAndLimited() {
        var a = DayStats()
        a.wordsAcceptedByApp = ["Mail": 5, "Notes": 9, "Slack": 5, "Safari": 1]
        var b = DayStats()
        b.wordsAcceptedByApp = ["Messages": 2, "Xcode": 3, "Mail": 1]
        let apps = summary([key(0): a, key(-3): b]).topApps
        XCTAssertEqual(apps.map(\.name), ["Notes", "Mail", "Slack", "Xcode", "Messages"])
        XCTAssertEqual(apps.map(\.words), [9, 6, 5, 3, 2])
    }

    // MARK: Chart buckets

    func testDailyBucketsFillEmptyDays() {
        let result = summary([key(0): StatsFixtures.accepted(4), key(-3): StatsFixtures.accepted(2)], .sevenDays)
        XCTAssertEqual(result.bucketUnit, .day)
        XCTAssertEqual(result.buckets.count, 7)
        XCTAssertEqual(result.buckets.map(\.words), [0, 0, 0, 2, 0, 0, 4])
        XCTAssertEqual(result.buckets.last?.start, calendar.startOfDay(for: today))
    }

    func testThirtyDayRangeHasThirtyBars() {
        XCTAssertEqual(summary([:], .thirtyDays).buckets.count, 30)
    }

    func testAllTimeBucketSizeGrowsWithHistory() {
        let short = summary([key(-20): StatsFixtures.accepted(1)])
        XCTAssertEqual(short.bucketUnit, .day)
        XCTAssertEqual(short.buckets.count, 21)

        let medium = summary([key(-100): StatsFixtures.accepted(1), key(0): StatsFixtures.accepted(2)])
        XCTAssertEqual(medium.bucketUnit, .weekOfYear)
        XCTAssertEqual(medium.buckets.reduce(0) { $0 + $1.words }, 3)

        let long = summary([key(-500): StatsFixtures.accepted(7), key(0): StatsFixtures.accepted(1)])
        XCTAssertEqual(long.bucketUnit, .month)
        XCTAssertEqual(long.buckets.first?.words, 7)
        XCTAssertEqual(long.buckets.last?.start, StatsFixtures.date(2026, 12, 1, hour: 0))
    }

    func testAllTimeWithoutHistoryIsJustToday() {
        let result = summary([:])
        XCTAssertEqual(result.buckets.count, 1)
        XCTAssertEqual(result.totals, DayStats())
    }
}
