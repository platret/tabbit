import AppKit
import XCTest
@testable import Tabbit

final class EngineWordChunkerTests: XCTestCase {
    func testChunksAreLeadingSpaceWordAndAttachedPunctuation() {
        XCTAssertEqual(WordChunker.nextChunk(of: "me is Alex."), "me")
        XCTAssertEqual(WordChunker.nextChunk(of: " is Alex."), " is")
        XCTAssertEqual(WordChunker.nextChunk(of: " Alex."), " Alex.")
        XCTAssertEqual(WordChunker.nextChunk(of: "  hello, world"), "  hello,")
        XCTAssertEqual(WordChunker.nextChunk(of: " e-mail, please"), " e-mail,")
        XCTAssertEqual(WordChunker.nextChunk(of: " (see note)"), " (see")
        XCTAssertEqual(WordChunker.nextChunk(of: " don't stop"), " don't")
        XCTAssertEqual(WordChunker.nextChunk(of: "\n next"), "\n next")
    }

    func testWhitespaceOnlyAndEmptyTextAreReturnedWhole() {
        XCTAssertEqual(WordChunker.nextChunk(of: ""), "")
        XCTAssertEqual(WordChunker.nextChunk(of: "   "), "   ")
    }

    func testNonLatinScriptsWithSpaces() {
        XCTAssertEqual(WordChunker.nextChunk(of: " привет мир"), " привет")
        XCTAssertEqual(WordChunker.nextChunk(of: "مرحبا بالعالم"), "مرحبا")
        XCTAssertEqual(WordChunker.nextChunk(of: " 👋🏽 hi"), " 👋🏽")
    }

    func testScriptsWithoutSpacesAreSplitIntoWords() {
        let text = "今日は良い天気です。"
        var rest = Substring(text)
        var chunks: [Substring] = []
        while !rest.isEmpty {
            let chunk = WordChunker.nextChunk(of: rest)
            XCTAssertFalse(chunk.isEmpty)
            chunks.append(chunk)
            rest = rest[chunk.endIndex...]
        }
        XCTAssertGreaterThan(chunks.count, 2, "a Japanese sentence must not be accepted in one piece")
        XCTAssertEqual(chunks.joined(), text)
        XCTAssertTrue(chunks.last?.hasSuffix("。") ?? false, "the full stop stays with the last word")
    }

    func testWordCount() {
        XCTAssertEqual(WordChunker.wordCount("me is Alex."), 3)
        XCTAssertEqual(WordChunker.wordCount(" Alex."), 1)
        XCTAssertEqual(WordChunker.wordCount(""), 0)
        XCTAssertEqual(WordChunker.wordCount("  \n "), 0)
    }

    // MARK: Through the sentence end (→)

    private func sentence(_ text: String) -> Substring {
        WordChunker.throughSentenceEnd(of: text)
    }

    func testThroughSentenceEndStopsAfterTheFirstSentence() {
        XCTAssertEqual(sentence(" Thanks for your help. See you soon."), " Thanks for your help.")
        XCTAssertEqual(sentence(" See you soon."), " See you soon.", "the second → takes the next sentence")
        XCTAssertEqual(sentence(" Is it ready? Let me know."), " Is it ready?")
        XCTAssertEqual(sentence(" Wow!! That's great."), " Wow!!", "a run of enders")
        XCTAssertEqual(sentence(" Really?! No way."), " Really?!")
        XCTAssertEqual(sentence(" Thanks for your help.\nBest, Alex"), " Thanks for your help.")
        XCTAssertEqual(sentence(". Next one."), ".")
    }

