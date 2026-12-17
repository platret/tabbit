import XCTest
@testable import Tabbit

final class InferenceCaretPositionTests: XCTestCase {
    private func kind(_ prefix: String) -> CaretPosition.Kind {
        CaretPosition.classify(prefix: prefix, suffix: "").kind
    }

    func testClassifiesWhereTheCaretIs() {
        XCTAssertEqual(kind("I will"), .midWord)
        XCTAssertEqual(kind("next wee"), .midWord)
        XCTAssertEqual(kind("I will "), .afterSpace)
        XCTAssertEqual(kind("Groceries:\n- milk\n- "), .afterSpace, "a bullet is not a clause mark")
        XCTAssertEqual(kind("Hi Tom, "), .afterClause)
        XCTAssertEqual(kind("Hi Tom,"), .afterClause)
        XCTAssertEqual(kind("one thing — "), .afterClause)
        XCTAssertEqual(kind("Note: "), .afterClause)
        XCTAssertEqual(kind("Done. "), .sentenceStart)
        XCTAssertEqual(kind("Really? "), .sentenceStart)
        XCTAssertEqual(kind("Hi Tom,\n\n"), .sentenceStart, "a line start")
        XCTAssertEqual(kind(""), .sentenceStart)
    }

    func testMidLineWhenLettersFollowOnTheSameLine() {
        XCTAssertTrue(CaretPosition.classify(prefix: "Can we move the ", suffix: "to Friday?").midLine)
        XCTAssertTrue(CaretPosition.classify(prefix: "the ", suffix: " is down again").midLine)
        XCTAssertFalse(CaretPosition.classify(prefix: "Can we move the ", suffix: "?").midLine)
        XCTAssertFalse(CaretPosition.classify(prefix: "Can we move the ", suffix: "\nBest, Alex").midLine)
        XCTAssertFalse(CaretPosition.classify(prefix: "Can we move the ", suffix: "").midLine)
    }

    func testTheOnlyWordOfTheTextIsAnOpeningWord() {
        XCTAssertTrue(CaretPosition.classify(prefix: "Tha", suffix: "").openingWord)
        XCTAssertFalse(CaretPosition.classify(prefix: "Hi Sa", suffix: "").openingWord)
        XCTAssertFalse(CaretPosition.classify(prefix: "Tha", suffix: " for the notes").openingWord, "words after the caret count")
        XCTAssertFalse(CaretPosition.classify(prefix: "Hi ", suffix: "").openingWord, "not inside a word")
        let opening = SuggestionPolicy(thresholds: .default, position: CaretPosition.classify(prefix: "Tha", suffix: ""), scored: true, userCap: 4)
        XCTAssertEqual(opening.wordCap, 1, "finish the word, nothing more")
    }

    func testAFinishedWordIsNoLongerMidWord() {
        let finished = CaretPosition.classify(prefix: "Can we move the meeting", suffix: "", typedWordIsComplete: true)
        XCTAssertEqual(finished.kind, .afterCompleteWord)
        XCTAssertEqual(CaretPosition.classify(prefix: "Can we move the meeting", suffix: "").kind, .midWord, "typed: may go on")
        XCTAssertFalse(CaretPosition.classify(prefix: "Hello", suffix: "", typedWordIsComplete: true).openingWord,
                       "nothing left to finish")
        XCTAssertTrue(CaretPosition.classify(prefix: "the meeting", suffix: " on Friday", typedWordIsComplete: true).midLine)
        // Only a word is finished: after punctuation or a space the mark changes nothing.
        XCTAssertEqual(CaretPosition.classify(prefix: "Hi Tom,", suffix: "", typedWordIsComplete: true).kind, .afterClause)
        XCTAssertEqual(CaretPosition.classify(prefix: "I will ", suffix: "", typedWordIsComplete: true).kind, .afterSpace)

        let defaults = SuggestionPolicy.Thresholds.default
        XCTAssertEqual(defaults.afterCompleteWord, 0.80)
        let policy = SuggestionPolicy(thresholds: defaults, position: finished, scored: true, userCap: 4)
        XCTAssertEqual(policy.firstWordThreshold(startsNewWord: true), 0.80, "below the 0.90 for a word that may go on")
        XCTAssertEqual(policy.firstWordThreshold(startsNewWord: false), defaults.midWord,
                       "punctuation first keeps the mid-word bar it had")
        XCTAssertEqual(policy.wordCap, 4)
        let midLine = SuggestionPolicy(thresholds: defaults, position: .init(kind: .afterCompleteWord, midLine: true), scored: true, userCap: 4)
        XCTAssertEqual(midLine.firstWordThreshold(startsNewWord: false), defaults.midWord + defaults.midLineExtra, accuracy: 1e-6)
    }

