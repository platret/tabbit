import XCTest
@testable import Tabbit

final class InferenceContinuationFilterTests: XCTestCase {
    /// Feeds pieces until the filter stops, then flushes. Returns the suggestion and whether it stopped by itself.
    private func run(_ pieces: [String], maxWords: Int = 6, suffix: String = "") -> (text: String, stoppedEarly: Bool) {
        var filter = ContinuationFilter(maxWords: maxWords, suffix: suffix)
        var text = ""
        for piece in pieces {
            let output = filter.feed(piece)
            text += output.text
            if output.isFinished { return (text, true) }
        }
        text += filter.finish().text
        return (text, false)
    }

    func testStopsAtWordLimitWithoutTrailingSpace() {
        let result = run([" look", " into", " this", " and", " get", " back", " to", " you"], maxWords: 6)
        XCTAssertEqual(result.text, " look into this and get back")
        XCTAssertTrue(result.stoppedEarly)
    }

    func testCompletingAPartialWordCountsAsAWord() {
        let result = run(["ve", " the", " meeting"], maxWords: 2)
        XCTAssertEqual(result.text, "ve the")
    }

    func testStopsAtNewline() {
        let result = run([" Best", " regards", ",\n", "Alex"])
        XCTAssertEqual(result.text, " Best regards,")
        XCTAssertTrue(result.stoppedEarly)
    }

    func testLeadingNewlineGivesNoSuggestion() {
        XCTAssertEqual(run(["\n", "Hello"]).text, "")
    }

    func testStopsAfterSentenceEnd() {
        let result = run([" Thursday", "?", " Let", " me"])
        XCTAssertEqual(result.text, " Thursday?")
        XCTAssertTrue(result.stoppedEarly)
    }

    func testFinalPeriodIsHeldUntilTheNextPiece() {
        var filter = ContinuationFilter(maxWords: 6)
        XCTAssertEqual(filter.feed(" version 3").text, " version 3")
        let afterPeriod = filter.feed(".")
        XCTAssertEqual(afterPeriod.text, "")
        XCTAssertFalse(afterPeriod.isFinished)
        XCTAssertEqual(filter.feed("5 is out").text, ".5 is out")
    }

    func testPeriodAtTheEndOfGenerationIsKept() {
        XCTAssertEqual(run([" out", " of", " town", "."]).text, " out of town.")
    }

    func testPunctuationBeforeAnyWordDoesNotStop() {
        let result = run(["...", " and", " then"], maxWords: 6)
        XCTAssertEqual(result.text, "... and then")
    }

    func testDoesNotRepeatTheSuffix() {
        let result = run([" meeting", " to", " Friday", " afternoon"], suffix: "to Friday?")
        XCTAssertEqual(result.text, " meeting")
        XCTAssertTrue(result.stoppedEarly)
    }

    func testSuffixPrefixIsHeldThenReleasedWhenItDiverges() {
        var filter = ContinuationFilter(maxWords: 6, suffix: "to Friday")
        XCTAssertEqual(filter.feed(" meeting").text, " meeting")
        XCTAssertEqual(filter.feed(" to").text, "", "Could be the start of the suffix")
        XCTAssertEqual(filter.feed(" discuss").text, " to discuss")
    }

    func testTrailingWhitespaceIsNeverShown() {
        var filter = ContinuationFilter(maxWords: 6)
        XCTAssertEqual(filter.feed(" hello").text, " hello")
        XCTAssertEqual(filter.feed(" ").text, "")
        XCTAssertEqual(filter.finish().text, "")
    }

    func testFeedingAfterFinishDoesNothing() {
        var filter = ContinuationFilter(maxWords: 1)
        _ = filter.feed(" one two")
        XCTAssertTrue(filter.isFinished)
        XCTAssertEqual(filter.feed(" three"), ContinuationFilter.Output(text: "", isFinished: true))
        XCTAssertEqual(filter.emittedText, " one")
    }
}