    func testThroughSentenceEndKeepsClosingMarks() {
        XCTAssertEqual(sentence(" He said \"yes.\" Then he left."), " He said \"yes.\"")
        XCTAssertEqual(sentence(" (see above.) Next"), " (see above.)")
        XCTAssertEqual(sentence(" Er sagte „Ja.“ Dann"), " Er sagte „Ja.“")
        XCTAssertEqual(sentence(" Il a dit « Oui.\u{00A0}» Puis"), " Il a dit « Oui.\u{00A0}»", "a no-break space before »")
        XCTAssertEqual(sentence(" Il a dit « Oui.\u{202F}» Puis"), " Il a dit « Oui.\u{202F}»")
        XCTAssertEqual(sentence(" Oui.\u{00A0}Puis"), " Oui.", "a no-break space alone ends the sentence like a space")
        XCTAssertEqual(sentence(" Er sagte ‹Ja.› Dann ging er. Ende"), " Er sagte ‹Ja.›", "Swiss single guillemets")
        XCTAssertEqual(sentence(" Er sagte ›Ja.‹ Dann ging er. Ende"), " Er sagte ›Ja.‹")
        XCTAssertEqual(sentence(" Er sagte ‚Ja.‘ Dann ging er. Ende"), " Er sagte ‚Ja.‘", "German single quotes")
        XCTAssertEqual(sentence(" He said ‘yes.’ Then"), " He said ‘yes.’")
    }

    func testThroughSentenceEndNeverSplitsDecimalsOrLinks() {
        XCTAssertEqual(sentence(" the price is 3.5 francs. Thanks"), " the price is 3.5 francs.")
        XCTAssertEqual(sentence(" see tabbit.app/help for details. Bye"), " see tabbit.app/help for details.")
        XCTAssertEqual(sentence(" Version 2.0 is out. Next"), " Version 2.0 is out.")
    }

    func testThroughSentenceEndStopsAtAbbreviations() {
        // No abbreviation list (they already end model suggestions): one more → takes the rest.
        XCTAssertEqual(sentence(" Dr. Meier will call."), " Dr.")
        XCTAssertEqual(sentence(" Meier will call."), " Meier will call.")
        XCTAssertEqual(sentence(" e.g. the blue one."), " e.g.")
        XCTAssertEqual(sentence(" z. B. morgen."), " z.")
    }

    func testThroughSentenceEndTreatsEllipsesAsAnEnd() {
        XCTAssertEqual(sentence(" Well… maybe later."), " Well…")
        XCTAssertEqual(sentence(" I see... That works."), " I see...")
    }

    func testThroughSentenceEndWithoutAnEndTakesEverything() {
        XCTAssertEqual(sentence(" Thanks for your help"), " Thanks for your help")
        XCTAssertEqual(sentence("   "), "   ")
        XCTAssertEqual(sentence(""), "")
    }

    func testThroughSentenceEndInScriptsWithoutSpaces() {
        XCTAssertEqual(sentence("今日は良い天気です。明日も"), "今日は良い天気です。")
        XCTAssertEqual(sentence("本当？うん"), "本当？")
    }
}

final class EngineSuggestionProgressTests: XCTestCase {
    func testTypingMatchingCharactersConsumesThem() {
        var progress = SuggestionProgress(text: "me is Alex.")
        XCTAssertTrue(progress.consumeTyped("m"))
        XCTAssertTrue(progress.consumeTyped("e "))
        XCTAssertEqual(progress.remaining, "is Alex.")
        XCTAssertFalse(progress.consumeTyped("x"))
        XCTAssertFalse(progress.consumeTyped(""))
        XCTAssertEqual(progress.remaining, "is Alex.")
    }

