import XCTest
@testable import Tabbit

/// The header lines that writing style and language add, together: tone first, then language and spelling,
/// all after the phrases and before the rest of the current line, and the same on every keystroke.
final class InferencePromptOrderTests: XCTestCase {
    private func request(prefix: String) -> CompletionRequest {
        var request = CompletionRequest(prefix: prefix, suffix: "bis morgen", context: nil, vocabulary: ["Zürich"],
                                        phrases: ["Liebe Grüsse"], maxWords: 6, appName: "Mail", writerName: "",
                                        writingStyle: .casual)
        request.language = .german
        request.swissSpelling = true
        return request
    }

    func testStyleAndLanguageLinesSitInTheirFixedOrder() {
        let lines = PromptBuilder().header(for: request(prefix: "Hallo zusammen, wir sehen uns")).components(separatedBy: "\n")
        XCTAssertEqual(lines, [
            "A person is writing the text below in Mail.",
            "Names and terms the writer uses: Zürich.",
            "Phrases the writer often uses: \"Liebe Grüsse\".",
            "Tone: casual and relaxed, like a message to a friend.",
            "Language: German. Continue in German.",
            "Use Swiss spelling: write ss, never ß.",
            "The current line continues after the cursor with: \"bis morgen\"",
            "",
            "Text:",
            "",
        ])
    }

    func testTheCombinedHeaderStaysTheSameWhileTyping() {
        let builder = PromptBuilder()
        XCTAssertEqual(builder.header(for: request(prefix: "Hallo zusammen, wir")),
                       builder.header(for: request(prefix: "Hallo zusammen, wir sehen uns morgen")))
    }
}
