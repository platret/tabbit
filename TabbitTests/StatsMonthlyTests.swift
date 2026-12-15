import XCTest
@testable import Tabbit

/// Day counts with the fields the monthly recap reads.
private func day(words: Int = 0, suggestions: Int = 0, typos: Int = 0, shown: Int = 0) -> DayStats {
    var day = DayStats()
    day.wordsAccepted = words
    day.suggestionsAccepted = suggestions
    day.typosAccepted = typos
    day.suggestionsShown = shown
    return day
}

private func monthStart(_ year: Int, _ month: Int, calendar: Calendar = StatsFixtures.calendar) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: 1))!
}

final class StatsMonthlyRecapTests: XCTestCase {
    private let calendar = StatsFixtures.calendar

    func testReturnsTwelveMonthsOldestFirstEndingThisMonth() {
        let months = MonthlyRecap.months(from: [:], today: StatsFixtures.date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(MonthlyRecap.monthLimit, 12)
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months.first?.monthStart, monthStart(2026, 1))
        XCTAssertEqual(months.last?.monthStart, monthStart(2026, 12))
        XCTAssertEqual(months.map(\.monthStart), (1...12).map { monthStart(2026, $0) })
        XCTAssertTrue(months.allSatisfy(\.isEmpty))
    }

    func testCustomLimit() {
        let months = MonthlyRecap.months(from: [:], today: StatsFixtures.date(2026, 3, 1), calendar: calendar, limit: 3)
        XCTAssertEqual(months.map(\.monthStart), [monthStart(2026, 1), monthStart(2026, 2), monthStart(2026, 3)])
        XCTAssertTrue(MonthlyRecap.months(from: [:], today: StatsFixtures.date(2026, 3, 1), calendar: calendar,
                                          limit: 0).isEmpty)
    }

    func testBucketsOnTheLastAndFirstDayOfAMonth() {
        let days = [
            StatsFixtures.key(2026, 1, 31): day(words: 10, suggestions: 2),
            StatsFixtures.key(2026, 2, 1): day(words: 7, suggestions: 1),
        ]
        let months = MonthlyRecap.months(from: days, today: StatsFixtures.date(2026, 2, 1, hour: 0), calendar: calendar)
        let january = months[months.count - 2]
        let february = months[months.count - 1]
        XCTAssertEqual(january.monthStart, monthStart(2026, 1))
        XCTAssertEqual(january.wordsWritten, 10)
        XCTAssertEqual(january.suggestionsAccepted, 2)
        XCTAssertEqual(january.daysUsed, 1)
        XCTAssertEqual(february.monthStart, monthStart(2026, 2))
        XCTAssertEqual(february.wordsWritten, 7)
        XCTAssertEqual(february.daysUsed, 1)
    }

    func testDecemberToJanuaryAcrossAYear() {
        let days = [
            StatsFixtures.key(2026, 12, 31): day(words: 40, suggestions: 4),
            StatsFixtures.key(2027, 1, 1): day(words: 5, suggestions: 1),
        ]
        let months = MonthlyRecap.months(from: days, today: StatsFixtures.date(2027, 1, 1), calendar: calendar)
        XCTAssertEqual(months.last?.monthStart, monthStart(2027, 1))
        XCTAssertEqual(months.last?.wordsWritten, 5)
        XCTAssertEqual(months[10].monthStart, monthStart(2026, 12))
        XCTAssertEqual(months[10].wordsWritten, 40)
        XCTAssertEqual(months.first?.monthStart, monthStart(2026, 2))
    }