    func testTypingThroughIgnoresQuotesAndLetterCaseAndKeepsWhatWasTyped() {
        var progress = SuggestionProgress(text: "The team’s plan")
        XCTAssertTrue(progress.consumeTyped("t"), "a small letter for a capital")
        XCTAssertEqual(progress.consumed, "t", "what the field shows")
        XCTAssertEqual(progress.remaining, "he team’s plan")
        XCTAssertTrue(progress.consumeTyped("he team"))
        XCTAssertTrue(progress.consumeTyped("'"), "a straight apostrophe for a curly one")
        XCTAssertEqual(progress.consumed, "the team'")
        XCTAssertEqual(progress.remaining, "s plan")
        XCTAssertTrue(progress.extend(to: "The team’s plan for"), "the stream goes on from what was typed")
        XCTAssertEqual(progress.text, "the team's plan for")
        XCTAssertFalse(progress.extend(to: "The club’s plan for"))
        XCTAssertEqual(progress.text, "the team's plan for")

        var quoted = SuggestionProgress(text: "\"Yes\" and")
        XCTAssertTrue(quoted.consumeTyped("\u{201C}"), "a curly quote for a straight one")
        XCTAssertEqual(quoted.remaining, "Yes\" and")
    }

    func testLetterCaseMayOnlyDifferWhereTheWordWouldStillReadRight() {
        XCTAssertTrue(SuggestionProgress.continues("Meeting at noon", with: "m"))
        XCTAssertTrue(SuggestionProgress.continues("I think", with: "i"), "nothing more of that word to add")
        XCTAssertFalse(SuggestionProgress.continues("is Alex.", with: "I"), "a capital for a small letter: another word")
        XCTAssertFalse(SuggestionProgress.continues("it was late", with: "I"))
        XCTAssertFalse(SuggestionProgress.continues("the meeting", with: "T"), "most likely a name")
        XCTAssertFalse(SuggestionProgress.continues("is", with: "iS"))
        XCTAssertFalse(SuggestionProgress.continues("USA today", with: "u"), "it would leave \"uSA\"")
        XCTAssertFalse(SuggestionProgress.continues("McKinsey", with: "m"))
        XCTAssertTrue(SuggestionProgress.continues("USA today", with: "U"))
        XCTAssertTrue(SuggestionProgress.continues("USA today", with: "US"))
        XCTAssertFalse(SuggestionProgress.continues("is", with: "is "), "longer than the suggestion")
        XCTAssertFalse(SuggestionProgress.continues("is", with: "x"))
        XCTAssertFalse(SuggestionProgress.continues("is", with: ""))
    }

    func testTakingChunksAndTheRest() {
        var progress = SuggestionProgress(text: "me is Alex.")
        XCTAssertEqual(progress.takeNextChunk(), "me")
        XCTAssertEqual(progress.takeNextChunk(), " is")
        XCTAssertEqual(progress.consumed, "me is")
        XCTAssertEqual(progress.takeRest(), " Alex.")
        XCTAssertTrue(progress.remaining.isEmpty)
        XCTAssertEqual(progress.takeNextChunk(), "")
    }

    func testTakingThroughTheSentenceEnd() {
        var progress = SuggestionProgress(text: "me is Alex. Nice to meet you.")
        XCTAssertEqual(progress.takeThroughSentenceEnd(), "me is Alex.")
        XCTAssertEqual(progress.remaining, " Nice to meet you.")
        XCTAssertEqual(progress.takeThroughSentenceEnd(), " Nice to meet you.")
        XCTAssertTrue(progress.remaining.isEmpty)
        XCTAssertEqual(progress.takeThroughSentenceEnd(), "")
        XCTAssertTrue(progress.giveBack(" Nice to meet you."), "undo works for a sentence like for a word")
        XCTAssertEqual(progress.remaining, " Nice to meet you.")
        XCTAssertEqual(progress.consumed, "me is Alex.")
    }

    func testStreamingExtendsOnlyConsistentText() {
        var progress = SuggestionProgress(text: "me")
        XCTAssertEqual(progress.takeNextChunk(), "me")
        XCTAssertTrue(progress.extend(to: "me is"))
        XCTAssertEqual(progress.remaining, " is")
        XCTAssertFalse(progress.extend(to: "my is"))
        XCTAssertEqual(progress.text, "me is")
    }
}

final class EngineCompletionCleanerTests: XCTestCase {
    private func clean(_ raw: String, prefix: String = "My na", suffix: String = "", maxWords: Int? = nil) -> CompletionCleaner.Cleaned? {
        CompletionCleaner.clean(raw, prefix: prefix, suffix: suffix, maxWords: maxWords)
    }

