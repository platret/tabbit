import XCTest
@testable import Tabbit

final class ContextAssemblerTests: XCTestCase {
    func testFormatsLabelledLines() {
        let context = ContextAssembler.assemble(
            appName: "Safari",
            windowTitle: "Re: Friday launch - Safari",
            pageHost: "mail.example.com",
            visibleText: VisibleText(above: ["Can you send the deck?"], below: ["Unsubscribe"])
        )

        XCTAssertEqual(context, """
            App: Safari
            Window: Re: Friday launch
            Page: mail.example.com
            Visible text:
            Unsubscribe
            Can you send the deck?
            """)
    }

    func testReturnsNilWhenThereIsNothingBeyondTheAppName() {
        XCTAssertNil(ContextAssembler.assemble(appName: "Notes", windowTitle: "Notes", pageHost: nil, visibleText: VisibleText()))
        XCTAssertNil(ContextAssembler.assemble(appName: "Notes", windowTitle: "  ", pageHost: "", visibleText: nil))
    }

    func testWindowTitleIsCleanedAndShortened() {
        XCTAssertEqual(ContextAssembler.cleanWindowTitle("Pull requests — Google Chrome", appName: "Google Chrome"), "Pull requests")
        XCTAssertEqual(ContextAssembler.cleanWindowTitle("Daily\n  standup", appName: "Zoom"), "Daily standup")
        XCTAssertNil(ContextAssembler.cleanWindowTitle("mail", appName: "Mail"))

        let long = ContextAssembler.cleanWindowTitle(String(repeating: "word ", count: 60), appName: "Pages")
        XCTAssertLessThanOrEqual(long?.count ?? .max, ContextAssembler.windowTitleLimit)
        XCTAssertTrue(long?.hasSuffix("…") ?? false)
    }

    func testStaysWithinTheCharacterLimitAndKeepsTheTextNearestTheField() throws {
        let above = (1...200).map { "Earlier message \($0) in the thread" }
        let context = ContextAssembler.assemble(
            appName: "Slack", windowTitle: "general", pageHost: nil,
            visibleText: VisibleText(above: above, below: ["Footer"])
        )

        let unwrapped = try XCTUnwrap(context)
        XCTAssertLessThanOrEqual(unwrapped.count, ContextAssembler.characterLimit)
        XCTAssertTrue(unwrapped.hasSuffix("Earlier message 200 in the thread"))
        XCTAssertTrue(unwrapped.contains("Footer\n"))
        XCTAssertFalse(unwrapped.contains("Earlier message 1 in"))
        XCTAssertTrue(unwrapped.hasPrefix("App: Slack\nWindow: general\nVisible text:\n"))
    }

    func testTheMessageBeingAnsweredReachesThePromptPastALongFooter() throws {
        let context = try XCTUnwrap(ContextAssembler.assemble(
            appName: "Safari", windowTitle: "Re: Workshop", pageHost: "mail.example.com",
            visibleText: VisibleText(above: ["Could you bring the printed handouts to the workshop?"],
                                     below: (1...14).map { "Footer link \($0)" })
        ))
        let lines = PromptBuilder().contextLines(context, appName: "Safari", typed: "")
        XCTAssertEqual(lines.last, "Could you bring the printed handouts to the workshop?")
    }

    func testFittingGivesTheTextBelowAtMostAQuarter() {
        let text = VisibleText(above: [String(repeating: "a", count: 100)], below: [String(repeating: "b", count: 100)])

        let fitted = text.fitted(to: 100)

        XCTAssertLessThanOrEqual(fitted.characterCount, 100)
        XCTAssertLessThanOrEqual(TextTrim.joinedCount(fitted.below), 25)
        XCTAssertGreaterThanOrEqual(TextTrim.joinedCount(fitted.above), 70)
    }

    func testFittingKeepsShortTextUntouched() {
        let text = VisibleText(above: ["one", "two"], below: ["three"])
        XCTAssertEqual(text.fitted(to: 100), text)
        XCTAssertEqual(text.fitted(to: 0), VisibleText())
    }

    func testTrimmingCutsAtWordBoundaries() {
        XCTAssertEqual(TextTrim.keepingEnd(of: "the quick brown fox jumps", limit: 12), "…fox jumps")
        XCTAssertEqual(TextTrim.keepingStart(of: "the quick brown fox jumps", limit: 12), "the quick…")
        XCTAssertEqual(TextTrim.keepingStart(of: "short", limit: 12), "short")
        XCTAssertEqual(TextTrim.keepingEnd(of: ["aaaa", "bbbb", "cccc"], limit: 9), ["bbbb", "cccc"])
        XCTAssertEqual(TextTrim.keepingStart(of: ["aaaa", "bbbb", "cccc"], limit: 9), ["aaaa", "bbbb"])
    }

    func testNormalizationCollapsesWhitespaceAndDropsSeparators() {
        XCTAssertEqual(TextCleanup.normalized("  Hello\n\t world\u{00A0}!\u{200B} "), "Hello world !")
        XCTAssertEqual(TextCleanup.normalized("\u{FFFC}Caption"), "Caption")
        XCTAssertNil(TextCleanup.normalized(" · "))
        XCTAssertNil(TextCleanup.normalized("\n"))
    }

    // MARK: Text under the caret's line in the same field

    func testAQuotedMailUnderTheReplyGoesLast() {
        let suffix = "\n\nOn Friday, Jonas wrote:\n> Is the printer fixed?\n>\n> Jonas"
        XCTAssertEqual(ContextAssembler.adding(textBelowCaret: suffix, to: "App: Mail\nWindow: Re: Printer"), """
            App: Mail
            Window: Re: Printer
            Visible text:
            On Friday, Jonas wrote:
            Is the printer fixed?
            Jonas
            """)
        XCTAssertEqual(ContextAssembler.adding(textBelowCaret: suffix, to: "App: Mail\nVisible text:\nInbox\nIs the printer fixed?"), """
            App: Mail
            Visible text:
            Inbox
            Is the printer fixed?
            On Friday, Jonas wrote:
            Jonas
            """, "a line that was read from the screen as well is not said twice")
    }

    func testTheRestOfTheCaretsLineIsNotAdded() {
        XCTAssertNil(ContextAssembler.adding(textBelowCaret: "", to: nil))
        XCTAssertNil(ContextAssembler.adding(textBelowCaret: " and the rest of this line", to: nil))
        XCTAssertNil(ContextAssembler.adding(textBelowCaret: "\n\n  \n---\n", to: nil), "nothing to read there")
        XCTAssertEqual(ContextAssembler.adding(textBelowCaret: " today.\nSee you there.", to: nil), "Visible text:\nSee you there.")
        XCTAssertEqual(ContextAssembler.adding(textBelowCaret: " today.", to: "App: Notes"), "App: Notes")
    }

    func testOnlyTheStartOfALongTextBelowIsAdded() throws {
        let suffix = "\n" + (1...300).map { "Paragraph \($0) of the document" }.joined(separator: "\n")
        let context = try XCTUnwrap(ContextAssembler.adding(textBelowCaret: suffix, to: nil))
        XCTAssertLessThanOrEqual(context.count, ContextAssembler.belowCaretLimit + ContextAssembler.visibleTextLabel.count + 1)
        XCTAssertTrue(context.contains("Paragraph 1 of"))
        XCTAssertFalse(context.contains("Paragraph 200 of"))
    }
}