    func testPolicyCapsAndThresholdsByPosition() {
        let defaults = SuggestionPolicy.Thresholds.default
        let start = SuggestionPolicy(thresholds: defaults, position: .init(kind: .sentenceStart, midLine: false), scored: true, userCap: 6)
        XCTAssertEqual(start.wordCap, 3)
        let midLine = SuggestionPolicy(thresholds: defaults, position: .init(kind: .afterSpace, midLine: true), scored: true, userCap: 6)
        XCTAssertEqual(midLine.wordCap, 2)
        XCTAssertEqual(midLine.firstWordThreshold(startsNewWord: true), defaults.afterSpace + defaults.midLineExtra, accuracy: 1e-6)
        let unscored = SuggestionPolicy(thresholds: defaults, position: .init(kind: .afterSpace, midLine: false), scored: false, userCap: 6)
        XCTAssertEqual(unscored.wordCap, 3)
        XCTAssertFalse(unscored.showsNothing)
        XCTAssertTrue(SuggestionPolicy(thresholds: defaults, position: .init(kind: .sentenceStart, midLine: false), scored: false, userCap: 6).showsNothing)
        let word = SuggestionPolicy(thresholds: defaults, position: .init(kind: .midWord, midLine: false), scored: true, userCap: 4)
        XCTAssertEqual(word.firstWordThreshold(startsNewWord: false), defaults.midWord)
        XCTAssertEqual(word.firstWordThreshold(startsNewWord: true), defaults.afterWord)
    }
}

final class InferenceSuggestionGuardTests: XCTestCase {
    private func stop(_ words: [String], prefix: String = "I think we should ", context: String? = nil,
                      language: WritingLanguage? = .english, vocabulary: [String] = [],
                      continuesTypedWord: Bool = false, startsSentence: Bool = false,
                      ownFacts: [String] = []) -> SuggestionGuard.Stop? {
        var request = CompletionRequest(prefix: prefix, suffix: "", context: context, vocabulary: vocabulary, maxWords: 4,
                                        appName: "Mail", writerName: "Alex")
        request.language = language
        request.ownFacts = ownFacts
        let check = SuggestionGuard(request: request, rules: .all)
        for index in words.indices {
            if let stop = check.check(words, index: index, continuesTypedWord: continuesTypedWord, startsSentence: startsSentence) {
                return stop
            }
        }
        return nil
    }

    func testPlaceholdersMarkupAndLabelsAreStopped() {
        XCTAssertEqual(stop(["[Date]"]), .init(rule: .markup, beforeWord: 0))
        XCTAssertEqual(stop(["meet", "**today**"]), .init(rule: .markup, beforeWord: 1))
        XCTAssertEqual(stop(["KEYWORDS:", "scheduling"], prefix: "Can you help me reply? K", continuesTypedWord: true)?.rule, .markup)
        XCTAssertEqual(stop(["Text:"]), .init(rule: .markup, beforeWord: 0))
        XCTAssertEqual(stop(["see", "https://example.com"])?.beforeWord, 1)
        XCTAssertEqual(stop(["Your", "Name]"])?.beforeWord, 0)
        XCTAssertNil(stop(["see", "#1"], prefix: "TODO\n- #1 done\n- "), "the writer uses # already")
        XCTAssertNil(stop(["NASA", "launch"], prefix: "I read the NASA report and the "), "an acronym the writer typed")
    }

    func testEmojiOnlyWhenTheWriterUsesThem() {
        XCTAssertEqual(stop(["late", "🏃‍♂️💨"], prefix: "running a bit "), .init(rule: .emoji, beforeWord: 1))
        XCTAssertNil(stop(["late", "😅"], prefix: "haha 😂 running a bit "))
    }