    func testTextWithHiddenCharactersIsTurnedDown() {
        for hidden in ["\u{202E}", "\u{2066}", "\u{200B}", "\u{2060}", "\u{FEFF}", "\u{E0041}", "\u{1B}"] {
            XCTAssertNil(clean("me is\(hidden) Alex."), hidden.unicodeScalars.map { String($0.value, radix: 16) }.joined())
        }
        for normal in ["me 👩‍💻", "me 🏴󠁧󠁢󠁥󠁮󠁧󠁿", "me می‌خواهم", "me\nis"] { XCTAssertNotNil(clean(normal), normal) }
    }

    func testKeepsWordContinuationAndLeadingSpaceAfterAWord() {
        XCTAssertEqual(clean("me is Alex."), .init(text: "me is Alex.", isFinal: false))
        XCTAssertEqual(clean(" there", prefix: "Hello"), .init(text: " there", isFinal: false))
    }

    func testAvoidsDoubleSpaces() {
        XCTAssertEqual(clean(" there", prefix: "Hello ")?.text, "there")
        XCTAssertEqual(clean("a  b\t\tc", prefix: "")?.text, "a b c")
    }

    /// Learned phrases do not come through a `ContinuationFilter`, so the cleaner caps them.
    func testTrimsPhrasesToTheWordLimitAndMarksItFinal() {
        XCTAssertEqual(clean(" one two three four", prefix: "x", maxWords: 2), .init(text: " one two", isFinal: true))
        XCTAssertEqual(clean(" one two", prefix: "x", maxWords: 2), .init(text: " one two", isFinal: false),
                       "the last word may still be growing")
        XCTAssertEqual(clean(" one two ", prefix: "x", maxWords: 2), .init(text: " one two", isFinal: false))
    }

    func testModelOutputIsNotCutAgain() {
        // Line breaks and word limits are the backend filter's job; the cleaner leaves model output whole.
        XCTAssertEqual(clean(" one two three four five six seven", prefix: "x"),
                       .init(text: " one two three four five six seven", isFinal: false))
        XCTAssertEqual(clean(" ok ", prefix: "x"), .init(text: " ok", isFinal: false))
    }

    func testDropsEmptyAndWhitespaceOnlyResults() {
        XCTAssertNil(clean(""))
        XCTAssertNil(clean("   "))
    }

    func testDropsTextThatOnlyRepeatsWhatFollowsTheCaret() {
        XCTAssertNil(clean(" world", prefix: "Hello", suffix: " world, again"))
        XCTAssertEqual(clean(" there", prefix: "Hello", suffix: " world")?.text, " there")
    }
}

final class EngineKeyPolicyTests: XCTestCase {
    func testAPlainNumberTakesAListedRowUnlessTheSuggestionGoesOnWithIt() {
        func plan(_ number: Int, _ remaining: Substring, listed: Int) -> KeyPlan {
            KeyPolicy.plan(for: .text(String(number)), showing: ShownSuggestion(remaining: remaining, isTypo: false, choiceCount: listed),
                           plainChoice: number - 1)
        }
        XCTAssertEqual(plan(1, "me is", listed: 3), .acceptChoice(0))
        XCTAssertEqual(plan(3, "me is", listed: 3), .acceptChoice(2))
        XCTAssertEqual(plan(4, "me is", listed: 3), .restart)
        XCTAssertEqual(plan(1, "me is", listed: 0), .restart)
        XCTAssertEqual(plan(1, "10 people", listed: 3), .advance("1"))
        XCTAssertEqual(KeyPolicy.plan(for: .text("1"), showing: nil, plainChoice: 0), .restart)
    }

