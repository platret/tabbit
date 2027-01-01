import XCTest
@testable import Tabbit

final class InferencePromptBuilderTests: XCTestCase {
    private func request(
        _ prefix: String, suffix: String = "", context: String? = nil, vocabulary: [String] = [], phrases: [String] = [],
        app: String = "Mail"
    ) -> CompletionRequest {
        CompletionRequest(prefix: prefix, suffix: suffix, context: context, vocabulary: vocabulary, phrases: phrases,
                          maxWords: 6, appName: app, writerName: "")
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

    func testOwnFactsNeverReachThePrompt() {
        let facts = ["alex.muster@example.com", "+41 79 123 45 67", "alexmuster.ch", "Bahnhofstrasse 12", "8001",
                     "Zürich", "Muster Design"]
        var withFacts = request("Hi Sam, you can reach me at ", context: "Window: Re: Launch plan", vocabulary: ["Tabbit"])
        withFacts.writerName = "Alex Muster"
        withFacts.ownFacts = facts
        var without = withFacts
        without.ownFacts = []

        let builder = PromptBuilder()
        let prompt = builder.completionPrompt(for: withFacts)
        let header = builder.header(for: withFacts)
        for fact in facts {
            XCTAssertFalse(prompt.text.contains(fact), fact)
            XCTAssertFalse(header.contains(fact), fact)
        }
        XCTAssertEqual(prompt, builder.completionPrompt(for: without), "the same bytes, so the prompt cache stays warm")
        XCTAssertEqual(header, builder.header(for: without))
    }

    // MARK: Phrases and vocabulary

    func testPhrasesAreNotNamedInThePrompt() {
        let header = PromptBuilder().header(for: request("Hello", phrases: ["Thanks for the quick reply.", "Sounds good to me"]))
        XCTAssertFalse(header.contains("Phrases"))
        XCTAssertFalse(header.contains("quick reply"))
        XCTAssertEqual(header, PromptBuilder().header(for: request("Hello")), "phrases are matched without the model")
    }

    func testVocabularyIsTheNewestTermsPlusThoseInTheContext() {
        let learned = (0..<50).map { "Term\($0)" }
        let header = PromptBuilder().header(for: request("x", context: "Window: Notes about term3 and TERM5", vocabulary: learned))
        let expected = ["Term3", "Term5"] + (26..<50).map { "Term\($0)" }
        XCTAssertTrue(header.contains("Names and terms the writer uses: " + expected.joined(separator: ", ") + "."), header)
        XCTAssertFalse(header.contains("Term0,"), "not the oldest ones")
    }

    func testVocabularyStaysTheSameWhileTyping() {
        let learned = (0..<30).map { "Term\($0)" }
        let builder = PromptBuilder()
        XCTAssertEqual(builder.header(for: request("Hi Sam", context: "Window: term4", vocabulary: learned)),
                       builder.header(for: request("Hi Sam, about Term4 and", context: "Window: term4", vocabulary: learned)))
    }

    // MARK: Context

    func testContextKeepsLineBreaksAndDropsTheAppLine() {
        let context = "App: Mail\nWindow: Re: Launch plan\nVisible text:\nSam wrote:\nCan we ship on the 12th?"
        let header = PromptBuilder().header(for: request("Hi Sam", context: context))
        XCTAssertTrue(header.contains("Context: Window: Re: Launch plan\nVisible text:\nSam wrote:\nCan we ship on the 12th?\n"), header)
        XCTAssertFalse(header.contains("App: Mail"), "the first line already names the app")
    }

    func testContextKeepsTheLinesNearestTheField() {
        var builder = PromptBuilder()
        builder.maxContextCharacters = 60
        builder.maxContextLines = 4
        let visible = (1...8).map { "line number \($0)" }.joined(separator: "\n")
        let lines = builder.contextLines("Window: Inbox\nVisible text:\n" + visible, appName: "Mail", typed: "")
        XCTAssertEqual(lines, ["Window: Inbox", "Visible text:", "line number 7", "line number 8"])
    }

    func testAContextLineThatRepeatsTheTypedTextIsDropped() {
        let typed = "Hi Anna, thanks for sending the numbers over so quickly. I had a look and"
        let context = "Window: Re: numbers\nVisible text:\nHi Anna, thanks for sending the numbers over so quickly.\nAnna wrote: here they are"
        let lines = PromptBuilder().contextLines(context, appName: "Mail", typed: typed[...])
        XCTAssertEqual(lines, ["Window: Re: numbers", "Visible text:", "Anna wrote: here they are"],
                       "the draft on screen is not context: the model would copy it")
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
        XCTAssertTrue(header.contains("Context: alpha beta gamma…\n"), header)
    }

    // MARK: Token healing

    func testTrailingSpaceIsHealed() {
        let prompt = PromptBuilder().completionPrompt(for: request("Thanks, I will "))
        XCTAssertTrue(prompt.text.hasSuffix("Thanks, I will"))
        XCTAssertEqual(prompt.healing, " ")
    }

    func testANoBreakSpaceTypedLastCountsAsASpace() {
        XCTAssertEqual(TextRules.plainLastSpace("Bonjour\u{00A0}! Vielen Dank für deine\u{00A0}"), "Bonjour\u{00A0}! Vielen Dank für deine ")
        XCTAssertEqual(TextRules.plainLastSpace("Vielen Dank"), "Vielen Dank")
        XCTAssertEqual(TextRules.plainLastSpace(""), "")
        let typed = TextRules.plainLastSpace("I saw teh\u{00A0}")
        XCTAssertEqual(PromptBuilder().completionPrompt(for: request(typed)).healing, " ")
        XCTAssertNotNil(TypoTrigger.candidate(prefix: typed, suffix: ""))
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

    /// More of a long text only for the models it was measured with, and never more than Tabbit reads from the field.
    func testOnlyMeasuredModelsReadFurtherBack() {
        for entry in ModelCatalog.entries {
            let expected = ["gemma-4-e2b-base", "gemma-4-e2b"].contains(entry.id) ? 3700 : 1500
            XCTAssertEqual(PromptBuilder.forDownloadedModel(id: entry.id).maxPrefixCharacters, expected, entry.id)
            XCTAssertLessThanOrEqual(expected, TextWindow.defaultMaxBefore)
        }
    }

    func testOtherScriptsKeepTheShorterWindow() {
        let builder = PromptBuilder.forDownloadedModel(id: "gemma-4-e2b-base")
        let german = builder.completionPrompt(for: request(String(repeating: "Die Brücke über den Fluss wird größer. ", count: 100)))
        XCTAssertGreaterThanOrEqual(german.typedText.count, 3_600)
        let japanese = builder.completionPrompt(for: request(String(repeating: "会議は木曜日の午後に変わりました。 ", count: 220)))
        XCTAssertLessThan(japanese.typedText.count, 1_500 + 256)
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
