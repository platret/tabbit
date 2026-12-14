import XCTest
@testable import Tabbit

final class RewriteOutputCleanerTests: XCTestCase {
    private let original = "hey can u send the numbers"

    private func clean(_ raw: String, original: String? = nil, final isFinal: Bool = true) -> String {
        RewriteOutputCleaner.clean(raw, original: original ?? self.original, isFinal: isFinal)
    }

    func testPlainOutputOnlyLosesOuterWhitespace() {
        XCTAssertEqual(clean("  Could you send the numbers?  \n\n"), "Could you send the numbers?")
    }

    func testStripsPreambles() {
        XCTAssertEqual(clean("Here is the rewritten text:\nCould you send the numbers?"), "Could you send the numbers?")
        XCTAssertEqual(clean("Sure! Here’s a more professional version:\n\nCould you send the numbers?"), "Could you send the numbers?")
        XCTAssertEqual(clean("Revised version:\nCould you send the numbers?"), "Could you send the numbers?")
    }

    func testKeepsHeadingsThatAreNotPreambles() {
        let agenda = "Agenda:\n- budget\n- hiring"
        XCTAssertEqual(clean(agenda, original: "agenda:\n- budget\n- hiring"), agenda)
        // A preamble-like first line that the original itself had stays.
        let text = "Here is the plan:\n1. ship"
        XCTAssertEqual(clean(text, original: "Here is the plan:\n1. ship it"), text)
    }

    func testStripsSurroundingQuotes() {
        XCTAssertEqual(clean("\"Could you send the numbers?\""), "Could you send the numbers?")
        XCTAssertEqual(clean("“Could you send the numbers?”"), "Could you send the numbers?")
        XCTAssertEqual(clean("«Pourriez-vous envoyer les chiffres ?»"), "Pourriez-vous envoyer les chiffres ?")
    }

    func testKeepsQuotesThatBelongToTheText() {
        XCTAssertEqual(clean("\"Yes\" and \"no\""), "\"Yes\" and \"no\"")
        XCTAssertEqual(clean("\"Quoted\"", original: "\"quoted\""), "\"Quoted\"")
    }

    func testStripsTextTagsAndCodeFences() {
        XCTAssertEqual(clean("<text>\nCould you send the numbers?\n</text>"), "Could you send the numbers?")
        XCTAssertEqual(clean("```\nCould you send the numbers?\n```"), "Could you send the numbers?")
        let code = "```swift\nlet x = 1\n```"
        XCTAssertEqual(clean(code, original: "```swift\nlet x=1\n```"), code)
    }

    func testStripsTrailingNoteUnlessTheOriginalHadOne() {
        XCTAssertEqual(clean("Could you send the numbers?\n\nNote: I kept the tone polite."), "Could you send the numbers?")
        let withNote = "Send the numbers.\n\nNote: due Friday."
        XCTAssertEqual(clean(withNote, original: "send numbers\n\nnote: due friday"), withNote)
    }

    func testKeepsInnerFormatting() {
        let list = "Next steps:\n\n- Send the Q3 numbers\n- Book the room\n\nThanks!"
        XCTAssertEqual(clean(list, original: "next steps:\n\n- q3 numbers\n- room\n\nthx"), list)
    }

    // MARK: Streaming

    func testPartialOutputHidesWrappersThatAreStillArriving() {
        XCTAssertEqual(clean("\"Could you", final: false), "Could you")
        XCTAssertEqual(clean("<text>\nCould you send</te", final: false), "Could you send")
        XCTAssertEqual(clean("```", final: false), "")
        XCTAssertEqual(clean("Here is the rewritten text:\nCould", final: false), "Could")
    }

    func testPartialOutputNeverDropsAnUnfinishedFirstLine() {
        XCTAssertEqual(clean("Here is", final: false), "Here is")
    }

    // MARK: Whitespace

    func testRestoresTheOriginalsSurroundingWhitespace() {
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: "hello there\n", to: "Hello there."), "Hello there.\n")
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: "  hi ", to: "Hi"), "  Hi ")
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: "hi", to: "Hi"), "Hi")
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: " \n", to: "Hi"), "Hi")
    }
}
