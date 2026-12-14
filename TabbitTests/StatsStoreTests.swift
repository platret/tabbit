import XCTest
@testable import Tabbit

/// Fixed calendar and dates shared by the statistics tests.
enum StatsFixtures {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "en_US")
        calendar.firstWeekday = 2
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func key(_ year: Int, _ month: Int, _ day: Int) -> String {
        StatsDay.key(for: date(year, month, day), calendar: calendar)
    }

    /// Key of the day `offset` days from `date`.
    static func key(_ offset: Int, from date: Date) -> String {
        StatsDay.key(for: calendar.date(byAdding: .day, value: offset, to: date)!, calendar: calendar)
    }

    static func accepted(_ words: Int) -> DayStats {
        var day = DayStats()
        day.wordsAccepted = words
        return day
    }
}

/// Mutable clock for driving a store through time.
final class StatsTestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor
final class StatsStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatsStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore(
        clock: StatsTestClock,
        fileURL: URL? = nil,
        center: NotificationCenter = NotificationCenter(),
        saveDelay: Duration = .seconds(60)
    ) -> StatsStore {
        StatsStore(
            fileURL: fileURL,
            calendar: StatsFixtures.calendar,
            now: { clock.now },
            notificationCenter: center,
            saveDelay: saveDelay
        )
    }

    func testRecordsCountsForToday() {
        let clock = StatsTestClock(StatsFixtures.date(2026, 12, 14, hour: 15, minute: 30))
        let store = makeStore(clock: clock)

        store.recordSuggestionShown(words: 4, app: "Mail")
        store.recordAccepted(words: 1, keystrokesSaved: 5, app: "Mail")
        // A second Tab on the same suggestion adds words but is still one accepted suggestion.
        store.recordAccepted(words: 2, keystrokesSaved: 9, app: "Mail")
        store.recordSuggestionShown(words: 3, app: "Slack")
        store.recordSuggestionShown(words: 3, app: "Slack")
        store.recordAccepted(words: 1, keystrokesSaved: 4, app: "Slack")
        store.recordTypedWords(10, app: "Mail")
        store.recordTypedWords(0, app: "Mail")
        store.recordTypoOffered(app: "Mail")
        store.recordTypoOffered(app: "Mail")
        store.recordTypoAccepted(app: "Mail")

        let day = store.today
        XCTAssertEqual(day.suggestionsShown, 3)
        XCTAssertEqual(day.suggestionsAccepted, 2)
        XCTAssertEqual(day.wordsAccepted, 4)
        XCTAssertEqual(day.keystrokesSaved, 18)
        XCTAssertEqual(day.wordsTyped, 10)
        XCTAssertEqual(day.typosOffered, 2)
        XCTAssertEqual(day.typosAccepted, 1)
        XCTAssertEqual(day.hourlyWordsAccepted[15], 4)
        XCTAssertEqual(day.hourlyWordsAccepted.reduce(0, +), 4)
        XCTAssertEqual(day.wordsAcceptedByApp, ["Mail": 3, "Slack": 1])
        XCTAssertEqual(store.wordsAcceptedToday, 4)
        XCTAssertEqual(Array(store.days.keys), [StatsFixtures.key(2026, 12, 14)])
    }

    func testMidnightRolloverStartsANewDay() {
        let center = NotificationCenter()
        let clock = StatsTestClock(StatsFixtures.date(2026, 12, 14, hour: 23, minute: 59))
        let store = makeStore(clock: clock, center: center)
        store.recordAccepted(words: 3, keystrokesSaved: 12, app: "Notes")
        XCTAssertEqual(store.wordsAcceptedToday, 3)

        clock.now = StatsFixtures.date(2026, 12, 15, hour: 0, minute: 1)
        center.post(name: .NSCalendarDayChanged, object: nil)

        XCTAssertEqual(store.todayKey, StatsFixtures.key(2026, 12, 15))
        XCTAssertEqual(store.wordsAcceptedToday, 0)
        XCTAssertEqual(store.summary(for: .sevenDays).wordsAcceptedToday, 0)
        XCTAssertEqual(store.summary(for: .sevenDays).currentStreak, 1, "Yesterday still carries the streak")

        store.recordAccepted(words: 2, keystrokesSaved: 8, app: "Notes")
        XCTAssertEqual(store.wordsAcceptedToday, 2)
        XCTAssertEqual(store.days[StatsFixtures.key(2026, 12, 14)]?.wordsAccepted, 3)
        XCTAssertEqual(store.days[StatsFixtures.key(2026, 12, 15)]?.hourlyWordsAccepted[0], 2)
    }

    func testRecordingAfterMidnightRollsOverWithoutNotification() {
        let clock = StatsTestClock(StatsFixtures.date(2026, 12, 14, hour: 23))
        let store = makeStore(clock: clock)
        store.recordAccepted(words: 5, keystrokesSaved: 20, app: "Notes")

        clock.now = StatsFixtures.date(2026, 12, 15, hour: 9)
        store.recordTypedWords(4, app: "Notes")

        XCTAssertEqual(store.todayKey, StatsFixtures.key(2026, 12, 15))
        XCTAssertEqual(store.wordsAcceptedToday, 0)
    }

    func testPersistenceRoundTrip() throws {
        let url = directory.appendingPathComponent("stats.json")
        let clock = StatsTestClock(StatsFixtures.date(2026, 12, 14, hour: 10))
        let first = makeStore(clock: clock, fileURL: url)
        first.recordSuggestionShown(words: 3, app: "Mail")
        first.recordAccepted(words: 3, keystrokesSaved: 14, app: "Mail")
        first.recordTypoOffered(app: "Mail")
        clock.now = StatsFixtures.date(2026, 12, 15, hour: 8)
        first.recordTypedWords(7, app: "Mail")
        first.flush()

        let second = makeStore(clock: clock, fileURL: url)
        XCTAssertEqual(second.days, first.days)
        XCTAssertEqual(second.days.count, 2)
        XCTAssertEqual(second.days[StatsFixtures.key(2026, 12, 14)]?.wordsAcceptedByApp, ["Mail": 3])
    }

    func testSaveIsDebounced() async throws {
        let url = directory.appendingPathComponent("stats.json")
        let clock = StatsTestClock(StatsFixtures.date(2026, 12, 14))
        let store = makeStore(clock: clock, fileURL: url, saveDelay: .milliseconds(50))

        store.recordAccepted(words: 1, keystrokesSaved: 3, app: "Mail")
        store.recordAccepted(words: 1, keystrokesSaved: 3, app: "Mail")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Nothing is written right away")

        for _ in 0..<40 where !FileManager.default.fileExists(atPath: url.path) {
            try await Task.sleep(for: .milliseconds(25))
        }
        let reloaded = makeStore(clock: clock, fileURL: url)
        XCTAssertEqual(reloaded.wordsAcceptedToday, 2)
    }

    func testUnreadableFileIsSetAsideNotOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("stats.json")
        try Data("not json".utf8).write(to: url)

        let store = makeStore(clock: StatsTestClock(StatsFixtures.date(2026, 12, 14)), fileURL: url)

        XCTAssertTrue(store.days.isEmpty)
        let backup = directory.appendingPathComponent("stats.unreadable.json")
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "not json")
    }

    func testDecodingFillsMissingFields() throws {
        let json = #"{"wordsAccepted": 3, "hourlyWordsAccepted": [1, 2]}"#
        let day = try JSONDecoder().decode(DayStats.self, from: Data(json.utf8))
        XCTAssertEqual(day.wordsAccepted, 3)
        XCTAssertEqual(day.suggestionsShown, 0)
        XCTAssertEqual(day.hourlyWordsAccepted.count, 24)
        XCTAssertEqual(Array(day.hourlyWordsAccepted.prefix(3)), [1, 2, 0])
        XCTAssertEqual(day.wordsAcceptedByApp, [:])
    }

    func testDayKeysRoundTrip() {
        let date = StatsFixtures.date(2026, 3, 9, hour: 0, minute: 30)
        let key = StatsDay.key(for: date, calendar: StatsFixtures.calendar)
        XCTAssertEqual(key, "2026-03-09")
        XCTAssertEqual(StatsDay.date(forKey: key, calendar: StatsFixtures.calendar), StatsFixtures.calendar.startOfDay(for: date))
        XCTAssertNil(StatsDay.date(forKey: "garbage", calendar: StatsFixtures.calendar))
    }
}