    func testWhichKeysStandForARow() {
        func stroke(_ characters: String?, code: UInt16 = 0, _ modifiers: NSEvent.ModifierFlags = []) -> KeyStroke {
            KeyStroke(keyCode: code, characters: characters, modifiers: modifiers, isRepeat: false)
        }
        XCTAssertEqual((1...9).map { KeyClassifier.plainChoiceIndex(of: stroke(String($0))) }, Array(0...8))
        XCTAssertNil(KeyClassifier.plainChoiceIndex(of: stroke("2"), isVoiceOverOn: true))
        for other in ["0", "10", "a", "é", ""] { XCTAssertNil(KeyClassifier.plainChoiceIndex(of: stroke(other))) }
        for held: NSEvent.ModifierFlags in [.command, .control, .option] {
            XCTAssertNil(KeyClassifier.plainChoiceIndex(of: stroke("1", code: 18, held)))
        }
        // ⌃ goes by position, whatever the key types.
        let row: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        XCTAssertEqual(row.map { KeyClassifier.choiceIndex(of: stroke("&", code: $0, .control)) }, Array(0...8))
        XCTAssertNil(KeyClassifier.choiceIndex(of: stroke("1", code: 18)))
    }

    private func key(_ characters: String?, code: UInt16 = 0, _ modifiers: NSEvent.ModifierFlags = []) -> KeyStroke {
        KeyStroke(keyCode: code, characters: characters, modifiers: modifiers, isRepeat: false)
    }

    private func intent(_ stroke: KeyStroke) -> KeyIntent {
        KeyClassifier.intent(of: stroke, acceptWord: .tab, acceptAll: .grave)
    }

    func testClassification() {
        XCTAssertEqual(intent(key("\t", code: 48)), .acceptWord)
        XCTAssertEqual(intent(key("`", code: 50)), .acceptAll)
        XCTAssertEqual(intent(key("\t", code: 48, .shift)), .other, "⇧Tab is not the accept key")
        XCTAssertEqual(intent(key("\u{1b}", code: 53)), .escape)
        XCTAssertEqual(intent(key("\u{7f}", code: 51)), .deleteBackward)
        XCTAssertEqual(intent(key("c", code: 8, .command)), .shortcut)
        XCTAssertEqual(intent(key("a", code: 0, .control)), .shortcut)
        XCTAssertEqual(intent(key("A", code: 0, .shift)), .text("A"))
        XCTAssertEqual(intent(key("é", code: 14, .option)), .text("é"))
        XCTAssertEqual(intent(key(" ", code: 49)), .text(" "))
        XCTAssertEqual(intent(key("\u{F702}", code: 123)), .other, "arrow keys")
        XCTAssertEqual(intent(key("\r", code: 36)), .other)
        XCTAssertEqual(intent(key(nil, code: 122)), .other)
    }

    func testCustomAcceptKeysWithModifiers() {
        let optionTab = KeyCombo(keyCode: 48, modifiers: NSEvent.ModifierFlags.option.rawValue)
        let stroke = key("\t", code: 48, [.option, .capsLock])
        XCTAssertEqual(KeyClassifier.intent(of: stroke, acceptWord: optionTab, acceptAll: .grave), .acceptWord)
        XCTAssertEqual(KeyClassifier.intent(of: key("\t", code: 48), acceptWord: optionTab, acceptAll: .grave), .other)
    }

