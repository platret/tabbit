import Foundation
import Observation
import os

/// Local statistics: daily counts only, never text.
/// Kept in memory, saved as JSON a moment after each change (and on `flush()`).
@MainActor
@Observable
final class StatsStore: StatsRecording {
    static let shared = StatsStore(fileURL: defaultFileURL)

    static var defaultFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(Brand.name, isDirectory: true).appendingPathComponent("stats.json")
    }

    /// Words accepted today (menu bar, sidebar header).
    private(set) var wordsAcceptedToday: Int = 0
    /// Counts per local calendar day, keyed "yyyy-MM-dd".
    private(set) var days: [String: DayStats]
    /// Key of the current day. Changes at midnight so views showing "today" refresh.
    private(set) var todayKey: String

    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private let notificationCenter: NotificationCenter
    @ObservationIgnored nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var hasUnsavedChanges = false
    /// A suggestion was shown and nothing of it has been accepted yet. Accepting a suggestion
    /// word by word calls `recordAccepted` several times; it still counts as one accepted suggestion.
    @ObservationIgnored private var shownSuggestionIsPending = false

    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Stats")

    /// - Parameters:
    ///   - fileURL: Where to persist. nil keeps everything in memory.
    ///   - now: Clock, injectable for tests.
    ///   - notificationCenter: Source of day-change notifications.
    init(
        fileURL: URL?,
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping () -> Date = Date.init,
        notificationCenter: NotificationCenter = .default,
        saveDelay: Duration = .seconds(2)
    ) {
        self.fileURL = fileURL
        self.calendar = calendar
        self.now = now
        self.notificationCenter = notificationCenter
        self.saveDelay = saveDelay
        days = [:]
        todayKey = StatsDay.key(for: now(), calendar: calendar)
        if let fileURL {
            days = load(from: fileURL)
        }
        refreshToday()
        observeDayChanges()
    }

    deinit {
        for observer in observers { notificationCenter.removeObserver(observer) }
    }

    // MARK: - StatsRecording

    func recordSuggestionShown(words: Int, app: String) {
        shownSuggestionIsPending = true
        updateToday { day, _ in day.suggestionsShown += 1 }
    }

    func recordAccepted(words: Int, keystrokesSaved: Int, app: String) {
        let words = max(0, words)
        let countsAsSuggestion = shownSuggestionIsPending
        shownSuggestionIsPending = false
        updateToday { day, hour in
            day.wordsAccepted += words
            day.keystrokesSaved += max(0, keystrokesSaved)
            day.hourlyWordsAccepted[hour] += words
            if !app.isEmpty, words > 0 {
                day.wordsAcceptedByApp[app, default: 0] += words
            }
            if countsAsSuggestion {
                day.suggestionsAccepted += 1
            }
        }
    }

    func recordTypedWords(_ count: Int, app: String) {
        guard count > 0 else { return }
        updateToday { day, _ in day.wordsTyped += count }
    }

    func recordTypoOffered(app: String) {
        updateToday { day, _ in day.typosOffered += 1 }
    }

    func recordTypoAccepted(app: String) {
        updateToday { day, _ in day.typosAccepted += 1 }
    }

    // MARK: - StatsUndoRecording

    func recordAcceptUndone(words: Int, keystrokesSaved: Int, app: String) {
        let words = max(0, words)
        updateToday { day, hour in
            day.wordsAccepted = max(0, day.wordsAccepted - words)
            day.keystrokesSaved = max(0, day.keystrokesSaved - max(0, keystrokesSaved))
            day.hourlyWordsAccepted[hour] = max(0, day.hourlyWordsAccepted[hour] - words)
            if !app.isEmpty, let count = day.wordsAcceptedByApp[app] {
                day.wordsAcceptedByApp[app] = count > words ? count - words : nil
            }
        }
    }

    func recordTypoUndone(app: String) {
        updateToday { day, _ in day.typosAccepted = max(0, day.typosAccepted - 1) }
    }

    // MARK: - Reading

    var today: DayStats { days[todayKey] ?? DayStats() }

    func summary(for range: StatsRange) -> StatsSummary {
        StatsSummary(days: days, range: range, today: dayStart(todayKey), calendar: calendar)
    }

    func activityHeatmap() -> ActivityHeatmap {
        ActivityHeatmap(days: days, today: dayStart(todayKey), calendar: calendar)
    }

    // MARK: - Day changes

    /// Moves "today" forward when the calendar day has changed (midnight, clock or time zone change).
    func refreshToday() {
        let key = StatsDay.key(for: now(), calendar: calendar)
        if key != todayKey { todayKey = key }
        let words = days[key]?.wordsAccepted ?? 0
        if words != wordsAcceptedToday { wordsAcceptedToday = words }
    }

    private func observeDayChanges() {
        let names: [Notification.Name] = [.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange]
        observers = names.map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshToday() }
            }
        }
    }

    private func dayStart(_ key: String) -> Date {
        StatsDay.date(forKey: key, calendar: calendar) ?? calendar.startOfDay(for: now())
    }

    private func updateToday(_ change: (inout DayStats, _ hour: Int) -> Void) {
        let date = now()
        let key = StatsDay.key(for: date, calendar: calendar)
        var day = days[key] ?? DayStats()
        change(&day, calendar.component(.hour, from: date))
        days[key] = day
        refreshToday()
        scheduleSave()
    }

    // MARK: - Persistence

    private struct StatsFile: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var days: [String: DayStats]
    }

    /// Writes pending changes now. Call before quitting.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard hasUnsavedChanges, let fileURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(StatsFile(days: days)).write(to: fileURL, options: .atomic)
            hasUnsavedChanges = false
        } catch {
            logger.error("Saving statistics failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func scheduleSave() {
        hasUnsavedChanges = true
        guard fileURL != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    private func load(from url: URL) -> [String: DayStats] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        do {
            return try JSONDecoder().decode(StatsFile.self, from: Data(contentsOf: url)).days
        } catch {
            // Keep the unreadable file for inspection instead of overwriting it on the next save.
            logger.error("Statistics file unreadable, starting fresh: \(error.localizedDescription, privacy: .public)")
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
            return [:]
        }
    }
}

