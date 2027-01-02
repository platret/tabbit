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

    func testPolicyCapsAndThresholdsByPosition() {
        let defaults = SuggestionPolicy.Thresholds.default
        let start = SuggestionPolicy(thresholds: defaults, position: .init(kind: .sentenceStart, midLine: false), scored: true, userCap: 6)
        XCTAssertEqual(start.wordCap, 3)
        let midLine = SuggestionPolicy(thresholds: defaults, position: .init(kind: .afterSpace, midLine: true), scored: true, userCap: 6)
        XCTAssertEqual(midLine.wordCap, 4)
        let unscoredMidLine = SuggestionPolicy(thresholds: defaults, position: .init(kind: .afterSpace, midLine: true), scored: false, userCap: 6)
        XCTAssertEqual(unscoredMidLine.wordCap, 2, "no fit check without scores")
        XCTAssertEqual(midLine.firstWordThreshold(startsNewWord: true), defaults.afterSpace + defaults.midLineExtra, accuracy: 1e-6)
        let unscored = SuggestionPolicy(thresholds: defaults, position: .init(kind: .afterSpace, midLine: false), scored: false, userCap: 6)
        XCTAssertEqual(unscored.wordCap, 3)
        XCTAssertFalse(unscored.showsNothing)
        XCTAssertTrue(SuggestionPolicy(thresholds: defaults, position: .init(kind: .sentenceStart, midLine: false), scored: false, userCap: 6).showsNothing)
        let word = SuggestionPolicy(thresholds: defaults, position: .init(kind: .midWord, midLine: false), scored: true, userCap: 4)
        XCTAssertEqual(word.firstWordThreshold(startsNewWord: false), defaults.midWord)
        XCTAssertEqual(word.firstWordThreshold(startsNewWord: true), defaults.afterWord)
    }

    func testLaterWordLimitsLoosenWithTheSuggestionLength() {
        func thresholds(_ length: Int, midLine: Bool = false) -> SuggestionPolicy.Thresholds {
            SuggestionPolicy(thresholds: .default, position: .init(kind: .afterSpace, midLine: midLine), scored: true, userCap: length).thresholds
        }
        for length in 1...4 { XCTAssertEqual(thresholds(length), .default, "length \(length)") }
        for length in 1...10 { XCTAssertEqual(thresholds(length, midLine: true), .default, "mid-line, length \(length)") }
        for length in 5...10 {
            XCTAssertGreaterThan(thresholds(length).phraseMean, 0)
            XCTAssertGreaterThan(thresholds(length).maxCopiedWords, thresholds(4).maxCopiedWords)
            if length > 5 { XCTAssertLessThanOrEqual(thresholds(length).phraseMean, thresholds(length - 1).phraseMean) }
            for kind in CaretPosition.Kind.allCases {
                XCTAssertEqual(thresholds(length).showThreshold(kind), SuggestionPolicy.Thresholds.default.showThreshold(kind),
                               "the first word's limit stays")
            }
        }
        let permissive = SuggestionPolicy(thresholds: .permissive, position: .init(kind: .afterSpace, midLine: false), scored: true, userCap: 8)
        XCTAssertEqual(permissive.thresholds, .permissive, "limits that are already lower stay")
    }
}