    func testNumbersAreOnlyThoseTheWriterOrTheScreenHas() {
        XCTAssertEqual(stop(["555-123-4567."], prefix: "My phone number is "), .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(stop(["500."], prefix: "The invoice total is $"), .init(rule: .specifics, beforeWord: 0))
        XCTAssertNil(stop(["10", "tops"], prefix: "omw, see you in 10 min or "))
        XCTAssertNil(stop(["4521"], prefix: "About order ", context: "Order #4521 shipped"))
    }

    func testWeekdaysMonthsAndTimesAreOnlyThoseAlreadyThere() {
        XCTAssertEqual(stop(["on", "Thursday"], prefix: "Can we meet "), .init(rule: .specifics, beforeWord: 1))
        XCTAssertNil(stop(["on", "Thursday"], prefix: "Thursday works. Can we meet "))
        XCTAssertEqual(stop(["at", "10", "AM"], prefix: "We said 10 tomorrow, so let's meet "), .init(rule: .specifics, beforeWord: 2))
        XCTAssertEqual(stop(["am", "Freitag"], prefix: "Können wir uns ", language: .german)?.beforeWord, 1)
        XCTAssertNil(stop(["you", "may", "want"], prefix: "I think "), "the verb, not the month")
    }

    func testUnknownNamesAreCutInEnglishButGermanNounsStay() {
        XCTAssertEqual(stop(["Sarah", "and"], prefix: "Please welcome our new colleague "), .init(rule: .unknownName, beforeWord: 0))
        XCTAssertNil(stop(["Sarah"], prefix: "Please welcome our new colleague ", context: "From: Sarah Miller"))
        XCTAssertNil(stop(["Maya"], prefix: "Please say hi to ", vocabulary: ["Maya"]))
        XCTAssertNil(stop(["Termin", "verschieben"], prefix: "Können wir den ", language: .german))
        XCTAssertNil(stop(["I'll", "send"], prefix: "Sure, "))
        XCTAssertNil(stop(["We", "can"], prefix: "Thanks. ", startsSentence: true), "a capital opens a sentence")
        XCTAssertNil(stop(["esday"], prefix: "The deadline is next Wedn", continuesTypedWord: true), "the writer started that word")
    }

    func testLoopsAndEchoesAreStopped() {
        XCTAssertEqual(stop(["so", "so", "so"]), .init(rule: .repetition, beforeWord: 1))
        XCTAssertEqual(stop(["t", "eifach", "eifach"], prefix: "Hoi zäme, chun", language: nil, continuesTypedWord: true),
                       .init(rule: .repetition, beforeWord: 2))
        XCTAssertEqual(stop(["running", "a", "bit"], prefix: "running a bit late, "), .init(rule: .repetition, beforeWord: 0))
        XCTAssertEqual(stop(["late", "again"], prefix: "running a bit late "), .init(rule: .repetition, beforeWord: 0))
        XCTAssertEqual(stop(["review", "it", "review", "it"]), .init(rule: .repetition, beforeWord: 3))
        XCTAssertNil(stop(["send", "it", "to", "you"], prefix: "I will "))
    }

    func testFourWordsCopiedFromTheContextAreStopped() {
        let context = "Visible text:\nThe quarterly numbers look great this time"
        XCTAssertEqual(stop(["the", "quarterly", "numbers", "look"], prefix: "I think ", context: context),
                       .init(rule: .contextCopy, beforeWord: 3))
        XCTAssertNil(stop(["the", "quarterly", "numbers"], prefix: "I think ", context: context), "three words are fine")
    }

    func testAnEchoCandidateIsHeldBack() {
        let request = CompletionRequest(prefix: "running a bit late, ", suffix: "", context: nil, vocabulary: [], maxWords: 4,
                                        appName: "Messages", writerName: "")
        let check = SuggestionGuard(request: request, rules: .all)
        XCTAssertTrue(check.mightStartEcho("running", continuesTypedWord: false))
        XCTAssertFalse(check.mightStartEcho("sorry", continuesTypedWord: false))
    }
}

final class InferenceLogitStatsTests: XCTestCase {
    private func top(_ logits: [Float]) -> (index: Int, p1: Float, p2: Float) {
        var scratch = [Float](repeating: 0, count: logits.count)
        return logits.withUnsafeBufferPointer { input in
            scratch.withUnsafeMutableBufferPointer { LogitStats.top(logits: input, scratch: $0) }
        }
    }

    private func topAllowed(_ logits: [Float], _ allowed: Set<Int>) -> (index: Int, p1: Float, p2: Float, allowedMass: Float)? {
        var scratch = [Float](repeating: 0, count: logits.count)
        return logits.withUnsafeBufferPointer { input in
            scratch.withUnsafeMutableBufferPointer { LogitStats.topAllowed(logits: input, scratch: $0, allows: allowed.contains) }
        }
    }

