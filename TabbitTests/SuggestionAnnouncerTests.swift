import AppKit
import XCTest
@testable import Tabbit

@MainActor
final class SuggestionAnnouncerTests: XCTestCase {
    private var said: [String] = []
    private let window = NSWindow()

    private func makeAnnouncer(voiceOver: Bool = true) -> SuggestionAnnouncer {
        SuggestionAnnouncer(isVoiceOverOn: { voiceOver }, delay: .milliseconds(30)) { [weak self] text, _ in self?.said.append(text) }
    }

    private func wait() async throws { try await Task.sleep(for: .milliseconds(300)) }

    func testOnlyTheSuggestionThatStandsStillIsRead() async throws {
        let announcer = makeAnnouncer()
        announcer.suggestionShown("meeting tomorrow", from: window)
        announcer.suggestionShown("eeting tomorrow", from: window)
        announcer.suggestionShown("eting tomorrow", from: window)
        try await wait()
        XCTAssertEqual(said, ["eting tomorrow"])
    }

    func testDrawingTheSameSuggestionAgainDoesNotReadItTwice() async throws {
        let announcer = makeAnnouncer()
        announcer.suggestionShown("tomorrow", from: window)
        try await wait()
        announcer.suggestionShown("tomorrow", from: window)
        try await wait()
        XCTAssertEqual(said, ["tomorrow"])
    }

    func testASuggestionThatGoesAwayIsNotRead() async throws {
        let announcer = makeAnnouncer()
        announcer.suggestionShown("tomorrow", from: window)
        announcer.cancel()
        try await wait()
        XCTAssertEqual(said, [])
    }

    func testNothingIsReadWithoutVoiceOver() async throws {
        makeAnnouncer(voiceOver: false).suggestionShown("tomorrow", from: window)
        try await wait()
        XCTAssertEqual(said, [])
    }
}