    func testLeapDay() {
        let days = [
            StatsFixtures.key(2028, 2, 28): day(words: 3, suggestions: 1),
            StatsFixtures.key(2028, 2, 29): day(words: 4, suggestions: 1),
            StatsFixtures.key(2028, 3, 1): day(words: 9, suggestions: 2),
        ]
        let months = MonthlyRecap.months(from: days, today: StatsFixtures.date(2028, 3, 1), calendar: calendar)
        XCTAssertEqual(months[10].monthStart, monthStart(2028, 2))
        XCTAssertEqual(months[10].wordsWritten, 7)
        XCTAssertEqual(months[10].daysUsed, 2)
        XCTAssertEqual(months[11].wordsWritten, 9)
        XCTAssertEqual(months[11].daysUsed, 1)
    }

    func testDataThirteenMonthsOldAndInTheFutureIsLeftOut() {
        let days = [
            StatsFixtures.key(2025, 12, 31): day(words: 1_000, suggestions: 50),
            StatsFixtures.key(2025, 11, 15): day(words: 1_000, suggestions: 50),
            StatsFixtures.key(2026, 1, 1): day(words: 2, suggestions: 1),
            StatsFixtures.key(2027, 1, 1): day(words: 1_000, suggestions: 50),
        ]
        let months = MonthlyRecap.months(from: days, today: StatsFixtures.date(2026, 12, 31, hour: 23), calendar: calendar)
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months.reduce(0) { $0 + $1.wordsWritten }, 2)
        XCTAssertEqual(months.first?.wordsWritten, 2)
    }

    func testEmptyMonthsInBetweenAreZeros() {
        let days = [
            StatsFixtures.key(2026, 9, 3): day(words: 12, suggestions: 3),
            StatsFixtures.key(2026, 12, 2): day(words: 8, suggestions: 2),
        ]
        let months = MonthlyRecap.months(from: days, today: StatsFixtures.date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(months[8].wordsWritten, 12)
        for index in [9, 10] {
            XCTAssertEqual(months[index], MonthRecap(monthStart: monthStart(2026, index + 1), wordsWritten: 0,
                                                     suggestionsAccepted: 0, daysUsed: 0))
            XCTAssertTrue(months[index].isEmpty)
        }
        XCTAssertEqual(months[11].wordsWritten, 8)
    }

    func testDaysUsedCountsOnlyDaysWithSomethingAccepted() {
        let days = [
            StatsFixtures.key(2026, 12, 1): day(words: 3, suggestions: 1),
            StatsFixtures.key(2026, 12, 2): day(typos: 1),
            StatsFixtures.key(2026, 12, 3): day(shown: 9),
            StatsFixtures.key(2026, 12, 4): DayStats(),
            StatsFixtures.key(2026, 12, 5): day(words: 2),
            StatsFixtures.key(2026, 12, 6): day(suggestions: 1),
        ]
        let december = MonthlyRecap.months(from: days, today: StatsFixtures.date(2026, 12, 15), calendar: calendar).last
        XCTAssertEqual(december?.daysUsed, 4, "Days with only shown suggestions or nothing at all are not used days")
        XCTAssertEqual(december?.wordsWritten, 5)
        XCTAssertEqual(december?.suggestionsAccepted, 2)
        XCTAssertEqual(december?.isEmpty, false)
    }

    func testTypoOnlyMonthIsNotEmpty() {
        let recap = MonthRecap(monthStart: monthStart(2026, 12), wordsWritten: 0, suggestionsAccepted: 0, daysUsed: 1)
        XCTAssertFalse(recap.isEmpty)
    }

    func testMalformedKeysAreIgnored() {
        let days = [
            "garbage": day(words: 100, suggestions: 1),
            "2026-12": day(words: 100, suggestions: 1),
            "": day(words: 100, suggestions: 1),
            StatsFixtures.key(2026, 12, 9): day(words: 1, suggestions: 1),
        ]
        let december = MonthlyRecap.months(from: days, today: StatsFixtures.date(2026, 12, 15), calendar: calendar).last
        XCTAssertEqual(december?.wordsWritten, 1)
        XCTAssertEqual(december?.daysUsed, 1)
    }

    /// Day keys are local dates, so the last day of a month stays in that month whatever the time zone.
    func testBucketingFollowsTheCalendarsTimeZone() {
        for zone in ["Pacific/Auckland", "America/Los_Angeles", "UTC"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            let today = calendar.date(from: DateComponents(year: 2026, month: 2, day: 10, hour: 12))!
            let days = ["2026-01-31": day(words: 4, suggestions: 1), "2026-02-01": day(words: 6, suggestions: 1)]
            let months = MonthlyRecap.months(from: days, today: today, calendar: calendar)
            XCTAssertEqual(months[10].monthStart, monthStart(2026, 1, calendar: calendar), zone)
            XCTAssertEqual(months[10].wordsWritten, 4, zone)
            XCTAssertEqual(months[11].wordsWritten, 6, zone)
        }
    }
}

