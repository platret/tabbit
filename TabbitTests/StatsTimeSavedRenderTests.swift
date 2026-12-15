import SwiftUI
import XCTest
@testable import Tabbit

/// Writes the month share picture (empty and filled) and the Statistics card when TABBIT_TIMESAVED_RENDER names
/// a folder, so the design can be looked at. Skipped otherwise.
@MainActor
final class StatsTimeSavedRenderTests: XCTestCase {
    func testWritesShareCardPNGsWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_TIMESAVED_RENDER"] else {
            throw XCTSkip("set TABBIT_TIMESAVED_RENDER=/some/folder to write the share card PNG")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let december = StatsFixtures.calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let shots: [(String, MonthRecap)] = [
            ("filled", MonthRecap(monthStart: december, wordsWritten: 1_240, suggestionsAccepted: 86, daysUsed: 12,
                                  keystrokesSaved: 6_200)),
            ("big", MonthRecap(monthStart: december, wordsWritten: 128_400, suggestionsAccepted: 9_210, daysUsed: 31,
                               keystrokesSaved: 642_000)),
            ("one", MonthRecap(monthStart: december, wordsWritten: 1, suggestionsAccepted: 1, daysUsed: 1,
                               keystrokesSaved: 4)),
            ("empty", MonthRecap(monthStart: december, wordsWritten: 0, suggestionsAccepted: 0, daysUsed: 0)),
        ]
        for (name, recap) in shots {
            let model = TimeSavedCardModel(recap: recap, calendar: StatsFixtures.calendar)
            let data = try XCTUnwrap(TimeSavedShareImage.pngData(model))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertEqual(bitmap.pixelsWide, 1200, name)
            XCTAssertEqual(bitmap.pixelsHigh, 630, name)
            try data.write(to: url.appendingPathComponent("timesaved-share-\(name).png"))
            let image = try XCTUnwrap(TimeSavedShareImage.render(model))
            XCTAssertEqual(image.size, CGSize(width: 1200, height: 630), name)
        }

        let store = StatsStore.sample(now: StatsFixtures.date(2026, 12, 15), calendar: StatsFixtures.calendar)
        let empty = StatsStore(fileURL: nil, calendar: StatsFixtures.calendar, now: { StatsFixtures.date(2026, 12, 15) },
                               notificationCenter: NotificationCenter())
        for (name, store) in [("filled", store), ("empty", empty)] {
            for (suffix, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                let card = TimeSavedCard(store: store)
                    .padding(24)
                    .frame(width: 620)
                    .background(scheme == .dark ? Color(white: 0.12) : .white)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: card)
                renderer.scale = 2
                var image: CGImage?
                NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                    image = renderer.cgImage
                }
                let data = try XCTUnwrap(image.flatMap {
                    NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
                })
                try data.write(to: url.appendingPathComponent("timesaved-card-\(name)-\(suffix).png"))
            }
        }
    }
}