    func testTopIsTheSoftmaxOfTheBestTwo() {
        let result = top([1, 3, 2])
        let sum = exp(Float(1)) + exp(Float(3)) + exp(Float(2))
        XCTAssertEqual(result.index, 1)
        XCTAssertEqual(result.p1, exp(3) / sum, accuracy: 1e-5)
        XCTAssertEqual(result.p2, exp(2) / sum, accuracy: 1e-5)
    }

    func testLargeLogitsDoNotOverflow() {
        let result = top([1000, 999, -1000])
        XCTAssertEqual(result.index, 0)
        XCTAssertEqual(result.p1, 1 / (1 + exp(-1)), accuracy: 1e-5)
    }

    func testEqualLogitsPickTheFirstWithNoMargin() {
        let result = top([0.5, 0.5, 0.5, 0.5])
        XCTAssertEqual(result.index, 0)
        XCTAssertEqual(result.p1, 0.25, accuracy: 1e-6)
        XCTAssertEqual(result.p2, 0.25, accuracy: 1e-6)
    }

    func testAllowedTokensAreRenormalised() throws {
        let logits: [Float] = [5, 4, 3, 0]
        let result = try XCTUnwrap(topAllowed(logits, [1, 3]))
        let allowed = exp(Float(4)) + exp(Float(0))
        let total = logits.map { exp($0) }.reduce(0, +)
        XCTAssertEqual(result.index, 1, "the best allowed token, not the best overall")
        XCTAssertEqual(result.p1, exp(4) / allowed, accuracy: 1e-5)
        XCTAssertEqual(result.p2, exp(0) / allowed, accuracy: 1e-5)
        XCTAssertEqual(result.allowedMass, allowed / total, accuracy: 1e-5)
    }

    func testAllowedArgmaxMatchesAPlainScan() throws {
        let logits: [Float] = [2, 7, 7, 1, 6]
        XCTAssertEqual(try XCTUnwrap(topAllowed(logits, [1, 2, 4])).index, 1, "first of equal best")
        XCTAssertEqual(try XCTUnwrap(topAllowed(logits, [2, 4])).index, 2)
        XCTAssertNil(topAllowed(logits, []))
    }

    func testFarBelowAllowedTokensAreScoredAgainstEachOther() throws {
        let result = try XCTUnwrap(topAllowed([100, 10, 9], [1, 2]))
        XCTAssertEqual(result.index, 1)
        XCTAssertEqual(result.p1, 1 / (1 + exp(-1)), accuracy: 1e-5)
        XCTAssertEqual(result.allowedMass, 0)
    }
}

final class InferenceLogitStatsCostTests: XCTestCase {
    /// Scoring runs once per generated token over the whole vocabulary (262,144 entries for Gemma), so it has to
    /// stay well under a millisecond.
    func testScoringAGemmaSizedVocabularyIsCheap() {
        let count = 262_144
        var generator = SystemRandomNumberGenerator()
        let logits = (0..<count).map { _ in Float.random(in: -10...10, using: &generator) }
        var scratch = [Float](repeating: 0, count: count)
        let rounds = 50
        let start = Date()
        var checksum = 0
        logits.withUnsafeBufferPointer { input in
            scratch.withUnsafeMutableBufferPointer { out in
                for _ in 0..<rounds { checksum &+= LogitStats.top(logits: input, scratch: out).index }
            }
        }
        let perToken = Date().timeIntervalSince(start) / Double(rounds) * 1000
        print(String(format: "[bench] LogitStats.top over %d logits: %.3f ms", count, perToken))
        XCTAssertGreaterThanOrEqual(checksum, 0)
        XCTAssertLessThan(perToken, 2, "scoring a token must not add noticeable latency")
    }
}

final class InferenceDanglingWordTests: XCTestCase {
    private func filter(_ prefix: String, language: WritingLanguage?, maxWords: Int) -> ContinuationFilter {
        var request = CompletionRequest(prefix: prefix, suffix: "", context: nil, vocabulary: [], maxWords: maxWords, appName: "", writerName: "")
        request.language = language
        return ContinuationFilter(request: request)
    }

