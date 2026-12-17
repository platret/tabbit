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
        XCTAssertEqual(filter.feed(" version 3").text, " version", "\"3\" may still grow")
        let afterPeriod = filter.feed(".")
        XCTAssertEqual(afterPeriod.text, "")
        XCTAssertFalse(afterPeriod.isFinished)
        XCTAssertEqual(filter.feed("5 is out").text, " 3.5 is", "a decimal point, not a sentence end")
        XCTAssertEqual(filter.finish().text, " out")
    }

    func testPeriodAtTheEndOfGenerationIsKept() {
        XCTAssertEqual(run([" out", " of", " town", "."]).text, " out of town.")
    }

    func testASentenceEndBeforeAnyWordGivesNothing() {
        // "..." ends the suggestion, and punctuation alone is no suggestion.
        for pieces in [["...", " and", " then"], ["!", " See", " you", " soon."]] {
            let result = run(pieces)
            XCTAssertEqual(result.text, "")
            XCTAssertTrue(result.stoppedEarly)
        }
    }

    func testDoesNotRepeatTheSuffix() {
        let result = run([" meeting", " to", " Friday", " afternoon"], suffix: "to Friday?")
        XCTAssertEqual(result.text, " meeting")
        XCTAssertTrue(result.stoppedEarly)
    }

    func testSuffixPrefixIsHeldThenReleasedWhenItDiverges() {
        var filter = ContinuationFilter(maxWords: 6, suffix: "to Friday")
        XCTAssertEqual(filter.feed(" meeting").text, "", "Only whole words are shown")
        XCTAssertEqual(filter.feed(" to").text, " meeting", "\"to\" could be the start of the suffix")
        XCTAssertEqual(filter.feed(" discuss").text, " to")
        XCTAssertEqual(filter.finish().text, " discuss")
    }

    func testTrailingWhitespaceIsNeverShown() {
        var filter = ContinuationFilter(maxWords: 6)
        XCTAssertEqual(filter.feed(" hello").text, "")
        XCTAssertEqual(filter.feed(" ").text, " hello")
        XCTAssertEqual(filter.finish().text, "")
    }

    func testNeverShowsHalfAWord() {
        var filter = ContinuationFilter(maxWords: 6)
        XCTAssertEqual(filter.feed(" Th").text, "")
        XCTAssertEqual(filter.feed("anks").text, "")
        XCTAssertEqual(filter.feed(" for").text, " Thanks")
        XCTAssertEqual(filter.finish(), .init(text: " for", isFinished: true))
    }

    func testFeedingAfterFinishDoesNothing() {
        var filter = ContinuationFilter(maxWords: 1)
        _ = filter.feed(" one two")
        XCTAssertTrue(filter.isFinished)
        XCTAssertEqual(filter.feed(" three"), ContinuationFilter.Output(text: "", isFinished: true))
        XCTAssertEqual(filter.emittedText, " one")
    }

    // MARK: - Confidence and content (`ContinuationFilter(request:)`)

    private func request(_ prefix: String, suffix: String = "", maxWords: Int = 4, context: String? = nil,
                         language: WritingLanguage? = nil) -> CompletionRequest {
        var request = CompletionRequest(prefix: prefix, suffix: suffix, context: context, vocabulary: [], maxWords: maxWords,
                                        appName: "Mail", writerName: "Alex")
        request.language = language
        return request
    }

    private func score(_ p: Float, margin: Float? = nil) -> TokenScore {
        TokenScore(p: p, margin: margin ?? p)
    }

    /// Feeds scored pieces (llama.cpp style) until the filter stops, then ends the text.
    private func scored(_ pieces: [(String, Float)], _ request: CompletionRequest, healing: String = "",
                        endOfText: Bool = true) -> String {
        var filter = ContinuationFilter(request: request, healing: healing, scored: true)
        var text = ""
        for (piece, p) in pieces {
            let output = filter.feed(piece, score: score(p))
            text += output.text
            if output.isFinished { return text }
        }
        return text + filter.finish(endOfText: endOfText).text
    }

    /// Feeds unscored pieces (servers, Apple Intelligence).
    private func unscored(_ pieces: [String], _ request: CompletionRequest) -> String {
        var filter = ContinuationFilter(request: request)
        var text = ""
        for piece in pieces {
            let output = filter.feed(piece)
            text += output.text
            if output.isFinished { return text }
        }
        return text + filter.finish().text
    }

    func testScoredWordsAreReleasedWholeOnceTheNextOneStarts() {
        var filter = ContinuationFilter(request: request("Could you send me the "), scored: true)
        XCTAssertEqual(filter.feed("pre", score: score(0.9)).text, "")
        XCTAssertEqual(filter.feed("sentation", score: score(0.9)).text, "")
        XCTAssertEqual(filter.feed(" today", score: score(0.9)).text, "presentation")
        XCTAssertEqual(filter.finish().text, " today")
    }

    func testAnUnsureFirstWordGivesNothing() {
        let after = request("I think we should ")
        XCTAssertEqual(scored([("probably", 0.6), (" go", 0.95)], after), "", "below the 0.65 needed after a space")
        XCTAssertEqual(scored([("probably", 0.7), (" go", 0.95)], after), "probably go")
        // The start of a sentence needs more, and allows fewer words.
        let start = request("Thanks for the update. ")
        XCTAssertEqual(scored([("I", 0.9), ("'ll", 0.85), (" check", 0.95)], start), "", "0.77 is not enough to start a sentence")
        XCTAssertEqual(scored([("I", 0.95), ("'ll", 0.95), (" check", 0.95)], start), "I'll check")
    }

    func testCutsBeforeAnUnsureLaterWord() {
        let r = request("I will ")
        XCTAssertEqual(scored([("send", 0.9), (" you", 0.3), (" the", 0.9), (" file", 0.9)], r), "send")
        XCTAssertEqual(scored([("send", 0.9), (" you", 0.9), (" the", 0.9), (" file", 0.2)], r), "send you", "the cut does not end on \"the\"")
    }

    func testAClauseMarkAfterTwoWordsNeedsASureNextWord() {
        let r = request("That works for me, ")
        XCTAssertEqual(scored([("thanks", 0.95), (" again,", 0.95), (" see", 0.7), (" you", 0.95)], r), "thanks again,")
        XCTAssertEqual(scored([("thanks", 0.95), (" again,", 0.95), (" see", 0.9), (" you", 0.95)], r), "thanks again, see you")
    }

    func testHealingPiecesCountTowardsTheFirstWord() {
        let r = request("Let me know if you have any quest")
        // The forced " quest" comes back as "" with its score; together with "ions" the first word is 0.25 < 0.5.
        XCTAssertEqual(scored([("", 0.5), ("ions", 0.5), (".", 0.99)], r, healing: " quest"), "")
        XCTAssertEqual(scored([("", 0.9), ("ions", 0.9), (".", 0.99)], r, healing: " quest"), "ions.")
    }

    func testTheModelStartingANewWordAfterATypedWordIsJudgedLikeAfterASpace() {
        let r = request("I will")
        XCTAssertEqual(scored([(" send", 0.6), (" it", 0.95)], r), "", "0.6 would finish a word, but not start one")
        XCTAssertEqual(scored([("ing", 0.6)], r), "ing")
    }

    func testASentenceEndIsAlwaysTheEnd() {
        XCTAssertEqual(scored([("!", 0.99), (" See", 0.99), (" you", 0.99)], request("Thanks so much, see you tomorrow")), "")
        XCTAssertEqual(scored([("tomorrow.", 0.99), (" Bye", 0.99)], request("See you ")), "tomorrow.")
    }

    func testACutSuggestionDoesNotEndOnAFunctionWord() {
        XCTAssertEqual(scored([("send", 0.9), (" you", 0.9), (" the", 0.9), (" report", 0.9)], request("I will ", maxWords: 3)),
                       "send you", "the word limit cut after \"the\"")
        XCTAssertEqual(scored([("send", 0.9), (" you", 0.9), (" the", 0.9)], request("I will ", maxWords: 4), endOfText: true),
                       "send you the", "the model itself stopped there")
        XCTAssertEqual(scored([("the", 0.9), (" xylophone", 0.1)], request("I will play ")), "", "nothing left after trimming")
        XCTAssertEqual(unscored(["ice", " from", " Monday"], request("I'll be out of the off")), "ice", "\"from\" dangles once the weekday goes")
    }

    func testAtMostFortyEightCharacters() {
        let pieces = [("internationalization", Float(0.99)), (" standardization", 0.99), (" implementation", 0.99)]
        XCTAssertEqual(scored(pieces, request("We need ")), "internationalization standardization")
    }

    func testFewerWordsAtTheStartOfASentenceAndMidLine() {
        let words = [("we", Float(0.99)), (" can", 0.99), (" meet", 0.99), (" there", 0.99), (" today", 0.99)]
        XCTAssertEqual(scored(words, request("Sounds good. ", maxWords: 6)), "we can meet")
        XCTAssertEqual(scored(words, request("I think ", suffix: "before the launch.", maxWords: 6)), "we can")
    }

    func testWithoutScoresOnlyTheRulesApply() {
        XCTAssertEqual(unscored(["send", " you", " the", " report", " today"], request("I will ")), "send you",
                       "at most three words, and not ending on \"the\"")
        XCTAssertEqual(unscored(["I", "'ll", " check"], request("Thanks for the update. ")), "", "no guessing at a sentence start")
        XCTAssertEqual(unscored(["meet", " on", " Friday", " at", " 10"], request("Can we ")), "meet", "Friday is made up here")
        XCTAssertEqual(unscored(["[Recipient", " Name],"], request("Dear ")), "")
    }

    func testTheUsersOwnEmailGetsThrough() {
        var own = request("You can write to me at ")
        own.ownFacts = ["alex.muster@example.com", "+41 79 123 45 67"]
        XCTAssertEqual(unscored(["alex.muster@example.com."], own), "alex.muster@example.com.")
        XCTAssertNotEqual(unscored(["alex.muster@example.com."], request("You can write to me at ")),
                          "alex.muster@example.com.", "without the fact it is a made-up address")
        XCTAssertNotEqual(unscored(["bob@example.org."], own), "bob@example.org.", "someone else's still is")
    }
}