final class StatsTimeSavedFormatTests: XCTestCase {
    /// The month card's time is the Overview tile's: keystrokes saved at `StatsMath.secondsPerKeystroke`.
    func testUsesTheSameEstimateAsTheTimeSavedTile() {
        let recap = MonthRecap(monthStart: monthStart(2026, 12), wordsWritten: 675, suggestionsAccepted: 90,
                               daysUsed: 9, keystrokesSaved: 3_000)
        XCTAssertEqual(recap.timeSaved, StatsMath.timeSaved(keystrokes: 3_000))
        XCTAssertEqual(recap.timeSaved, 600)
        XCTAssertEqual(TimeSavedCardModel(recap: recap, calendar: StatsFixtures.calendar).timeSavedText,
                       "About 10 minutes saved", "not 675 words at a typing pace (about 15 minutes)")
    }

    func testNothingAndLessThanAMinute() {
        XCTAssertEqual(TimeSavedFormat.phrase(for: 0), "no time yet")
        XCTAssertEqual(TimeSavedFormat.phrase(for: -4.5), "no time yet")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 1.5), "less than a minute")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 30), "less than a minute")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 58.5), "less than a minute")
    }

    func testUnderTenMinutesToTheNearestMinute() {
        XCTAssertEqual(TimeSavedFormat.phrase(for: 60), "about 1 minute")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 88.5), "about 1 minute")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 90), "about 2 minutes")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 420), "about 7 minutes")
    }

    func testUnderAnHourToTheNearestFiveMinutes() {
        XCTAssertEqual(TimeSavedFormat.phrase(for: 600), "about 10 minutes")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 780), "about 15 minutes") // 13 minutes
        XCTAssertEqual(TimeSavedFormat.phrase(for: 1860), "about 30 minutes") // 31 minutes
        XCTAssertEqual(TimeSavedFormat.phrase(for: 3000), "about 50 minutes")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 3585), "about 1 hour", "59.75 minutes rounds up to the hour")
    }

    func testHoursToTheNearestTenMinutes() {
        XCTAssertEqual(TimeSavedFormat.phrase(for: 3600), "about 1 hour")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 3900), "about 1 hour 10 minutes") // 65 minutes
        XCTAssertEqual(TimeSavedFormat.phrase(for: 4800), "about 1 hour 20 minutes")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 7200), "about 2 hours")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 7500), "about 2 hours 10 minutes") // 125 minutes
        XCTAssertEqual(TimeSavedFormat.phrase(for: 35_850), "about 10 hours", "597.5 minutes rounds to 10 hours")
    }

    func testTenHoursAndMoreToTheNearestHour() {
        XCTAssertEqual(TimeSavedFormat.phrase(for: 36_000), "about 10 hours")
        XCTAssertEqual(TimeSavedFormat.phrase(for: 45_000), "about 13 hours") // 12.5 hours
        XCTAssertEqual(TimeSavedFormat.phrase(for: 39_450), "about 11 hours") // 10.96 hours
    }

    func testMonthTitleAndNameFollowTheCalendarsLanguage() {
        var german = StatsFixtures.calendar
        german.locale = Locale(identifier: "de_DE")
        let date = StatsFixtures.date(2026, 12, 1)
        XCTAssertEqual(TimeSavedFormat.monthTitle(for: date, calendar: StatsFixtures.calendar), "December 2026")
        XCTAssertEqual(TimeSavedFormat.monthName(for: date, calendar: StatsFixtures.calendar), "December")
        XCTAssertEqual(TimeSavedFormat.monthTitle(for: date, calendar: german), "Dezember 2026")
        XCTAssertEqual(TimeSavedFormat.monthName(for: date, calendar: german), "Dezember")
    }
}