#if DEBUG
extension StatsStore {
    /// An in-memory store filled with plausible numbers, for previews.
    static func sample(now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> StatsStore {
        let store = StatsStore(fileURL: nil, calendar: calendar, now: { now })
        store.days = StatsSampleData.days(endingOn: now, calendar: calendar)
        store.refreshToday()
        return store
    }
}

private enum StatsSampleData {
    static func days(endingOn end: Date, calendar: Calendar) -> [String: DayStats] {
        let apps = ["Mail", "Slack", "Notes", "Safari", "Messages"]
        var generator = SplitMix64(seed: 7)
        var result: [String: DayStats] = [:]
        for offset in 0..<150 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: end),
                  offset < 3 || generator.next(below: 10) < 7 else { continue }
            var day = DayStats()
            for _ in 0..<generator.next(below: 40) {
                let words = 1 + generator.next(below: 5)
                day.suggestionsShown += 2 + generator.next(below: 3)
                day.suggestionsAccepted += 1
                day.wordsAccepted += words
                day.keystrokesSaved += words * 5
                day.hourlyWordsAccepted[8 + generator.next(below: 11)] += words
                day.wordsAcceptedByApp[apps[generator.next(below: apps.count)], default: 0] += words
            }
            day.wordsTyped = day.wordsAccepted * (2 + generator.next(below: 4))
            day.typosOffered = generator.next(below: 6)
            day.typosAccepted = day.typosOffered > 0 ? generator.next(below: day.typosOffered + 1) : 0
            result[StatsDay.key(for: date, calendar: calendar)] = day
        }
        return result
    }
}

/// Deterministic random numbers, so previews look the same on every render.
private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next(below bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Int(z % UInt64(bound))
    }
}
#endif

extension StatsStore: StatsUndoRecording {}
