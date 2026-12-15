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

    // MARK: Phrases

    func testPhrasesComeAfterTheVocabulary() {
        let header = PromptBuilder().header(for: request(
            "x", suffix: "y", vocabulary: ["Tabbit"], phrases: ["Thanks for the quick reply.", "Sounds good to me"]
        ))
        let lines = header.components(separatedBy: "\n")
        let vocabulary = lines.firstIndex { $0.hasPrefix("Names and terms") }
        let phrases = lines.firstIndex { $0.hasPrefix("Phrases the writer often uses") }
        XCTAssertEqual(lines[phrases ?? 0], "Phrases the writer often uses: \"Thanks for the quick reply.\"; \"Sounds good to me\".")
        XCTAssertEqual(phrases, vocabulary.map { $0 + 1 }, "right after the vocabulary line")
        XCTAssertTrue(lines[(phrases ?? 0) + 1].hasPrefix("The current line continues"))
    }

    func testNoPhraseLineWithoutPhrases() {
        let header = PromptBuilder().header(for: request("Hello", phrases: ["  ", "\n"]))
        XCTAssertFalse(header.contains("Phrases"))
        XCTAssertEqual(header, PromptBuilder().header(for: request("Hello")))
    }

    func testOnlyTheNewestPhrasesAreNamedInStoredOrder() {
        let phrases = (0..<12).map { "Phrase number \($0) here" }
        let header = PromptBuilder().header(for: request("x", phrases: phrases))
        let expected = phrases.suffix(8).map { "\"\($0)\"" }.joined(separator: "; ")
        XCTAssertTrue(header.contains("Phrases the writer often uses: \(expected)."))
        XCTAssertFalse(header.contains("Phrase number 3 here"))
    }

    @MainActor
    func testPhraseLineStaysTheSameWhileTyping() {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "InferencePromptBuilderTests-\(UUID().uuidString)")!)
        preferences.learnPhrases = true
        let learned = ["Thanks for the quick reply.", "Let me know if that works."]
        preferences.learnedPhrases = learned
        let store = PhraseStore(preferences: preferences)
        let builder = PromptBuilder()
        let before = builder.header(for: request("Hi Sam, thanks", phrases: store.phrases))

        // What finishing sentences does while the user writes on.
        store.observe(sentence: "Thanks for the quick reply.")
        store.observe(sentence: "See you at the meeting today.")
        store.observe(sentence: "ok")
        XCTAssertEqual(preferences.learnedPhrases, learned, "the same spelling again stores nothing new")
        let after = builder.header(for: request("Hi Sam, thanks for the qu", phrases: store.phrases))
        XCTAssertEqual(before, after, "the KV-cache-friendly header does not move")

        store.observe(sentence: "thanks for the quick reply!")
        XCTAssertEqual(store.phrases, ["thanks for the quick reply!", "Let me know if that works."],
                       "a new spelling changes the phrase in place; the order stays")
    }

    func testPhrasesAreMadeSafeForTheQuotes() {
        let header = PromptBuilder().header(for: request("x", phrases: ["She said \"hi\"\nthen   left", "sounds good to me", "Sounds good to me"]))
        XCTAssertTrue(header.contains("Phrases the writer often uses: \"She said 'hi' then left\"; \"sounds good to me\"."),
                      "one line, no straight double quotes inside, duplicates named once")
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
