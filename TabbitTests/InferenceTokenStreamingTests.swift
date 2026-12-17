import XCTest
@testable import Tabbit

final class InferenceTokenStreamingTests: XCTestCase {
    // MARK: UTF-8

    func testMultiByteCharactersSplitAcrossPiecesAreBuffered() {
        var decoder = UTF8StreamDecoder()
        let bytes = Array("Grüße 👋".utf8)
        var text = ""
        for byte in bytes {
            text += decoder.decode([byte])
        }
        XCTAssertEqual(text, "Grüße 👋")
    }

    func testIncompleteSequenceWaitsForTheRest() {
        var decoder = UTF8StreamDecoder()
        let emoji = Array("😀".utf8)
        XCTAssertEqual(decoder.decode(emoji.prefix(2)), "")
        XCTAssertEqual(decoder.decode(emoji.suffix(2) + Array(" ok".utf8)), "😀 ok")
    }

    func testCompletePrefixLength() {
        XCTAssertEqual(UTF8StreamDecoder.completePrefixLength(of: Array("abc".utf8)), 3)
        XCTAssertEqual(UTF8StreamDecoder.completePrefixLength(of: [0x61, 0xC3]), 1)
        XCTAssertEqual(UTF8StreamDecoder.completePrefixLength(of: [0x61, 0xE2, 0x82]), 1)
        XCTAssertEqual(UTF8StreamDecoder.completePrefixLength(of: [0xE2, 0x82, 0xAC]), 3)
        XCTAssertEqual(UTF8StreamDecoder.completePrefixLength(of: []), 0)
    }

    // MARK: Token healing

    private func allows(_ constraint: HealingConstraint, _ piece: String) -> Bool {
        Array(piece.utf8).withUnsafeBufferPointer { constraint.allows($0) }
    }

    func testHealingAllowsPiecesThatAgreeWithTheRemainingText() {
        let constraint = HealingConstraint(" mo")
        XCTAssertTrue(allows(constraint, " move"))
        XCTAssertTrue(allows(constraint, " m"))
        XCTAssertTrue(allows(constraint, " mo"))
        XCTAssertFalse(allows(constraint, " ma"))
        XCTAssertFalse(allows(constraint, "move"))
        XCTAssertFalse(allows(constraint, ""))
    }

    func testHealingIsSatisfiedOnceTheTextIsReproduced() {
        var constraint = HealingConstraint(" mo")
        constraint.consume(Array(" m".utf8))
        XCTAssertFalse(constraint.isSatisfied)
        XCTAssertTrue(allows(constraint, "ove"))
        constraint.consume(Array("ove".utf8))
        XCTAssertTrue(constraint.isSatisfied)
    }

    // MARK: KV cache

    func testReusableCountIsTheCommonPrefix() {
        XCTAssertEqual(TokenWindow.reusableCount(cached: [1, 2, 3, 4], new: [1, 2, 3, 9, 10]), 3)
        XCTAssertEqual(TokenWindow.reusableCount(cached: [], new: [1, 2]), 0)
        XCTAssertEqual(TokenWindow.reusableCount(cached: [5, 6], new: [1, 2]), 0)
    }

    func testReusableCountLeavesTheLastTokenToDecode() {
        XCTAssertEqual(TokenWindow.reusableCount(cached: [1, 2, 3], new: [1, 2, 3]), 2)
        XCTAssertEqual(TokenWindow.reusableCount(cached: [1, 2, 3, 4, 5], new: [1, 2, 3]), 2)
        XCTAssertEqual(TokenWindow.reusableCount(cached: [1], new: [1]), 0)
    }

    func testFitKeepsTheFirstAndTheMostRecentTokens() {
        XCTAssertEqual(TokenWindow.fit([1, 2, 3, 4, 5, 6], limit: 4, keepingFirst: 1), [1, 4, 5, 6])
        XCTAssertEqual(TokenWindow.fit([1, 2, 3], limit: 4, keepingFirst: 1), [1, 2, 3])
    }

    // MARK: Chat formats

    func testGemma4ChatFormat() {
        let prompt = ChatFormat.format(template: "{{ '<|turn>user' }}", system: "Be brief.", user: " Hi ")
        XCTAssertEqual(prompt, "<|turn>system\nBe brief.<turn|>\n<|turn>user\nHi<turn|>\n<|turn>model\n")
    }

    func testGemma4ChatFormatWithoutSystem() {
        let prompt = ChatFormat.format(template: "<|turn>", system: "", user: "Hi")
        XCTAssertEqual(prompt, "<|turn>user\nHi<turn|>\n<|turn>model\n")
    }

    func testUnknownTemplateHasNoFallback() {
        XCTAssertNil(ChatFormat.format(template: "{{ messages }}", system: "", user: "Hi"))
    }

    // MARK: Chat replies

    private func joined(_ typed: String, _ reply: String) -> String? {
        ReplyJoiner(typed: typed).continuation(from: reply)
    }

    func testReplyThatCompletesTheLastWordKeepsTheMissingLetters() {
        XCTAssertEqual(joined("see you next wee", "week, then"), "k, then")
        XCTAssertEqual(joined("Thanks, I will", "willing to help"), "ing to help")
    }

    func testReplyWithNewWordsGetsASpaceWhenNeeded() {
        XCTAssertEqual(joined("Thanks, I will", "look into it"), " look into it")
        XCTAssertEqual(joined("Thanks, I will ", " be there"), "be there")
        XCTAssertEqual(joined("Hello,", "how are you"), " how are you")
        XCTAssertEqual(joined("Hello", ", how are you"), ", how are you")
        XCTAssertEqual(joined("", "Dear Sam"), "Dear Sam")
    }