final class StatsTimeSavedCardModelTests: XCTestCase {
    private let december = monthStart(2026, 12)

    func testFilledMonth() {
        let recap = MonthRecap(monthStart: december, wordsWritten: 3_200, suggestionsAccepted: 86, daysUsed: 12,
                               keystrokesSaved: 24_000)
        let model = TimeSavedCardModel(recap: recap, calendar: StatsFixtures.calendar)
        XCTAssertFalse(model.isEmpty)
        XCTAssertEqual(model.monthTitle, "December 2026")
        XCTAssertEqual(model.monthName, "December")
        XCTAssertEqual(model.wordsNumber, "3,200")
        XCTAssertEqual(model.wordsUnit, "words")
        XCTAssertEqual(model.wordsText, "3,200 words")
        XCTAssertEqual(model.timeSavedText, "About 1 hour 20 minutes saved")
        XCTAssertEqual(model.suggestionsText, "86 suggestions accepted")
        XCTAssertEqual(model.daysText, "used on 12 days")
        XCTAssertEqual(model.detailText, "86 suggestions accepted · used on 12 days")
        XCTAssertEqual(model.imageFileName, "Tabbit December 2026.png")
    }

    func testSingulars() {
        let recap = MonthRecap(monthStart: december, wordsWritten: 1, suggestionsAccepted: 1, daysUsed: 1,
                               keystrokesSaved: 4)
        let model = TimeSavedCardModel(recap: recap, calendar: StatsFixtures.calendar)
        XCTAssertEqual(model.wordsText, "1 word")
        XCTAssertEqual(model.wordsUnit, "word")
        XCTAssertEqual(model.timeSavedText, "Less than a minute saved")
        XCTAssertEqual(model.detailText, "1 suggestion accepted · used on 1 day")
    }

    func testEmptyMonth() {
        let recap = MonthRecap(monthStart: december, wordsWritten: 0, suggestionsAccepted: 0, daysUsed: 0)
        let model = TimeSavedCardModel(recap: recap, calendar: StatsFixtures.calendar)
        XCTAssertTrue(model.isEmpty)
        XCTAssertEqual(model.wordsText, "0 words")
        XCTAssertEqual(model.timeSavedText, "No time saved yet")
        XCTAssertEqual(model.monthTitle, "December 2026")
    }

    func testMonthAndNumbersFollowTheCalendarsLocale() {
        var german = StatsFixtures.calendar
        german.locale = Locale(identifier: "de_DE")
        let recap = MonthRecap(monthStart: monthStart(2026, 3, calendar: german), wordsWritten: 12_400,
                               suggestionsAccepted: 1_002, daysUsed: 20)
        let model = TimeSavedCardModel(recap: recap, calendar: german)
        XCTAssertEqual(model.monthTitle, "März 2026")
        XCTAssertEqual(model.wordsNumber, "12.400")
        XCTAssertEqual(model.suggestionsText, "1.002 suggestions accepted")
        XCTAssertEqual(model.imageFileName, "Tabbit März 2026.png")
    }