    func testWithSuggestionShowing() {
        let shown = ShownSuggestion(remaining: "me is", isTypo: false)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptWord, showing: shown), .acceptNextWord)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptAll, showing: shown), .acceptAll)
        XCTAssertEqual(KeyPolicy.plan(for: .text("m"), showing: shown), .advance("m"))
        XCTAssertEqual(KeyPolicy.plan(for: .text("x"), showing: shown), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .escape, showing: shown), .dismiss)
        XCTAssertEqual(KeyPolicy.plan(for: .shortcut, showing: shown), .dismiss)
        XCTAssertEqual(KeyPolicy.plan(for: .deleteBackward, showing: shown), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .other, showing: shown), .restart)
        XCTAssertEqual(KeyPlan.acceptNextWord.decision, .swallow)
        XCTAssertEqual(KeyPlan.acceptAll.decision, .swallow)
    }

    func testTypingNeverAdvancesATypoFix() {
        let typo = ShownSuggestion(remaining: "the ", isTypo: true)
        XCTAssertEqual(KeyPolicy.plan(for: .text("t"), showing: typo), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .text("T"), showing: typo), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptWord, showing: typo), .acceptNextWord)
    }

    func testTypingThroughToleratesQuotesAndLetterCase() {
        let shown = ShownSuggestion(remaining: "The team’s", isTypo: false)
        XCTAssertEqual(KeyPolicy.plan(for: .text("t"), showing: shown), .advance("t"))
        XCTAssertEqual(KeyPolicy.plan(for: .text("x"), showing: shown), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .text("T"), showing: ShownSuggestion(remaining: "the team’s", isTypo: false)),
                       .restart, "a capital for a small letter is another word")
        let apostrophe = ShownSuggestion(remaining: "’s fine", isTypo: false)
        XCTAssertEqual(KeyPolicy.plan(for: .text("'"), showing: apostrophe), .advance("'"))
        let straight = ShownSuggestion(remaining: "\"Yes\"", isTypo: false)
        XCTAssertEqual(KeyPolicy.plan(for: .text("\u{201C}"), showing: straight), .advance("\u{201C}"))
        XCTAssertEqual(KeyPolicy.plan(for: .text("u"), showing: ShownSuggestion(remaining: "USA", isTypo: false)), .restart,
                       "a lower-case letter would leave \"uSA\"")
        XCTAssertEqual(KeyPolicy.plan(for: .text("e"), showing: ShownSuggestion(remaining: "é", isTypo: false)), .restart,
                       "accents are letters of their own")
    }

    func testNothingIsSwallowedWithoutASuggestion() {
        let intents: [KeyIntent] = [.acceptWord, .acceptAll, .escape, .shortcut, .deleteBackward, .text("a"), .other,
                                    .acceptSentence, .acceptWordAtLineEnd]
        for intent in intents {
            XCTAssertEqual(KeyPolicy.plan(for: intent, showing: nil).decision, .passThrough)
            XCTAssertEqual(KeyPolicy.plan(for: intent, showing: ShownSuggestion(remaining: "", isTypo: false)).decision, .passThrough)
        }
        XCTAssertEqual(KeyPolicy.plan(for: .text("a"), showing: nil), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .shortcut, showing: nil), .dismiss, "⌘ keys never trigger a request")
    }

    // MARK: Arrows

    private let arrowCode: UInt16 = 124
    /// A real → key-down carries the numeric pad and Fn flags.
    private let arrowFlags: NSEvent.ModifierFlags = [.numericPad, .function]

    private func arrowIntent(_ modifiers: NSEvent.ModifierFlags, arrowAccepts: Bool = true, code: UInt16 = 124,
                             acceptWord: KeyCombo = .tab, acceptAll: KeyCombo = .grave) -> KeyIntent {
        KeyClassifier.intent(of: key(code == 123 ? "\u{F702}" : "\u{F703}", code: code, modifiers),
                             acceptWord: acceptWord, acceptAll: acceptAll, arrowAccepts: arrowAccepts)
    }

    func testArrowClassification() {
        XCTAssertEqual(arrowIntent([]), .acceptSentence)
        XCTAssertEqual(arrowIntent(arrowFlags), .acceptSentence)
        XCTAssertEqual(arrowIntent([.option]), .acceptWordAtLineEnd)
        XCTAssertEqual(arrowIntent(arrowFlags.union(.option)), .acceptWordAtLineEnd)
        XCTAssertEqual(arrowIntent([.shift]), .other, "⇧→ selects")
        XCTAssertEqual(arrowIntent(arrowFlags.union([.option, .shift])), .other, "⌥⇧→ selects a word")
        XCTAssertEqual(arrowIntent([.command]), .shortcut)
        XCTAssertEqual(arrowIntent(arrowFlags.union(.control)), .shortcut)
        XCTAssertEqual(arrowIntent(arrowFlags, code: 123), .other, "← is never an accept")
        XCTAssertEqual(arrowIntent(arrowFlags.union(.option), code: 123), .other)
        XCTAssertEqual(arrowIntent(arrowFlags, arrowAccepts: false), .other)
        XCTAssertEqual(arrowIntent(arrowFlags.union(.option), arrowAccepts: false), .other)
        XCTAssertEqual(intent(key("\u{F703}", code: 124)), .other, "off unless asked for")
    }

    func testRemappedAcceptKeysWinOverTheArrows() {
        let rightArrow = KeyCombo(keyCode: 124, modifiers: 0)
        let optionRightArrow = KeyCombo(keyCode: 124, modifiers: NSEvent.ModifierFlags.option.rawValue)
        XCTAssertEqual(arrowIntent(arrowFlags, acceptWord: rightArrow), .acceptWord)
        XCTAssertEqual(arrowIntent(arrowFlags.union(.option), acceptAll: optionRightArrow), .acceptAll)
        XCTAssertEqual(arrowIntent(arrowFlags.union(.option), acceptWord: rightArrow), .acceptWordAtLineEnd,
                       "only the remapped combo changes meaning")
    }

    func testArrowsAcceptOnlyAtTheEndOfALine() {
        let atEnd = ShownSuggestion(remaining: "me is", isTypo: false, isAtLineEnd: true)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptSentence, showing: atEnd), .acceptSentence)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptWordAtLineEnd, showing: atEnd), .acceptNextWord)
        let midLine = ShownSuggestion(remaining: "me is", isTypo: false, isAtLineEnd: false)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptSentence, showing: midLine), .restart, "mid-line → moves the caret as always")
        XCTAssertEqual(KeyPolicy.plan(for: .acceptWordAtLineEnd, showing: midLine), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptSentence, showing: ShownSuggestion(remaining: "the ", isTypo: true, isAtLineEnd: true)),
                       .acceptSentence, "a typo fix or a shortcut is taken whole")
        XCTAssertEqual(KeyPlan.acceptSentence.decision, .swallow)
        XCTAssertEqual(KeyPolicy.plan(for: .acceptSentence, showing: atEnd, undoRequested: true), .undo)
        XCTAssertFalse(ShownSuggestion(remaining: "x", isTypo: false).isAtLineEnd, "not at a line end unless known")
    }
}