    /// German "du" is a whole word; French "du" is an article that would dangle.
    func testDanglingWordsFollowTheLanguage() {
        var german = filter("Ich wollte fragen, ob ", language: .german, maxWords: 1)
        XCTAssertEqual(german.feed("du").text + german.feed(" die").text + german.finish(endOfText: false).text, "du")

        var french = filter("Je voudrais un peu ", language: .french, maxWords: 2)
        XCTAssertEqual(french.feed("de").text + french.feed(" pain").text + french.feed(" et").text, "de pain")
        var cut = filter("Je voudrais ", language: .french, maxWords: 3)
        XCTAssertEqual(cut.feed("du").text + cut.feed(" pain").text + cut.feed(" ").text + cut.finish(endOfText: false).text,
                       "du pain")
        var dangling = filter("Je voudrais un peu ", language: .french, maxWords: 1)
        XCTAssertEqual(dangling.feed("du").text + dangling.feed(" pain").text, "", "\"du\" alone dangles in French")
    }
}

/// The fix round: made-up digits and loops, learned terms, whole numbers, the writer's name, foreign letters.
extension InferenceSuggestionGuardTests {
    private func finishing(_ word: String, typed prefix: String, context: String? = nil, vocabulary: [String] = [],
                           language: WritingLanguage? = .english) -> SuggestionGuard.Stop? {
        stop([word], prefix: prefix, context: context, language: language, vocabulary: vocabulary, continuesTypedWord: true)
    }