/// The fix round: unsure punctuation after a sure word, a finished typed word is no dangling word, and a sure
/// function word keeps the word after it.
extension InferenceContinuationFilterTests {
    func testASureWordIsShownWithoutTheUnsurePunctuationAfterIt() {
        let r = request("Thank you for your consid")
        XCTAssertEqual(scored([("eration", 1.0), (".", 0.48)], r), "eration", "was nothing: 1.00 × 0.48 < 0.50")
        XCTAssertEqual(scored([("eration", 1.0), (".", 0.6)], r), "eration.", "sure enough punctuation stays")
        XCTAssertEqual(scored([("eration", 0.4), (".", 0.99)], r), "", "an unsure word is still nothing")
        XCTAssertEqual(scored([("send", 0.95), (" it", 0.95), (",", 0.5), (" then", 0.99)], request("I will ")), "send it",
                       "a later word too, and the suggestion ends there")
    }

    func testAFinishedTypedWordIsNeverTrimmedAsDangling() {
        XCTAssertEqual(scored([("or", 0.9), (" your", 0.3)], request("Thank you f")), "or")
        XCTAssertEqual(scored([("on", 0.9), (" in", 0.3)], request("Let me know if you have any questi")), "on")
        XCTAssertEqual(scored([("for", 0.9), (" your", 0.3)], request("Thank you ")), "", "a new \"for\" still dangles")
    }