final class EngineTypedWordTrackerTests: XCTestCase {
    func testReportsWordsWhenASeparatorIsTyped() {
        var tracker = TypedWordTracker()
        XCTAssertEqual(tracker.type("H"), [])
        XCTAssertEqual(tracker.type("i"), [])
        XCTAssertEqual(tracker.type(","), ["Hi"])
        XCTAssertEqual(tracker.type(" "), [])
        XCTAssertEqual(tracker.type("it's "), ["it's"])
        XCTAssertEqual(tracker.type("well-known. "), ["well-known"])
    }

    func testDeleteBackwardAndReset() {
        var tracker = TypedWordTracker()
        _ = tracker.type("cart")
        tracker.deleteBackward()
        XCTAssertEqual(tracker.type(" "), ["car"])
        _ = tracker.type("hel")
        tracker.reset()
        XCTAssertEqual(tracker.type(" "), [])
        XCTAssertEqual(tracker.type("- "), [], "a dash alone is not a word")
    }
}

@MainActor
final class EngineRequestGateTests: XCTestCase {
    private func field(_ before: String, _ after: String = "", secure: Bool = false, app: String = "com.apple.TextEdit",
                       host: String? = nil, caret: Bool = true, selected: String = "") -> FieldSnapshot {
        FieldSnapshot(appBundleID: app, appName: "App", pid: 1, element: AXUIElementCreateApplication(1),
                      textBeforeCaret: before, textAfterCaret: after, selectedText: selected,
                      caretRect: caret ? CGRect(x: 10, y: 10, width: 1, height: 16) : nil, fieldFrame: nil,
                      fontSize: 13, isSecure: secure, browserHost: host, windowTitle: nil)
    }