    func testDigitsAddedToTheNumberBeingTypedMustBeOnScreen() {
        XCTAssertEqual(finishing("1111111", typed: "1111", language: nil)?.beforeWord, 0, "typing 0000 gave endless zeros")
        XCTAssertEqual(finishing("9999999", typed: "9999", language: nil)?.beforeWord, 0)
        XCTAssertEqual(finishing("23", typed: "Call me on 079 1"), .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(finishing("55", typed: "My number is +41 79 5"), .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(finishing("01", typed: "Please quote reference 2026-0"), .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(finishing("04.", typed: "The code is 4"), .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(finishing("0", typed: "running late, be there in 1"), .init(rule: .specifics, beforeWord: 0),
                       "a right guess is lost too: the number is not on screen")
        XCTAssertNil(finishing("21", typed: "About order 45", context: "Order #4521 shipped"), "the whole number is on screen")
        XCTAssertNil(finishing("ort", typed: "Here is the Q3 rep"), "no digits added")
        XCTAssertNil(finishing("th", typed: "See you on the 15"), "letters after typed digits")
    }

    func testAWordOfOneShortPieceRepeatedIsALoop() {
        XCTAssertEqual(finishing("olol", typed: "lolol", language: nil), .init(rule: .repetition, beforeWord: 0))
        XCTAssertEqual(stop(["hahahaha"], prefix: "That was funny "), .init(rule: .repetition, beforeWord: 0))
        XCTAssertTrue(SuggestionGuard.isRepeatedUnit("1111111"))
        XCTAssertTrue(SuggestionGuard.isRepeatedUnit("lolololol"))
        XCTAssertTrue(SuggestionGuard.isRepeatedUnit("hahaha!"))
        XCTAssertFalse(SuggestionGuard.isRepeatedUnit("murmur"), "two repeats are a word")
        XCTAssertFalse(SuggestionGuard.isRepeatedUnit("bonbon"))
        XCTAssertFalse(SuggestionGuard.isRepeatedUnit("1111"), "too short")
        XCTAssertFalse(SuggestionGuard.isRepeatedUnit("banana"))
    }

    func testLearnedTermsAndContextWordsAreNotMarkupOrMadeUpNumbers() {
        XCTAssertEqual(stop(["JSON", "file"], prefix: "Send me the ", language: .english), .init(rule: .markup, beforeWord: 0))
        XCTAssertNil(stop(["JSON", "file"], prefix: "Send me the ", vocabulary: ["JSON"]))
        XCTAssertNil(stop(["NASA", "report"], prefix: "I read the ", context: "Window: NASA news"))
        XCTAssertNil(stop(["Q3", "numbers"], prefix: "Here are the ", vocabulary: ["Q3"]))
        XCTAssertNil(stop(["M365"], prefix: "We moved to ", vocabulary: ["M365"]))
        XCTAssertNil(finishing("3", typed: "Here are the Q", vocabulary: ["Q3"]))
        XCTAssertEqual(stop(["Q3", "numbers"], prefix: "Here are the "), .init(rule: .specifics, beforeWord: 0))
    }

    func testDigitsJoinedBySlashesDotsAndDashesAreOneNumber() {
        XCTAssertEqual(stop(["1/2", "cup", "flour"], prefix: "- 2 eggs\n- 1 cup milk\n- "), .init(rule: .specifics, beforeWord: 0))
        XCTAssertNil(stop(["1/2", "teaspoon"], prefix: "Use 1/2 cup sugar, then add "))
        XCTAssertEqual(stop(["at", "10:45"], prefix: "We said 10 tomorrow, so let's meet "), .init(rule: .specifics, beforeWord: 1))
        XCTAssertNil(stop(["at", "10"], prefix: "let's meet ", context: "Standup moved to 10:30"), "a part of a number on screen")
        XCTAssertEqual(SuggestionGuard.numbers(in: "on 2026-12-15, at 9:30. 2 eggs, 1,000 cups").map(\.text),
                       ["2026-12-15", "9:30", "2", "1,000"])
    }

    func testTheWritersOwnNameOnlyWhereTheyWouldWriteIt() {
        XCTAssertEqual(stop(["Alex."], prefix: "I just talked to "), .init(rule: .writerName, beforeWord: 0))
        XCTAssertEqual(stop(["to", "Alex"], prefix: "I just talked "), .init(rule: .writerName, beforeWord: 1))
        XCTAssertNil(stop(["Alex."], prefix: "Hi, this is "))
        XCTAssertNil(stop(["Alex", "and"], prefix: "Hello, I am "))
        XCTAssertNil(stop(["Alex"], prefix: "Thanks for the help. Best, "))
        XCTAssertNil(stop(["ex"], prefix: "I just talked to Al", continuesTypedWord: true), "the writer started it")
    }

    /// About me details (never the name), as `CompletionEngine` puts them on every request.
    private var facts: [String] {
        ["alex.muster@example.com", "+41 79 123 45 67", "www.alexmuster.ch", "Bahnhofstrasse 12", "8001", "Łódź",
         "ACME AG", "alex_m@example.com"]
    }

    func testTheUsersOwnDetailsAreNotJunk() {
        let email = ["alex.muster@example.com"]
        XCTAssertEqual(stop(email, prefix: "You can write to ")?.rule, .markup, "without the fact: an address")
        XCTAssertNil(stop(email, prefix: "You can write to ", ownFacts: facts))
        XCTAssertNil(stop(["alex.muster@example.com."], prefix: "You can write to ", ownFacts: facts),
                     "with the full stop after it")

        let phone = ["+41", "79", "123", "45", "67"]
        XCTAssertEqual(stop(phone, prefix: "Call me on ")?.rule, .specifics, "without the fact: a made-up number")
        XCTAssertNil(stop(phone, prefix: "Call me on ", ownFacts: facts))

        XCTAssertNil(stop(["ACME", "AG"], prefix: "I work at ", ownFacts: facts))
        XCTAssertNil(stop(["www.alexmuster.ch"], prefix: "See ", ownFacts: facts))
        XCTAssertNil(stop(["alex_m@example.com"], prefix: "Or write to ", ownFacts: facts))
        XCTAssertNil(stop(["Bahnhofstrasse", "12,", "8001"], prefix: "I live at ", ownFacts: facts))

        XCTAssertEqual(stop(["Łódź"], prefix: "I live in ")?.rule, .foreignLetters, "without the fact")
        XCTAssertNil(stop(["Łódź"], prefix: "I live in ", ownFacts: facts))
    }

    func testOtherAddressesAndNumbersAreStillStopped() {
        XCTAssertEqual(stop(["bob@example.org"], prefix: "You can write to ", ownFacts: facts)?.rule, .markup)
        XCTAssertEqual(stop(["https://example.org"], prefix: "See ", ownFacts: facts)?.rule, .markup)
        XCTAssertEqual(stop(["+41", "79", "999", "99", "99"], prefix: "Call me on ", ownFacts: facts)?.rule, .specifics)
        XCTAssertEqual(stop(["at", "10:45"], prefix: "We said 10 tomorrow, so let's meet ", ownFacts: facts),
                       .init(rule: .specifics, beforeWord: 1))
        XCTAssertEqual(stop(["[Date]"], ownFacts: facts), .init(rule: .markup, beforeWord: 0))
        XCTAssertEqual(stop(["ok", "谢谢"], prefix: "Sounds ", ownFacts: facts), .init(rule: .foreignLetters, beforeWord: 1))
    }

    func testDigitsInsideTheDetailsAreNoEvidenceForOtherNumbers() {
        XCTAssertEqual(stop(["at", "12"], prefix: "Let's meet tomorrow ", ownFacts: facts),
                       .init(rule: .specifics, beforeWord: 1), "12 is only in the street")
        XCTAssertEqual(stop(["in", "45", "minutes"], prefix: "I'll be there ", ownFacts: facts),
                       .init(rule: .specifics, beforeWord: 1), "45 is only in the phone number")
        XCTAssertEqual(stop(["about", "45", "people"], prefix: "We expect ", ownFacts: facts),
                       .init(rule: .specifics, beforeWord: 1))
        for number in ["12", "41", "45", "67", "79", "123"] {
            XCTAssertEqual(stop(["at", number], prefix: "See you ", ownFacts: facts),
                           .init(rule: .specifics, beforeWord: 1), number)
        }
        XCTAssertEqual(stop(["79", "123"], prefix: "Call me on ", ownFacts: facts)?.rule, .specifics,
                       "the middle of the number is no start of it")
        let elm = ["12 Elm Street"]
        XCTAssertEqual(stop(["at", "12"], prefix: "See you ", ownFacts: elm), .init(rule: .specifics, beforeWord: 1),
                       "a detail that starts with a plain number lends it to nothing")
    }

    func testADetailTheWriterStartedIsFinished() {
        XCTAssertNil(stop(["23", "45", "67"], prefix: "Call me on +41 79 1", continuesTypedWord: true, ownFacts: facts))
        XCTAssertEqual(stop(["23", "45", "67"], prefix: "Call me on +41 79 1", continuesTypedWord: true)?.rule,
                       .specifics, "without the fact")
        XCTAssertNil(stop(["12"], prefix: "I live at Bahnhofstrasse ", ownFacts: facts))
        XCTAssertNil(stop(["Elm", "Street"], prefix: "I live at 12 ", ownFacts: ["12 Elm Street"]))
        XCTAssertNil(stop(["asse", "12"], prefix: "I live at Bahnhofstr", continuesTypedWord: true, ownFacts: facts))
    }

    func testTheNameRuleIsUnchangedByOwnFacts() {
        XCTAssertEqual(stop(["Alex."], prefix: "I just talked to ", ownFacts: facts), .init(rule: .writerName, beforeWord: 0))
        XCTAssertEqual(stop(["to", "Alex"], prefix: "I just talked ", ownFacts: facts), .init(rule: .writerName, beforeWord: 1))
        XCTAssertNil(stop(["Alex."], prefix: "Hi, this is ", ownFacts: facts))
        XCTAssertNil(stop(["Alex", "and"], prefix: "Hello, I am ", ownFacts: facts))
        XCTAssertNil(stop(["Alex"], prefix: "Thanks for the help. Best, ", ownFacts: facts))
        XCTAssertNil(stop(["ex"], prefix: "I just talked to Al", continuesTypedWord: true, ownFacts: facts))
    }

    func testLettersNoSupportedLanguageWritesAreStopped() {
        XCTAssertEqual(stop(["ięki", "za"], prefix: "Hoi z", language: nil, continuesTypedWord: true),
                       .init(rule: .foreignLetters, beforeWord: 0))
        XCTAssertEqual(stop(["ok", "谢谢"], prefix: "Sounds "), .init(rule: .foreignLetters, beforeWord: 1))
        XCTAssertNil(stop(["Łukasz"], prefix: "Please ask ", context: "From: Łukasz Nowak"), "on screen")
        XCTAssertNil(stop(["ça", "marche"], prefix: "Oui, ", language: .french))
        XCTAssertNil(stop(["Straße", "ist"], prefix: "Die ", language: .german))
        XCTAssertNil(stop(["año"], prefix: "Feliz ", language: .spanish))
    }
}

final class InferenceDanglingListTests: XCTestCase {
    func testMoreFunctionWordsDangle() {
        for word in ["next", "but", "so", "that", "this", "if", "as", "because"] {
            XCTAssertTrue(SuggestionPolicy.danglingWords(for: .english).contains(word), word)
        }
        XCTAssertTrue(SuggestionPolicy.danglingWords(for: .german).isSuperset(of: ["aber", "dass"]))
        XCTAssertTrue(SuggestionPolicy.danglingWords(for: .french).isSuperset(of: ["mais", "que"]))
    }
}