    func testEchoedEndOfTheTextIsRemoved() {
        XCTAssertEqual(joined("Thanks for your email, I will", "Thanks for your email, I will reply soon"), " reply soon")
        XCTAssertEqual(joined("Can we move the meeting to", "move the meeting to next week?"), " next week?")
        XCTAssertEqual(joined("Ich melde mich ", "mich bald"), "bald")
    }

    func testEchoMustEndAtAWordBoundary() {
        XCTAssertEqual(joined("Please ask Tim ", "Timothy instead"), "Timothy instead")
        XCTAssertEqual(joined("Please ask Tim ", "Tim about it"), "about it")
    }

    func testAfterAFinishedWordAnEchoMustEndWhereAWordEnds() {
        func finished(_ typed: String, _ reply: String) -> String? {
            ReplyJoiner(typed: typed, wordIsComplete: true).continuation(from: reply)
        }
        XCTAssertEqual(joined("Can we move it to", "tomorrow"), "morrow", "read as the rest of \"to\"")
        XCTAssertEqual(finished("Can we move it to", "tomorrow"), " tomorrow", "\"to\" is finished: a new word")
        XCTAssertEqual(finished("Can we move it to", "to Friday"), " Friday", "a whole echo is still removed")
        XCTAssertEqual(finished("Thanks for the meeting", ", see you"), ", see you")
    }

    func testAfterAFinishedWordAReplyThatLengthensItIsNoNewWord() {
        func finished(_ typed: String, _ reply: String) -> String? {
            ReplyJoiner(typed: typed, wordIsComplete: true, language: .english).continuation(from: reply)
        }
        XCTAssertEqual(finished("Can we move the meeting", "the meetings to Friday"), "s to Friday",
                       "the typed words repeated, the last one lengthened")
        XCTAssertEqual(finished("Can we move the meeting", "meetings for the team"), "s for the team")
        XCTAssertEqual(finished("Can we move the meeting", "meeting for the team"), " for the team", "a whole echo")
        XCTAssertEqual(finished("Can we move it to", "it tomorrow"), "morrow", "only a lone function word starts a new one")

        let typed = "Can we move the meeting"
        var request = CompletionRequest(prefix: typed, suffix: "", context: nil, vocabulary: [], maxWords: 4, appName: "",
                                        writerName: "")
        request.typedWordIsComplete = true
        func run(_ replies: [String]) -> String {
            var adapter = ChatCompletionAdapter(request: request, typedText: typed)
            var text = ""
            for cumulative in replies {
                let output = adapter.process(cumulative: cumulative)
                text += output.text
                if output.isFinished { return text }
            }
            return text + adapter.finish().text
        }
        XCTAssertEqual(run(["the", "the meet", "the meetings", "the meetings to", "the meetings to Friday"]), "",
                       "not \" the meetings\" after \"the meeting\"")
        XCTAssertEqual(run(["meet", "meeting", "meetings", "meetings for", "meetings for the team"]), "")
        XCTAssertEqual(run(["with", "with the", "with the team"]), " with the team")
    }

    func testReplyIsUndecidedWhileItCouldStillBeAnEcho() {
        XCTAssertNil(joined("Thanks for your email, I will", "Thanks for"))
        XCTAssertNil(joined("Thanks, I will", ""))
        XCTAssertNil(joined("Thanks, I will", "wil"))
    }

    func testChatAdapterAppliesTheStopRules() {
        let request = CompletionRequest(prefix: "Can we move the mee", suffix: "", context: nil, vocabulary: [], maxWords: 3, appName: "", writerName: "")
        func run(_ replies: [String]) -> String {
            var adapter = ChatCompletionAdapter(request: request, typedText: request.prefix)
            var text = ""
            for cumulative in replies {
                let output = adapter.process(cumulative: cumulative)
                text += output.text
                if output.isFinished { break }
            }
            return text
        }
        XCTAssertEqual(run(["mee", "meeting", "meeting to", "meeting to tomorrow", "meeting to tomorrow at noon"]), "ting to tomorrow")
        // The same content rules as every backend: a weekday the writer never typed is made up, and "to" would dangle.
        XCTAssertEqual(run(["mee", "meeting", "meeting to", "meeting to Friday", "meeting to Friday at noon"]), "ting")
    }

    func testChatRepliesThatReadTheInstructionsBackAreNotShown() {
        func run(_ prefix: String, _ replies: [String]) -> String {
            let request = CompletionRequest(prefix: prefix, suffix: "", context: nil, vocabulary: [], maxWords: 3, appName: "", writerName: "")
            var adapter = ChatCompletionAdapter(request: request, typedText: request.prefix)
            var text = ""
            for cumulative in replies {
                let output = adapter.process(cumulative: cumulative)
                text += output.text
                if output.isFinished { return text }
            }
            return text + adapter.finish().text
        }
        XCTAssertEqual(run("The fix should take ", ["at", "at most", "at most 3", "at most 3 words"]), "")
        XCTAssertEqual(run("Please write it in the ", ["same", "same language", "same language and tone"]), "")
        XCTAssertEqual(run("Thanks, I will send ", ["the", "the report", "the report today", "the report today."]), "the report today.")
        XCTAssertEqual(run("Thanks, I will send ", ["the", "the report", "the report at", "the report at most"]), "the report",
                       "cut where the echo starts")
        XCTAssertEqual(run("Please do ", ["the", "the same", "the same thing"]), "the same thing", "only began like one")
        XCTAssertNil(InstructionEcho(typed: "We can take at most two, at").cut(in: " at most two"), "the writer's own words")
    }
}