    func testASureFunctionWordLetsASomewhatSureWordFollow() {
        let r = request("Can we move ")
        XCTAssertEqual(scored([("the", 0.95), (" meeting", 0.6), (" to", 0.3)], r), "the meeting", "was nothing")
        XCTAssertEqual(scored([("the", 0.95), (" meeting", 0.5), (" to", 0.95)], r), "", "below 0.55 it still goes")
        XCTAssertEqual(scored([("meet", 0.95), (" him", 0.6)], request("We can ")), "meet", "only after a dangling word")
        XCTAssertEqual(scored([("the", 0.95), (" new", 0.95), (" meeting", 0.6)], r), "the new", "only for the second word")
    }
}

extension InferenceContinuationFilterTests {
    func testAWordIsShownAsSoonAsOnlyItsPunctuationIsComing() {
        var filter = ContinuationFilter(request: request("Thank you for your consid"), scored: true)
        XCTAssertEqual(filter.feed("eration", score: score(0.99)).text, "")
        XCTAssertEqual(filter.feed(".", score: score(0.9)).text, "eration", "the letters are final")
        XCTAssertEqual(filter.feed(" Best", score: score(0.9)).text, ".")
        XCTAssertTrue(filter.isFinished)

        var unsure = ContinuationFilter(request: request("Thank you for your consid"), scored: true)
        XCTAssertEqual(unsure.feed("eration", score: score(0.99)).text, "")
        XCTAssertEqual(unsure.feed(".", score: score(0.3)).text, "eration")
        XCTAssertEqual(unsure.feed(" Best", score: score(0.9)), ContinuationFilter.Output(text: "", isFinished: true))

        var number = ContinuationFilter(request: request("We grew by "), scored: true)
        XCTAssertEqual(number.feed("3", score: score(0.99)).text, "")
        XCTAssertEqual(number.feed(".", score: score(0.99)).text, "", "\"3.\" may still become \"3.5\"")
    }
}

