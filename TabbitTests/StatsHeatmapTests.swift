import XCTest
@testable import Tabbit

final class StatsHeatmapTests: XCTestCase {
    private let calendar = StatsFixtures.calendar
    // A Monday; the fixture calendar starts weeks on Monday.
    private let today = StatsFixtures.date(2026, 12, 14, hour: 9)

    private func heatmap(_ days: [String: DayStats] = [:]) -> ActivityHeatmap {
        ActivityHeatmap(days: days, today: today, calendar: calendar)
    }

    func testGridShapeFollowsWeeks() {
        let map = heatmap()
        XCTAssertEqual(map.rowWeekdays, [2, 3, 4, 5, 6, 7, 1])
        XCTAssertEqual(map.columns.count, 28)
        XCTAssertTrue(map.columns.allSatisfy { $0.count == 7 })
        XCTAssertEqual(map.columns[0][0]?.date, StatsFixtures.date(2026, 6, 8, hour: 0), "Starts on the Monday before 14 June")

        let dates = map.columns.joined().compactMap { $0?.date }
        for (earlier, later) in zip(dates, dates.dropFirst()) {
            XCTAssertEqual(calendar.dateComponents([.day], from: earlier, to: later).day, 1)
        }
    }

    func testTodayIsTheLastCellAndMarked() {
        let map = heatmap()
        let lastWeek = map.columns[map.columns.count - 1]
        XCTAssertEqual(lastWeek[0]?.isToday, true)
        XCTAssertEqual(lastWeek[0]?.date, calendar.startOfDay(for: today))
        XCTAssertTrue(lastWeek.dropFirst().allSatisfy { $0 == nil }, "No cells after today")
        XCTAssertEqual(map.columns.joined().compactMap { $0 }.filter(\.isToday).count, 1)
    }

    func testLevelsAndTotal() {
        let days = [
            StatsFixtures.key(0, from: today): StatsFixtures.accepted(40),
            StatsFixtures.key(-1, from: today): StatsFixtures.accepted(10),
            StatsFixtures.key(-2, from: today): StatsFixtures.accepted(1),
            StatsFixtures.key(-400, from: today): StatsFixtures.accepted(999),
        ]
        let map = heatmap(days)
        XCTAssertEqual(map.totalWords, 51, "Only days inside the grid count")
        let cells = map.columns.joined().compactMap { $0 }
        XCTAssertEqual(cells.first(where: \.isToday)?.level, 4)
        XCTAssertEqual(cells.first { $0.words == 10 }?.level, 1)
        XCTAssertEqual(cells.first { $0.words == 1 }?.level, 1)
        XCTAssertEqual(cells.filter { $0.words == 0 }.map(\.level), Array(repeating: 0, count: cells.count - 3))
    }

    func testLevelScale() {
        XCTAssertEqual(ActivityHeatmap.level(words: 0, busiest: 10), 0)
        XCTAssertEqual(ActivityHeatmap.level(words: 1, busiest: 100), 1)
        XCTAssertEqual(ActivityHeatmap.level(words: 50, busiest: 100), 2)
        XCTAssertEqual(ActivityHeatmap.level(words: 51, busiest: 100), 3)
        XCTAssertEqual(ActivityHeatmap.level(words: 100, busiest: 100), 4)
    }

    func testMonthLabelsSitWhereMonthsBegin() {
        let labels = heatmap().monthLabels
        XCTAssertEqual(labels.map(\.column), [0, 3, 7, 12, 16, 20, 25])
        XCTAssertEqual(labels.map { calendar.component(.month, from: $0.month) }, [6, 7, 8, 9, 10, 11, 12])
    }

    func testCrowdedFirstMonthLabelIsDropped() {
        // Starting on the Monday before 21 June 2026 puts July's label only two columns in.
        let map = ActivityHeatmap(days: [:], today: StatsFixtures.date(2026, 12, 21), calendar: calendar)
        XCTAssertEqual(map.monthLabels.first?.column, 2)
        XCTAssertEqual(map.monthLabels.first.map { calendar.component(.month, from: $0.month) }, 7)
    }
}