    /// The share picture carries counts and the month only; nothing that names an app.
    func testModelHoldsNoAppNames() {
        var day = DayStats()
        day.wordsAccepted = 50
        day.suggestionsAccepted = 5
        day.wordsAcceptedByApp = ["Secret Mail App": 50]
        let recap = MonthlyRecap.months(from: [StatsFixtures.key(2026, 12, 3): day],
                                        today: StatsFixtures.date(2026, 12, 15), calendar: StatsFixtures.calendar).last!
        let model = TimeSavedCardModel(recap: recap, calendar: StatsFixtures.calendar)
        let texts = [model.monthTitle, model.monthName, model.wordsText, model.timeSavedText, model.detailText,
                     model.imageFileName]
        XCTAssertFalse(texts.contains { $0.contains("Secret") })
        XCTAssertEqual(model.wordsText, "50 words")
    }
}

@MainActor
final class StatsMonthlyStoreTests: XCTestCase {
    func testStoreRecapReflectsRecordedAccepts() {
        let clock = StatsTestClock(StatsFixtures.date(2026, 11, 30, hour: 22))
        let store = StatsStore(fileURL: nil, calendar: StatsFixtures.calendar, now: { clock.now },
                               notificationCenter: NotificationCenter())
        store.recordSuggestionShown(words: 3, app: "Mail")
        store.recordAccepted(words: 3, keystrokesSaved: 12, app: "Mail")

        clock.now = StatsFixtures.date(2026, 12, 2, hour: 9)
        store.recordSuggestionShown(words: 4, app: "Notes")
        store.recordAccepted(words: 4, keystrokesSaved: 15, app: "Notes")
        store.recordSuggestionShown(words: 2, app: "Notes")
        store.recordAccepted(words: 2, keystrokesSaved: 7, app: "Notes")
        store.recordAcceptUndone(words: 2, keystrokesSaved: 7, app: "Notes")

        let months = store.monthlyRecap()
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months.last, MonthRecap(monthStart: monthStart(2026, 12), wordsWritten: 4,
                                               suggestionsAccepted: 2, daysUsed: 1, keystrokesSaved: 15))
        XCTAssertEqual(months[10], MonthRecap(monthStart: monthStart(2026, 11), wordsWritten: 3,
                                              suggestionsAccepted: 1, daysUsed: 1, keystrokesSaved: 12))
        XCTAssertEqual(store.monthlyRecap(limit: 1).map(\.monthStart), [monthStart(2026, 12)])
    }

    /// The month card sits right under the Overview's "Time saved" tile: for the same days they show the same time.
    func testTheMonthCardAndTheTimeSavedTileAgree() {
        let clock = StatsTestClock(StatsFixtures.date(2026, 12, 1, hour: 9))
        let store = StatsStore(fileURL: nil, calendar: StatsFixtures.calendar, now: { clock.now },
                               notificationCenter: NotificationCenter())
        for day in 1...10 {
            clock.now = StatsFixtures.date(2026, 12, day, hour: 9)
            for _ in 0..<15 {
                store.recordSuggestionShown(words: 5, app: "Mail")
                store.recordAccepted(words: 5, keystrokesSaved: 20, app: "Mail")
            }
        }
        let summary = store.summary(for: .allTime)
        XCTAssertEqual(summary.totals.wordsAccepted, 750)
        guard let december = store.monthlyRecap().last else { return XCTFail("no month") }
        XCTAssertEqual(december.timeSaved, summary.timeSaved)
        XCTAssertEqual(StatsFormat.duration(summary.timeSaved), "10m")
        XCTAssertEqual(TimeSavedCardModel(recap: december, calendar: StatsFixtures.calendar).timeSavedText,
                       "About 10 minutes saved", "not 750 words at 40 a minute (about 20 minutes)")
    }

    func testEmptyStoreGivesTwelveEmptyMonths() {
        let store = StatsStore(fileURL: nil, calendar: StatsFixtures.calendar,
                               now: { StatsFixtures.date(2026, 12, 15) }, notificationCenter: NotificationCenter())
        let months = store.monthlyRecap()
        XCTAssertEqual(months.count, 12)
        XCTAssertTrue(months.allSatisfy(\.isEmpty))
    }
}