    private func preferences() -> Preferences {
        Preferences(defaults: UserDefaults(suiteName: "EngineRequestGateTests-\(UUID().uuidString)")!)
    }

    func testEligibility() {
        let prefs = preferences()
        prefs.blockedSites = ["bank.example"]
        XCTAssertNil(RequestGate.eligibility(of: field("Hi"), preferences: prefs))
        XCTAssertEqual(RequestGate.eligibility(of: field("Hi", secure: true), preferences: prefs), .secureField)
        XCTAssertEqual(RequestGate.eligibility(of: field("Hi", app: "com.apple.Terminal"), preferences: prefs), .appBlocked)
        XCTAssertEqual(RequestGate.eligibility(of: field("Hi", app: Brand.bundleID), preferences: prefs), .ownApp)
        XCTAssertEqual(RequestGate.eligibility(of: field("Hi", host: "www.bank.example"), preferences: prefs), .siteBlocked)
        prefs.suggestionsEnabled = false
        XCTAssertEqual(RequestGate.eligibility(of: field("Hi"), preferences: prefs), .inactive)
    }

    func testSuggestionRules() {
        XCTAssertNil(RequestGate.suggestionRejection(for: field("My na")))
        XCTAssertNil(RequestGate.suggestionRejection(for: field("Hello ", " world")), "mid-line after a space is fine")
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("My na", caret: false)), .noCaret)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("My na", selected: "na")), .selection)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field(" \n ")), .blankPrefix)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("")), .blankPrefix)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("hel", "lo")), .midWord)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("see https://exa")), .linkOrAddress)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("mail alex@exam")), .linkOrAddress)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("open www.goo")), .linkOrAddress)
        XCTAssertEqual(RequestGate.suggestionRejection(for: field("in ~/Documents/rep.")), .linkOrAddress)
        XCTAssertNil(RequestGate.suggestionRejection(for: field("ping @alex")), "a mention is not an address")
        XCTAssertNil(RequestGate.suggestionRejection(for: field("and/or")))
    }

    func testArrowsUseTheOverlaysLineEndRule() {
        XCTAssertTrue(field("Hi", "").isKnownToBeAtLineEnd)
        XCTAssertTrue(field("Hi", "\nNext").isKnownToBeAtLineEnd)
        XCTAssertFalse(field("Hi", " world").isKnownToBeAtLineEnd)
        XCTAssertFalse(field("Hi", "x").isKnownToBeAtLineEnd)
        // Spaces after the caret make the overlay draw the mid-line pill, so → moves the caret there as always.
        for after in ["   ", "\t ", "  \nNext line"] {
            XCTAssertFalse(field("Hi", after).isCaretAtLineEnd, "the overlay draws the pill")
            XCTAssertFalse(field("Hi", after).isKnownToBeAtLineEnd, "the arrows follow the overlay")
        }
        var unreadable = field("", "")
        unreadable.isTextReadable = false
        XCTAssertFalse(unreadable.isKnownToBeAtLineEnd, "what follows the caret is unknown")
    }

    func testTextComparisonsTolerateSubstitutedCharacters() {
        XCTAssertTrue(TextRules.text("It\u{2019}s\u{00A0}", endsWith: "'s "))
        XCTAssertFalse(TextRules.text("abc", endsWith: "abcd"))
        XCTAssertTrue(TextRules.sameEnding(String(repeating: "x", count: 100) + "end", "y" + String(repeating: "x", count: 100) + "end"))
        XCTAssertFalse(TextRules.sameEnding("My na", "My nam"))
    }
}