final class InferenceSuggestionGuardTests: XCTestCase {
    private func stop(_ words: [String], prefix: String = "I think we should ", context: String? = nil,
                      language: WritingLanguage? = .english, vocabulary: [String] = [],
                      continuesTypedWord: Bool = false, startsSentence: Bool = false,
                      ownFacts: [String] = [], rules: SuggestionGuard.Rules = .all) -> SuggestionGuard.Stop? {
        var request = CompletionRequest(prefix: prefix, suffix: "", context: context, vocabulary: vocabulary, maxWords: 4,
                                        appName: "Mail", writerName: "Alex")
        request.language = language
        request.ownFacts = ownFacts
        let check = SuggestionGuard(request: request, rules: rules)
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

    func testAPhraseFromTheExampleInTheNoteIsNotCopied() {
        func shown(_ pieces: [String], note: String, prefix: String = "I wanted to ask about ") -> String {
            var request = CompletionRequest(prefix: prefix, suffix: "", context: nil, vocabulary: [], maxWords: 6, appName: "Mail", writerName: "")
            request.instructions = note
            // Only the guards: without the model's scores the app's own limits stop after three words.
            var limits = SuggestionPolicy.Thresholds.permissive
            limits.guards = .standard
            var filter = ContinuationFilter(request: request, thresholds: limits, scored: true)
            var text = ""
            for piece in pieces {
                let output = filter.feed(piece, score: TokenScore(p: 0.9, margin: 0.8))
                text += output.text
                if output.isFinished { return text }
            }
            return text + filter.finish().text
        }
        let note = "I work at a garden centre near Bristol.\n\nHi Tom, the new roses are in, come by when you like.\n\nAll the best,\nSam"
        XCTAssertEqual(shown(["maybe", " new", " roses", " are", " in", " stock"], note: note), "maybe", "nothing of the phrase stays behind")
        XCTAssertEqual(shown(["garden", " centre", " near", " Bristol"], note: note), "")
        XCTAssertEqual(shown(["the", " new", " house", " rules"], note: note), "the new house rules")
        XCTAssertEqual(shown(["roses", " and", " tulips"], note: note), "roses and tulips", "single words may come")
        XCTAssertEqual(shown(["Hi", " Tom", ",", " the", " new", " roses", " are", " in"], note: note, prefix: "x\n\n"), "Hi Tom,", "the greeting stays")
        // A note of one line is as before.
        XCTAssertEqual(shown(["garden", " centre", " near", " Bristol"], note: "I work at a garden centre near Bristol."), "garden centre near Bristol")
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

    func testBestListsTheAllowedTokensInOrder() {
        let logits: [Float] = [1, 4, 2, 5, 3]
        var scratch = [Float](repeating: 0, count: logits.count)
        let best = logits.withUnsafeBufferPointer { input in
            scratch.withUnsafeMutableBufferPointer { LogitStats.best(3, logits: input, scratch: $0, allows: { $0 != 1 }) }
        }
        let total = logits.map { exp($0) }.reduce(0, +)
        XCTAssertEqual(best.map(\.index), [3, 4, 2])
        XCTAssertEqual(best[0].probability, exp(5) / total, accuracy: 1e-5)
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
        var cut = filter("Je voudrais ", language: .french, maxWords: 2)
        XCTAssertEqual(cut.feed("du").text + cut.feed(" pain").text + cut.finish(endOfText: false).text, "du pain")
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

/// The gate fixes: spelled-out numbers, Italian and Spanish dates, made-up names in lists, the mid-line ceiling.
extension InferenceSuggestionGuardTests {
    func testSpelledOutNumbersAreMadeUpSpecificsToo() {
        XCTAssertEqual(stop(["quatre", "personnes"], prefix: "Je voudrais réserver une table pour ", language: .french),
                       .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(stop(["fifth", "day", "of"], prefix: "The rent is due no later than the "),
                       .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(stop(["in", "two", "weeks"], prefix: "Let's meet again "), .init(rule: .specifics, beforeWord: 1))
        XCTAssertEqual(stop(["Seven", "people"], prefix: "Thanks. ", startsSentence: true)?.rule, .specifics)
        XCTAssertEqual(stop(["fünf", "Personen"], prefix: "Wir sind insgesamt ", language: .german),
                       .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(stop(["am", "fünften"], prefix: "Der Termin ist ", language: .german), .init(rule: .specifics, beforeWord: 1))
        XCTAssertEqual(stop(["zweite", "Runde"], prefix: "Das ist die ", language: .german)?.rule, .specifics)
        XCTAssertEqual(stop(["le", "troisième"], prefix: "On se voit ", language: .french), .init(rule: .specifics, beforeWord: 1))
        XCTAssertEqual(stop(["alle", "dieci"], prefix: "Facciamo ", language: .italian), .init(rule: .specifics, beforeWord: 1))
        XCTAssertEqual(stop(["tre", "persone"], prefix: "Siamo in ", language: .italian)?.rule, .specifics)
        XCTAssertEqual(stop(["dos", "personas"], prefix: "Una mesa para ", language: .spanish)?.rule, .specifics)
        XCTAssertEqual(stop(["quinto", "piso"], prefix: "Vivo en el ", language: .spanish)?.rule, .specifics)
    }

    func testANumberWordAlreadyTypedOrOnScreenIsFine() {
        XCTAssertNil(stop(["three", "sentences"], prefix: "Give me three ideas and keep each under "))
        XCTAssertNil(stop(["quatre", "personnes"], prefix: "C'est pour ", context: "Réservation : quatre personnes",
                          language: .french))
        XCTAssertNil(stop(["fünf"], prefix: "Wir sind ", language: .german, vocabulary: ["fünf"]))
        XCTAssertEqual(stop(["ten", "minutes"], prefix: "I listen often, so give me "), .init(rule: .specifics, beforeWord: 0),
                       "a whole word only: \"often\" holds no \"ten\"")
        XCTAssertNil(stop(["th"], prefix: "on the fif", continuesTypedWord: true), "the writer started that word")
        XCTAssertNil(stop(["two-factor", "login"], prefix: "Turn on "), "a word of its own")
    }

    func testNumberWordsThatAreOrdinaryWordsStay() {
        XCTAssertNil(stop(["this", "one"], prefix: "I prefer "))
        XCTAssertNil(stop(["no", "one", "knows"], prefix: "Honestly "))
        XCTAssertNil(stop(["first", "of", "all"], prefix: "Well, "))
        XCTAssertNil(stop(["a", "second"], prefix: "Give me "))
        XCTAssertNil(stop(["once", "more"], prefix: "Let's try "))
        XCTAssertNil(stop(["third", "parties"], prefix: "We never share your data with "))
        XCTAssertNil(stop(["due", "tomorrow"], prefix: "The report is "))
        XCTAssertNil(stop(["a", "hundred", "percent"], prefix: "I'm "))
        XCTAssertNil(stop(["ein", "paar"], prefix: "Ich brauche noch ", language: .german))
        XCTAssertNil(stop(["eine", "Frage"], prefix: "Ich hätte ", language: .german))
        XCTAssertNil(stop(["noch", "eins"], prefix: "Und ", language: .german))
        XCTAssertNil(stop(["darauf", "achten"], prefix: "Wir sollten ", language: .german))
        XCTAssertNil(stop(["an", "Dritte"], prefix: "Wir geben keine Daten ", language: .german))
        XCTAssertNil(stop(["die", "Elf"], prefix: "Morgen spielt ", language: .german))
        XCTAssertNil(stop(["un", "café"], prefix: "Je prends ", language: .french))
        XCTAssertNil(stop(["une", "minute"], prefix: "Attends ", language: .french))
        XCTAssertNil(stop(["tout", "neuf"], prefix: "C'est ", language: .french))
        XCTAssertNil(stop(["à", "cent", "pour", "cent"], prefix: "Je suis sûr ", language: .french))
        XCTAssertNil(stop(["premier", "jour"], prefix: "C'est le ", language: .french))
        XCTAssertNil(stop(["sei", "libero"], prefix: "Ciao, ", language: .italian))
        XCTAssertNil(stop(["un", "quarto", "d'ora"], prefix: "Arrivo tra ", language: .italian))
        XCTAssertNil(stop(["secondo", "me"], prefix: "Ma ", language: .italian))
        XCTAssertNil(stop(["due", "minuti"], prefix: "Dammi ", language: .italian), "left out with the English \"due\"")
        XCTAssertNil(stop(["una", "pregunta"], prefix: "Tengo ", language: .spanish))
        XCTAssertNil(stop(["mi", "cuarto"], prefix: "Estoy en ", language: .spanish))
        XCTAssertNil(stop(["un", "segundo"], prefix: "Espera ", language: .spanish))
        XCTAssertNil(stop(["once", "a", "week"], prefix: "We meet ", language: nil))
        XCTAssertNil(stop(["seize", "the"], prefix: "We should ", language: nil))
        XCTAssertNil(stop(["Sept.", "issue"], prefix: "See the ", language: nil, rules: .standard))
        XCTAssertNil(stop(["il", "terzo", "incomodo"], prefix: "Non voglio fare ", language: .italian))
    }

    /// "Two" meaning both or a few, and counting, state no fact.
    func testLooseNumbersStay() {
        XCTAssertNil(stop(["two"], prefix: "I just need a day or "))
        XCTAssertNil(stop(["two"], prefix: "Let me teach you a thing or "))
        XCTAssertNil(stop(["two", "of", "us"], prefix: "It would be great for the "))
        XCTAssertNil(stop(["tous", "les", "deux"], prefix: "Je les aime ", language: .french))
        XCTAssertNil(stop(["deux"], prefix: "J'hésite entre les ", language: .french))
        XCTAssertNil(stop(["un", "ou", "deux", "jours"], prefix: "Il me faut encore ", language: .french))
        XCTAssertNil(stop(["los", "dos"], prefix: "Me gustan ", language: .spanish))
        XCTAssertNil(stop(["zwei", "Tage"], prefix: "Ich brauche noch ein, ", language: .german))
        XCTAssertNil(stop(["ein", "oder", "zwei", "Tage"], prefix: "Ich brauche noch ", language: .german))
        XCTAssertNil(stop(["one", "two", "three"], prefix: "Count to ", language: nil))
        XCTAssertNil(stop(["four", "five"], prefix: "One, two, three, ", language: nil))
    }

    func testLooseNumbersAreNarrow() {
        XCTAssertEqual(stop(["the", "three", "of", "us"], prefix: "Dinner for "), .init(rule: .specifics, beforeWord: 1),
                       "only \"two\" means both")
        XCTAssertEqual(stop(["the", "fifth"], prefix: "Pay it no later than "), .init(rule: .specifics, beforeWord: 1), "an ordinal")
        XCTAssertEqual(stop(["die", "zweite", "Runde"], prefix: "Das ist ", language: .german), .init(rule: .specifics, beforeWord: 1),
                       "an ordinal")
        XCTAssertEqual(stop(["les", "trois", "jours"], prefix: "C'est réservé pour ", language: .french),
                       .init(rule: .specifics, beforeWord: 1))
        XCTAssertEqual(stop(["or", "five"], prefix: "I can do Monday "), .init(rule: .specifics, beforeWord: 1), "\"or\" + two only")
        XCTAssertEqual(stop(["five", "six"], prefix: "We need "), .init(rule: .specifics, beforeWord: 0), "counting needs a start")
    }

    /// A number written one way on screen may be suggested the other way.
    func testDigitsAndNumberWordsAreTheSameNumber() {
        XCTAssertNil(stop(["four", "chairs"], prefix: "We need 4 chairs, so "))
        XCTAssertNil(stop(["4", "chairs"], prefix: "We need four chairs, so "))
        XCTAssertNil(stop(["quatre", "personnes"], prefix: "Une table pour ", context: "Réservation : 4 personnes", language: .french))
        XCTAssertNil(stop(["fifth"], prefix: "It is due on the 5th, so the "))
        XCTAssertEqual(stop(["five", "chairs"], prefix: "We need 4 chairs, so "), .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(stop(["5", "chairs"], prefix: "We need four chairs, so "), .init(rule: .specifics, beforeWord: 0))
    }

    func testNumberWordsFollowTheLanguage() {
        XCTAssertNil(stop(["dos"], prefix: "J'ai mal au ", language: .french), "the back, in French")
        XCTAssertNil(stop(["dos"], prefix: "J'ai mal au ", language: nil), "maybe French")
        XCTAssertNil(stop(["tres", "bien"], prefix: "c'est ", language: nil), "\"très\" typed without the accent")
        XCTAssertNil(stop(["ten", "cuidado"], prefix: "vale, ", language: nil), "Spanish \"have\"")
        XCTAssertNil(stop(["quince", "jam"], prefix: "I made ", language: .english))
        XCTAssertEqual(stop(["quatre", "personnes"], prefix: "table pour ", language: nil)?.rule, .specifics)
        XCTAssertEqual(stop(["tres", "personas"], prefix: "Somos ", language: .spanish)?.rule, .specifics)
    }

    func testItalianAndSpanishWeekdaysAndMonthsAreOnlyThoseAlreadyThere() {
        XCTAssertEqual(stop(["lunedì", "mattina"], prefix: "La riunione è fissata per ", language: .italian),
                       .init(rule: .specifics, beforeWord: 0))
        XCTAssertEqual(stop(["il", "venerdi"], prefix: "Ci vediamo ", language: .italian), .init(rule: .specifics, beforeWord: 1),
                       "without the accent too")
        XCTAssertEqual(stop(["a", "maggio"], prefix: "Ne parliamo ", language: .italian)?.beforeWord, 1)
        XCTAssertEqual(stop(["el", "jueves"], prefix: "La reunión es ", language: .spanish), .init(rule: .specifics, beforeWord: 1))
        XCTAssertEqual(stop(["en", "septiembre"], prefix: "Empiezo ", language: .spanish)?.beforeWord, 1)
        XCTAssertEqual(stop(["en", "mayo"], prefix: "Nos vemos ", language: .spanish)?.beforeWord, 1, "a month in Spanish")
        XCTAssertEqual(stop(["en", "mars"], prefix: "On se voit ", language: .french)?.beforeWord, 1, "a month in French")
        XCTAssertNil(stop(["martedì", "prossimo"], prefix: "Va bene ", context: "Riunione: martedì 10:00", language: .italian))
        XCTAssertNil(stop(["jueves"], prefix: "Sí, el ", context: "¿te va bien el jueves a las 10?", language: .spanish))
    }

    func testMonthsThatAreOrdinaryWordsElsewhereStay() {
        XCTAssertNil(stop(["mayo", "please"], prefix: "Can you pass the "), "mayonnaise")
        XCTAssertNil(stop(["mai", "più"], prefix: "Non lo farò ", language: .italian), "never")
        XCTAssertNil(stop(["you", "may", "want"], prefix: "I think "))
    }
}

/// The narrow name rule: a made-up name after "for", "with" or "to" in a list or notes.
extension InferenceSuggestionGuardTests {
    private func nameStop(_ words: [String], prefix: String, context: String? = nil, language: WritingLanguage? = .english,
                          vocabulary: [String] = []) -> SuggestionGuard.Stop? {
        stop(words, prefix: prefix, context: context, language: language, vocabulary: vocabulary, rules: .standard)
    }

    func testAMadeUpNameAfterForWithOrToEndsASuggestionInAList() {
        let notes = "Call the bank about the card\nBook flights for the conference\nBuy a birthday present for "
        XCTAssertEqual(nameStop(["Sarah"], prefix: notes), .init(rule: .nameInList, beforeWord: 0))
        XCTAssertEqual(nameStop(["Sarah"], prefix: "Today\nCall the bank\nLunch with "), .init(rule: .nameInList, beforeWord: 0))
        XCTAssertEqual(nameStop(["send", "it", "to", "Mark"], prefix: "TODO\n- "), .init(rule: .nameInList, beforeWord: 3))
        XCTAssertNil(nameStop(["Sarah's", "keys"], prefix: "- pick up "), "no lead word")
        XCTAssertEqual(nameStop(["Sarah's", "keys"], prefix: "- ask for "), .init(rule: .nameInList, beforeWord: 0))
        XCTAssertEqual(nameStop(["Sarah"], prefix: "Call the bank\nBook flights\nBuy a present for"),
                       .init(rule: .nameInList, beforeWord: 0), "a new word right after the typed \"for\"")
        XCTAssertEqual(nameStop(["Marie"], prefix: "- dîner avec ", language: .french), .init(rule: .nameInList, beforeWord: 0))
        XCTAssertEqual(nameStop(["Julie"], prefix: "Courses\n- cadeau pour ", language: .french), .init(rule: .nameInList, beforeWord: 0))
        XCTAssertEqual(nameStop(["Lena"], prefix: "- call with ", language: nil), .init(rule: .nameInList, beforeWord: 0))
    }

    /// Most requests come with the caret inside a word: the lead word is then finished by the suggestion's first word.
    func testALeadWordTheSuggestionFinishesCounts() {
        XCTAssertEqual(stop(["h", "Sarah"], prefix: "- lunch wit", continuesTypedWord: true, rules: .standard),
                       .init(rule: .nameInList, beforeWord: 1))
        XCTAssertEqual(stop(["r", "Mia"], prefix: "Call the bank\nBook flights\nBuy a present fo", continuesTypedWord: true,
                            rules: .standard), .init(rule: .nameInList, beforeWord: 1))
        XCTAssertEqual(stop(["resent", "for", "Mia"], prefix: "- buy a p", continuesTypedWord: true, rules: .standard),
                       .init(rule: .nameInList, beforeWord: 2))
        XCTAssertNil(stop(["h", "Sarah"], prefix: "- lunch wit", context: "Sarah: see you at noon", continuesTypedWord: true,
                          rules: .standard), "on screen")
        XCTAssertNil(stop(["ward", "Sarah"], prefix: "- for", continuesTypedWord: true, rules: .standard), "\"forward\" is no lead word")

        func shown(_ prefix: String, _ pieces: [String]) -> String {
            var request = CompletionRequest(prefix: prefix, suffix: "", context: nil, vocabulary: [], maxWords: 4, appName: "Notes",
                                            writerName: "")
            request.language = .english
            var filter = ContinuationFilter(request: request)
            var text = ""
            for piece in pieces { text += filter.feed(piece).text }
            return text + filter.finish(endOfText: true).text
        }
        XCTAssertEqual(shown("- buy a present fo", ["r", " Sarah", " and"]), "r")
        XCTAssertEqual(shown("- buy a present for ", ["Sarah", " and"]), "")
        XCTAssertEqual(shown("- buy a present fo", ["r", " the", " kids"]), "r the kids")
    }

    func testNamesOnScreenLearnedOrOrdinaryStay() {
        XCTAssertNil(nameStop(["Lena"], prefix: "Buy a birthday present for ", context: "Reminder: Lena's birthday is on Saturday"))
        XCTAssertNil(nameStop(["Reto"], prefix: "- send the offer to ", vocabulary: ["Reto"]))
        XCTAssertNil(nameStop(["Tom"], prefix: "Attendees: Sarah, Tom\nAction items:\n- sync with "))
        XCTAssertNil(nameStop(["Sarah's"], prefix: "Attendees: Sarah, Tom\n- ask for "))
        XCTAssertNil(nameStop(["Mom"], prefix: "Buy a birthday present for "))
        XCTAssertNil(nameStop(["Christmas"], prefix: "- gifts for "))
        XCTAssertNil(nameStop(["Noël"], prefix: "- cadeaux pour ", language: .french))
        XCTAssertNil(nameStop(["English"], prefix: "- translate the page to "))
        XCTAssertNil(nameStop(["HR"], prefix: "- send the form to "))
        XCTAssertNil(nameStop(["GitHub"], prefix: "- push the branch to "))
        XCTAssertNil(nameStop(["Friday"], prefix: "- move the call to ", context: "Call moved: Friday"))
        XCTAssertNil(nameStop(["the", "Board"], prefix: "- send it to "))
        XCTAssertEqual(nameStop(["Alex"], prefix: "- lunch with ")?.rule, .writerName, "the writer's name has its own rule")
    }

    func testTheNameRuleIsNarrow() {
        XCTAssertNil(nameStop(["Sarah"], prefix: "Thanks for the update. I'll forward it to "), "prose")
        XCTAssertNil(nameStop(["Sarah"], prefix: "Can you forward the invoice to "), "one short line of a message")
        XCTAssertNil(nameStop(["Sarah"], prefix: "Could we get the whole team together next week and talk to "),
                     "a short sentence that is not finished yet")
        XCTAssertNil(nameStop(["Sarah"], prefix: "Hi Tom,\n\nCould you please send the signed contract to "), "a mail")
        XCTAssertNil(nameStop(["Sarah"], prefix: "Lunch with "), "one line: maybe a title, maybe a message")
        XCTAssertNil(nameStop(["Sarah"], prefix: "We should really get the whole team together sometime next week and talk to "),
                     "a long line that is no list item")
        XCTAssertNil(nameStop(["Sarah"], prefix: "- ask "), "no lead word")
        XCTAssertNil(nameStop(["Sarah"], prefix: "- cc to: "), "a label")
        XCTAssertNil(stop(["rah"], prefix: "- present for Sa", continuesTypedWord: true, rules: .standard),
                     "the writer started the name")
        XCTAssertNil(nameStop(["Mama"], prefix: "- Geschenk für ", language: .german), "German nouns are capitalised")
        XCTAssertNil(nameStop(["Simona"], prefix: "- chiedere a ", language: .italian))
        XCTAssertNil(nameStop(["Carlos"], prefix: "- cena con ", language: .spanish))
        XCTAssertNil(nameStop(["Sarah"], prefix: "- lunch with ", language: .german), "English and French only")
    }

    /// Capitalised words after "for", "with" or "to" in a list that are no first names.
    func testTeamsDaysTitlesAndShortWordsAreNoNames() {
        XCTAssertNil(nameStop(["Legal"], prefix: "- check the contract with "))
        XCTAssertNil(nameStop(["Support"], prefix: "- escalate the ticket to "))
        XCTAssertNil(nameStop(["Client"], prefix: "- call with "))
        XCTAssertNil(nameStop(["Marketing"], prefix: "- send the numbers to "))
        XCTAssertNil(nameStop(["Finance"], prefix: "## Next steps\n- [ ] send the updated proposal to "))
        XCTAssertNil(nameStop(["Today"], prefix: "- plan for "))
        XCTAssertNil(nameStop(["Tomorrow"], prefix: "- move it to "))
        XCTAssertNil(nameStop(["Sarah"], prefix: "- Weekly Sync with "), "a title")
        XCTAssertNil(nameStop(["Sarah"], prefix: "Monday\nStandup\nTeam Lunch at Mario's with "), "a title")
        XCTAssertNil(nameStop(["Do", "in", "Rome"], prefix: "- Things to "), "two letters")
        XCTAssertEqual(nameStop(["Sarah"], prefix: "- Lunch with "), .init(rule: .nameInList, beforeWord: 0),
                       "one capitalised word is no title")
        XCTAssertEqual(nameStop(["Sarah"], prefix: "- Buy Mia's present for "), .init(rule: .nameInList, beforeWord: 0),
                       "\"present\" is not capitalised")
        // A product or a place is as much a guess as a name, unless it is on screen or learned.
        XCTAssertNil(nameStop(["Tallyo"], prefix: "- export the numbers to ", context: "Window: Budget – Tallyo"))
        XCTAssertNil(nameStop(["Tallyo"], prefix: "- export the numbers to ", vocabulary: ["Tallyo"]))
        XCTAssertEqual(nameStop(["Tallyo"], prefix: "- export the numbers to ")?.rule, .nameInList)
    }

    func testListsAndNotesAreToldFromProse() {
        XCTAssertTrue(SuggestionGuard.readsAsList("Groceries:\n- milk\n- "))
        XCTAssertTrue(SuggestionGuard.readsAsList("TODO\n1. fix login\n2. "))
        XCTAssertTrue(SuggestionGuard.readsAsList("## Next steps\n- [ ] send the proposal to "))
        XCTAssertTrue(SuggestionGuard.readsAsList("Call the bank\nBook flights for the conference\nBuy a present for "))
        XCTAssertTrue(SuggestionGuard.readsAsList("Thanks for the update. Notes:\n- send it to "), "the caret's line is a list item")
        XCTAssertTrue(SuggestionGuard.readsAsList("Today\n\nCall the bank\nLunch with "))
        XCTAssertFalse(SuggestionGuard.readsAsList("Lunch with "), "one line")
        XCTAssertFalse(SuggestionGuard.readsAsList("Groceries\nLunch with "), "two lines")
        XCTAssertFalse(SuggestionGuard.readsAsList("Can you forward the invoice to "))
        XCTAssertFalse(SuggestionGuard.readsAsList("Hi Tom,\n\nCould you please send the signed contract to "))
        XCTAssertFalse(SuggestionGuard.readsAsList("Hi Tom,\nquick one\ncan you send it to "), "a greeting")
        XCTAssertFalse(SuggestionGuard.readsAsList("Thanks for the update. I'll send it to "))
        XCTAssertFalse(SuggestionGuard.readsAsList("Hi Tom,\n\nI read it.\nCan you forward it to "))
        XCTAssertFalse(SuggestionGuard.readsAsList("We discussed the roadmap for the next quarter and agreed to talk to "))
        XCTAssertTrue(SuggestionGuard.readsAsTitle(["Weekly", "Sync"]))
        XCTAssertTrue(SuggestionGuard.readsAsTitle(["-", "Team", "Lunch", "at", "Mario's"]))
        XCTAssertFalse(SuggestionGuard.readsAsTitle(["Lunch"]))
        XCTAssertFalse(SuggestionGuard.readsAsTitle(["Buy", "a", "birthday", "present"]))
        XCTAssertFalse(SuggestionGuard.readsAsTitle(["Call", "Mom", "about"]))
        XCTAssertTrue(SuggestionGuard.isListItem("• milk"))
        XCTAssertTrue(SuggestionGuard.isListItem("  - milk"))
        XCTAssertTrue(SuggestionGuard.isListItem("12) milk"))
        XCTAssertTrue(SuggestionGuard.isListItem("a) milk"))
        XCTAssertTrue(SuggestionGuard.isListItem("[x] milk"))
        XCTAssertFalse(SuggestionGuard.isListItem("-milk"))
        XCTAssertFalse(SuggestionGuard.isListItem("2026 was a good year"))
        XCTAssertFalse(SuggestionGuard.isListItem("A. Smith wrote"))
        XCTAssertFalse(SuggestionGuard.isListItem(""))
    }
}

extension InferenceCaretPositionTests {
    func testMidLineLimitsAreLowerButNothingShowsAtASentenceStart() {
        let defaults = SuggestionPolicy.Thresholds.default
        func threshold(_ kind: CaretPosition.Kind, newWord: Bool = true, _ thresholds: SuggestionPolicy.Thresholds = .default) -> Float {
            SuggestionPolicy(thresholds: thresholds, position: .init(kind: kind, midLine: true), scored: true, userCap: 4)
                .firstWordThreshold(startsNewWord: newWord)
        }
        XCTAssertEqual(defaults.midLineSilent, [.sentenceStart])
        XCTAssertNotNil(defaults.midLineFit, "lower limits only with the fit check")
        XCTAssertEqual(threshold(.sentenceStart), .infinity, "nothing, on purpose")
        XCTAssertEqual(threshold(.midWord, newWord: true), defaults.afterWord + defaults.midLineExtra, accuracy: 1e-6)
        XCTAssertEqual(threshold(.afterClause), defaults.afterClause + defaults.midLineExtra, accuracy: 1e-6)
        XCTAssertEqual(threshold(.afterSpace), defaults.afterSpace + defaults.midLineExtra, accuracy: 1e-6)
        XCTAssertEqual(threshold(.midWord, newWord: false), defaults.midWord + defaults.midLineExtra, accuracy: 1e-6)
        for kind in [CaretPosition.Kind.afterSpace, .afterClause] {
            XCTAssertLessThan(threshold(kind), 1, "\(kind): a sure enough word can show mid-line")
        }
        let atEnd = SuggestionPolicy(thresholds: defaults, position: .init(kind: .sentenceStart, midLine: false), scored: true, userCap: 4)
        XCTAssertEqual(atEnd.firstWordThreshold(startsNewWord: true), defaults.sentenceStart, "only mid-line")
        XCTAssertEqual(threshold(.sentenceStart, .permissive), 0, "the shadow run still lets everything through")
        XCTAssertEqual(threshold(.midWord, newWord: true, .permissive), 0)
    }

    func testMidLineNothingIsShownAtASentenceStart() {
        func shown(_ prefix: String, suffix: String, _ pieces: [(String, Float)]) -> String {
            var request = CompletionRequest(prefix: prefix, suffix: suffix, context: nil, vocabulary: [], maxWords: 4,
                                            appName: "Mail", writerName: "")
            request.language = .english
            var filter = ContinuationFilter(request: request, scored: true)
            var text = ""
            for (piece, p) in pieces { text += filter.feed(piece, score: TokenScore(p: p, margin: 0.9)).text }
            return text + filter.finish(endOfText: false).text
        }
        XCTAssertEqual(shown("Thanks for the update. ", suffix: "talk soon", [("We", 0.99), (" can", 0.99)]), "")
        XCTAssertEqual(shown("Please send me the ", suffix: "report by Friday.", [("final", 0.9), (" version", 0.3)]), "final",
                       "after a space, a sure word still shows mid-line")
        XCTAssertEqual(shown("Please send me the rep", suffix: " by Friday.", [("ort", 0.99)]), "ort",
                       "the end of the word being typed still shows mid-line")
    }
}

extension InferenceDanglingListTests {
    func testItalianAndSpanishHaveTheirOwnLists() {
        let italian = SuggestionPolicy.danglingWords(for: .italian)
        let spanish = SuggestionPolicy.danglingWords(for: .spanish)
        XCTAssertTrue(italian.isSuperset(of: ["il", "la", "lo", "di", "del", "per", "con", "e", "a", "che", "un", "una"]))
        XCTAssertTrue(spanish.isSuperset(of: ["el", "la", "los", "de", "del", "para", "por", "con", "y", "a", "que", "un", "una"]))
        XCTAssertFalse(italian.contains("the"), "no longer the English list")
        XCTAssertFalse(spanish.contains("with"))
    }

    func testMoreWordsLeaveACutSuggestionHanging() {
        let english = SuggestionPolicy.danglingWords(for: .english)
        for word in ["not", "each", "every", "its", "their", "very", "were", "until", "unless", "whether"] {
            XCTAssertTrue(english.contains(word), word)
        }
        XCTAssertTrue(SuggestionPolicy.danglingWords(for: .french).isSuperset(of: ["concernant", "par", "chez", "cette", "ses", "ou"]))
        XCTAssertTrue(SuggestionPolicy.danglingWords(for: .german).isSuperset(of: ["zum", "beim", "oder", "sobald", "obwohl"]))
        XCTAssertTrue(SuggestionPolicy.danglingWords(for: nil).isSuperset(of: ["not", "concernant", "zum"]))
    }

    /// The longer lists only trim: the lower bar for the word after a function word stays with the lists it was
    /// tuned with.
    func testOnlyTheTunedListsLowerTheNextWordBar() {
        XCTAssertEqual(SuggestionPolicy.relaxingWords(for: .english), SuggestionPolicy.danglingEnglish)
        XCTAssertEqual(SuggestionPolicy.relaxingWords(for: .german), SuggestionPolicy.danglingGerman)
        XCTAssertEqual(SuggestionPolicy.relaxingWords(for: .french), SuggestionPolicy.danglingFrench)
        XCTAssertEqual(SuggestionPolicy.relaxingWords(for: .italian), SuggestionPolicy.danglingEnglish, "as in 0.4.0")
        XCTAssertEqual(SuggestionPolicy.relaxingWords(for: .spanish), SuggestionPolicy.danglingEnglish, "as in 0.4.0")
        XCTAssertEqual(SuggestionPolicy.relaxingWords(for: nil), SuggestionPolicy.shortFunctionWords)
        for language in [WritingLanguage.english, .german, .french, .italian, .spanish] {
            XCTAssertTrue(SuggestionPolicy.relaxingWords(for: language).isDisjoint(with: ["not", "each", "zum", "oder", "concernant", "ce", "il"]),
                          language.rawValue)
        }

        func shown(_ prefix: String, _ language: WritingLanguage, _ pieces: [(String, Float)]) -> String {
            var request = CompletionRequest(prefix: prefix, suffix: "", context: nil, vocabulary: [], maxWords: 4, appName: "Notes",
                                            writerName: "")
            request.language = language
            var filter = ContinuationFilter(request: request, scored: true)
            var text = ""
            for (piece, p) in pieces { text += filter.feed(piece, score: TokenScore(p: p, margin: 0.3)).text }
            return text + filter.finish(endOfText: false).text
        }
        XCTAssertEqual(shown("Honestly I'm ", .english, [("not", 0.95), (" sure", 0.60), (" yet", 0.30)]), "",
                       "\"sure\" needs 0.85, and \"not\" alone dangles")
        XCTAssertEqual(shown("Wir gehen nachher ", .german, [("zum", 0.95), (" Italiener", 0.56), (" oder", 0.30)]), "")
        XCTAssertEqual(shown("Can you send me ", .english, [("the", 0.95), (" report", 0.60), (" by", 0.30)]), "the report",
                       "after \"the\" the bar is still lower")
        XCTAssertEqual(shown("Wir gehen nachher ", .german, [("zu", 0.95), (" Mario", 0.56), (" oder", 0.30)]), "zu Mario")
    }

    /// Words a phrase may well end on stay off the lists: in their own language, and while the language is unknown
    /// (short German and Swiss German texts: "bin gleich da", "frög mi", "ich gseh di", "hast du was").
    func testWordsThatEndPhrasesStay() {
        let lists: [(WritingLanguage?, [String])] = [
            (.english, ["was", "one", "it", "them", "more", "too", "some", "any", "son", "ton"]),
            (.german, ["du", "da", "nicht", "sehr", "ohne", "falls", "sein", "ich", "was"]),
            (.french, ["son", "ton", "pas", "si", "moi", "ne"]),
            (.italian, ["su", "mai", "uno", "the"]),
            (.spanish, ["si", "tu", "no", "uno", "the"]),
            (nil, ["da", "di", "mi", "si", "se", "i", "o", "u", "was", "falls", "son", "ton", "sehr", "ou", "par", "ma", "ta"]),
        ]
        for (language, words) in lists {
            let dangling = SuggestionPolicy.danglingWords(for: language)
            for word in words { XCTAssertFalse(dangling.contains(word), "\(language?.rawValue ?? "unknown"): \(word)") }
        }
    }

    /// A chat reply may still be joined to the longer words ("not" + "hing"), as before.
    func testOnlyShortFunctionWordsBlockJoining() {
        XCTAssertTrue(SuggestionPolicy.shortFunctionWords.isSuperset(of: ["for", "the", "und", "de", "un"]))
        for word in ["not", "its", "every", "per", "par", "ce", "ins", "ob", "con", "del", "una"] {
            XCTAssertFalse(SuggestionPolicy.shortFunctionWords.contains(word), word)
        }
    }
}

extension InferenceDanglingWordTests {
    func testCutSuggestionsDoNotEndOnTheNewWords() {
        func cut(_ prefix: String, _ language: WritingLanguage?, _ pieces: [String], maxWords: Int) -> String {
            var f = filter(prefix, language: language, maxWords: maxWords)
            var text = ""
            for piece in pieces {
                let output = f.feed(piece)
                text += output.text
                if output.isFinished { return text }
            }
            return text + f.finish(endOfText: false).text
        }
        XCTAssertEqual(cut("It is ", .english, ["really", " not", " clear"], maxWords: 2), "really")
        XCTAssertEqual(cut("The checkout process was confusing because ", .english, ["the", " steps", " were", " not"],
                           maxWords: 3), "the steps", "\"were\" dangles like \"are\"")
        XCTAssertEqual(cut("Pay the rent on the first day of ", .english, ["each", " month"], maxWords: 1), "")
        XCTAssertEqual(cut("Je te réponds ", .french, ["concernant", " ta", " demande"], maxWords: 2), "")
        XCTAssertEqual(cut("Ti scrivo ", .italian, ["per", " chiederti", " il", " numero"], maxWords: 3), "per chiederti")
        XCTAssertEqual(cut("Te escribo ", .spanish, ["para", " pedirte", " el", " número"], maxWords: 3), "para pedirte")
        XCTAssertEqual(cut("Wir treffen uns ", .german, ["zum", " Mittagessen", " oder", " so"], maxWords: 3), "zum Mittagessen")
    }

    func testASuggestionTheModelEndedMayEndOnThem() {
        var hope = filter("Are you coming? I hope ", language: .english, maxWords: 4)
        XCTAssertEqual(hope.feed("not").text + hope.finish(endOfText: true).text, "not")
        var each = filter("They cost five francs ", language: .english, maxWords: 4)
        XCTAssertEqual(each.feed("each").text + each.finish(endOfText: true).text, "each")
    }
}
