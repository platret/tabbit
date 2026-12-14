import XCTest
@testable import Tabbit

final class InferencePromptBuilderTests: XCTestCase {
    private func request(
        _ prefix: String, suffix: String = "", context: String? = nil, vocabulary: [String] = [], app: String = "Mail"
    ) -> CompletionRequest {
        CompletionRequest(prefix: prefix, suffix: suffix, context: context, vocabulary: vocabulary, maxWords: 6, appName: app, writerName: "")
    }

    func testHeaderComesFirstAndTextLast() {
        let prompt = PromptBuilder().completionPrompt(for: request(
            "Hi Sam, thanks for the notes.", context: "Window: Re: Launch plan", vocabulary: ["Tabbit", "KV"]
        ))
        XCTAssertTrue(prompt.text.hasPrefix("A person is writing the text below in Mail."))
        XCTAssertTrue(prompt.text.contains("Context: Window: Re: Launch plan"))
        XCTAssertTrue(prompt.text.contains("Names and terms the writer uses: Tabbit, KV."))
        XCTAssertTrue(prompt.text.hasSuffix("Text:\nHi Sam, thanks for the notes."))
        XCTAssertEqual(prompt.healing, "")
    }

    func testOptionalLinesAreOmitted() {
        let header = PromptBuilder().header(for: request("Hello", app: ""))
        XCTAssertEqual(header, "A person is writing the text below.\n\nText:\n")
    }

    func testVocabularyIsDeduplicatedCaseInsensitively() {
        let header = PromptBuilder().header(for: request("x", vocabulary: ["Alex", "alex", " ", "NASA"]))
        XCTAssertTrue(header.contains("Names and terms the writer uses: Alex, NASA."))
    }

    func testSuffixUsesOnlyTheCurrentLine() {
        let header = PromptBuilder().header(for: request("Can we move the ", suffix: " to Friday?\nBest, Alex"))
        XCTAssertTrue(header.contains("The current line continues after the cursor with: \"to Friday?\""))
        XCTAssertFalse(header.contains("Best"))
    }

    func testLongContextIsTruncatedAtAWord() {
        var builder = PromptBuilder()
        builder.maxContextCharacters = 20
        let header = builder.header(for: request("x", context: "alpha beta gamma delta epsilon"))
        XCTAssertTrue(header.contains("Context: alpha beta gamma…\n"))
    }

    // MARK: Token healing

    func testTrailingSpaceIsHealed() {
        let prompt = PromptBuilder().completionPrompt(for: request("Thanks, I will "))
        XCTAssertTrue(prompt.text.hasSuffix("Thanks, I will"))
        XCTAssertEqual(prompt.healing, " ")
    }

    func testPartialWordIsHealedWithItsLeadingSpace() {
        let prompt = PromptBuilder().completionPrompt(for: request("Can we move the mee"))
        XCTAssertTrue(prompt.text.hasSuffix("Can we move the"))
        XCTAssertEqual(prompt.healing, " mee")
    }

    func testTextEndingInPunctuationOrNewlineIsNotHealed() {
        XCTAssertEqual(PromptBuilder().completionPrompt(for: request("Hello,")).healing, "")
        XCTAssertEqual(PromptBuilder().completionPrompt(for: request("Hello\n")).healing, "")
    }

    func testVeryLongTrailingTokenIsNotHealed() {
        let url = "see https://example.com/averyveryveryverylongpathsegment"
        XCTAssertEqual(PromptBuilder().completionPrompt(for: request(url)).healing, "")
    }

    func testWordAtStartOfFieldIsHealed() {
        let prompt = PromptBuilder().completionPrompt(for: request("Hel"))
        XCTAssertTrue(prompt.text.hasSuffix("Text:\n"))
        XCTAssertEqual(prompt.healing, "Hel")
    }

    func testApostropheBelongsToTheWord() {
        XCTAssertEqual(PromptBuilder().completionPrompt(for: request("I don't")).healing, " don't")
    }

    // MARK: Stability for KV-cache reuse

    func testPromptOnlyGrowsWhileTyping() {
        let builder = PromptBuilder()
        let sentence = "Hello team, the build is green again and we can ship the release on Monday morning."
        var previous: String?
        for length in 1...sentence.count {
            let prompt = builder.completionPrompt(for: request(String(sentence.prefix(length))))
            if let previous {
                // Everything the previous prompt fed to the model is still the start of the new one.
                XCTAssertTrue(prompt.text.hasPrefix(previous), "Prompt changed before the typed text at length \(length)")
            }
            previous = prompt.text
        }
    }

    func testWindowKeepsItsStartWhileTyping() {
        let text = String(repeating: "lorem ipsum dolor sit amet ", count: 200)
        let first = PromptBuilder.visibleWindow(of: text, maxCharacters: 1500, stride: 256)
        let later = PromptBuilder.visibleWindow(of: text + "consectetur adipiscing", maxCharacters: 1500, stride: 256)
        XCTAssertEqual(first.startIndex, later.startIndex)
        XCTAssertGreaterThanOrEqual(first.count, 1500 - 40)
        XCTAssertLessThan(first.count, 1500 + 256)
    }

    func testWindowStartsAtAWord() {
        let text = String(repeating: "abcdefg ", count: 400)
        let window = PromptBuilder.visibleWindow(of: text, maxCharacters: 1500, stride: 256)
        XCTAssertTrue(window.hasPrefix("abcdefg"))
    }

    func testShortTextIsKeptWhole() {
        XCTAssertEqual(PromptBuilder.visibleWindow(of: "short", maxCharacters: 1500, stride: 256), "short")
    }

    func testPromptPartsAddUpToTheTypedText() {
        let prompt = PromptBuilder().completionPrompt(for: request("Can we move the mee"))
        XCTAssertEqual(prompt.body + prompt.healing, "Can we move the mee")
        XCTAssertEqual(prompt.text, prompt.header + prompt.body)
    }
}