/// The request chained after a used-up suggestion: the word before the caret is finished (`typedWordIsComplete`).
extension InferenceContinuationFilterTests {
    private func finished(_ prefix: String, suffix: String = "") -> CompletionRequest {
        var finished = request(prefix, suffix: suffix)
        finished.typedWordIsComplete = true
        return finished
    }

    func testAfterAFinishedWordTheNextWordNeedsLessThanAfterATypedOne() {
        let pieces: [(String, Float)] = [(" tomorrow", 0.82), (".", 0.99)]
        XCTAssertEqual(scored(pieces, finished("See you at the meeting")), " tomorrow.", "0.81 reaches the 0.80 needed")
        XCTAssertEqual(scored([(" tomorrow", 0.79), (".", 0.99)], finished("See you at the meeting")), "", "0.79 does not")
        // Typed by the user, the same word is healed: the forced " meeting" counts too, and a new word needs 0.90.
        XCTAssertEqual(scored([("", 0.95)] + pieces, request("See you at the meeting"), healing: " meeting"), "")
    }

    func testAWordTheTokenBudgetCutOffIsLeftOut() {
        // "Projektdok" may be half of "Projektdokumentation": accepted, it would pass for a finished word.
        XCTAssertEqual(scored([("Projekt", 0.99), ("dok", 0.99)], request("Bitte schick mir die "), endOfText: false), "")
        XCTAssertEqual(scored([(" the", 0.99), (" project", 0.99), (" docu", 0.99)], request("Please send me"), endOfText: false),
                       " the project")
        XCTAssertEqual(scored([(" the", 0.99), (" project", 0.99)], request("Please send me"), endOfText: true), " the project",
                       "the model ended the text: its last word is whole")
    }

    func testAFinishedWordIsNeverLengthened() {
        var filter = ContinuationFilter(request: finished("Thanks for the meeting"), scored: true)
        XCTAssertEqual(filter.feed("s", score: score(0.99)), ContinuationFilter.Output(text: "", isFinished: true),
                       "decided at the first letter")
        XCTAssertEqual(filter.stopReason, .notShown)
        XCTAssertEqual(scored([("-", 0.99), ("up", 0.99), (" call", 0.99)], finished("Let's set up a follow")), "")
        XCTAssertEqual(unscored(["s for", " the", " notes"], finished("Thanks for the meeting")), "", "without scores too")
        XCTAssertEqual(scored([("s", 0.99), (" for", 0.99)], request("Thanks for the meeting")), "s for",
                       "a word the user typed may go on")
    }

    func testPunctuationAndNewWordsMayFollowAFinishedWord() {
        XCTAssertEqual(scored([(",", 0.95), (" then", 0.95), (".", 0.99)], finished("See you at the meeting")), ", then.")
        XCTAssertEqual(unscored([" with", " the", " team"], finished("Can we move the meeting")), " with the team")
    }

    func testPunctuationAfterAFinishedWordKeepsItsBar() {
        // As when the chained request was taken for mid-word: the mid-word bar, now with no healing token in it.
        XCTAssertEqual(scored([(",", 0.70), (" see", 0.95), (" you", 0.95)], finished("Thanks for the meeting")), ", see you")
        XCTAssertEqual(scored([(",", 0.45), (" see", 0.95), (" you", 0.95)], finished("Thanks for the meeting")), "")
    }

    func testTheShadowPolicyLetsTheWordAfterAFinishedOneThrough() {
        XCTAssertEqual(SuggestionPolicy.Thresholds.permissive.afterCompleteWord, 0)
        var filter = ContinuationFilter(request: finished("See you at the meeting"), thresholds: .permissive, scored: true)
        let text = filter.feed(" tomorrow", score: score(0.40)).text + filter.feed(" at", score: score(0.30)).text
            + filter.finish().text
        XCTAssertEqual(text, " tomorrow at")
    }

    func testTheContentRulesSeeTheFinishedWord() {
        XCTAssertEqual(scored([(" meeting", 0.99), (" today", 0.99)], finished("Can we move the meeting")), "",
                       "a repeat of the word before")
        XCTAssertEqual(scored([(" Alex", 0.95), (".", 0.99)], finished("Hi Sam, this is")), " Alex.",
                       "the writer's name after \"this is\", as when typed with a space")
    }
}
