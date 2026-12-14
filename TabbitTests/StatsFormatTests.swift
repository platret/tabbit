import XCTest
@testable import Tabbit

final class StatsFormatTests: XCTestCase {
    func testTimeSavedFromKeystrokes() {
        XCTAssertEqual(StatsMath.timeSaved(keystrokes: 6), 1.2, accuracy: 0.0001)
        XCTAssertEqual(StatsFormat.duration(StatsMath.timeSaved(keystrokes: 0)), "0m")
        XCTAssertEqual(StatsFormat.duration(StatsMath.timeSaved(keystrokes: 6)), "<1m")
        XCTAssertEqual(StatsFormat.duration(StatsMath.timeSaved(keystrokes: 299)), "<1m")
        XCTAssertEqual(StatsFormat.duration(StatsMath.timeSaved(keystrokes: 300)), "1m")
        XCTAssertEqual(StatsFormat.duration(StatsMath.timeSaved(keystrokes: 3_600)), "12m")
    }

    func testDurationWithHours() {
        XCTAssertEqual(StatsFormat.duration(59 * 60 + 59), "59m")
        XCTAssertEqual(StatsFormat.duration(3_600), "1h")
        XCTAssertEqual(StatsFormat.duration(64 * 60 + 30), "1h 4m")
        XCTAssertEqual(StatsFormat.duration(26 * 3_600 + 5 * 60), "26h 5m")
    }

    func testPercent() {
        XCTAssertEqual(StatsFormat.percent(nil), "0%")
        XCTAssertEqual(StatsFormat.percent(0), "0%")
        XCTAssertEqual(StatsFormat.percent(StatsMath.ratio(1, of: 9)), "11%")
        XCTAssertEqual(StatsFormat.percent(StatsMath.ratio(2, of: 7)), "29%")
        XCTAssertEqual(StatsFormat.percent(StatsMath.ratio(1, of: 400)), "<1%")
        XCTAssertEqual(StatsFormat.percent(StatsMath.ratio(399, of: 400)), ">99%")
        XCTAssertEqual(StatsFormat.percent(StatsMath.ratio(5, of: 5)), "100%")
    }

    func testRatioIsClampedAndGuardsZero() {
        XCTAssertNil(StatsMath.ratio(3, of: 0))
        XCTAssertEqual(StatsMath.ratio(12, of: 10), 1)
    }

    func testCountsArePluralised() {
        XCTAssertEqual(StatsFormat.count(1, "day"), "1 day")
        XCTAssertEqual(StatsFormat.count(0, "day"), "0 days")
        XCTAssertEqual(StatsFormat.count(6, "keystroke"), "6 keystrokes")
    }

    func testHourNames() {
        func hour(_ value: Int) -> String {
            // ICU separates the period with a narrow no-break space.
            StatsFormat.hour(value, calendar: StatsFixtures.calendar).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertEqual(hour(0), "12 AM")
        XCTAssertEqual(hour(12), "12 PM")
        XCTAssertEqual(hour(23), "11 PM")
    }

    func testWrittenShareOfADay() {
        var day = DayStats()
        day.wordsAccepted = 2
        day.wordsTyped = 5
        XCTAssertEqual(StatsFormat.percent(day.writtenShare), "29%")
        XCTAssertNil(DayStats().writtenShare)
    }
}
