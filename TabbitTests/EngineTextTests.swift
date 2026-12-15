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
}

final class EngineSuggestionProgressTests: XCTestCase {
    func testTypingMatchingCharactersConsumesThem() {
        var progress = SuggestionProgress(text: "me is Alex.")
        XCTAssertTrue(progress.consumeTyped("m"))
        XCTAssertTrue(progress.consumeTyped("e "))
        XCTAssertEqual(progress.remaining, "is Alex.")
        XCTAssertFalse(progress.consumeTyped("I"), "matching is case-sensitive")
        XCTAssertFalse(progress.consumeTyped(""))
        XCTAssertEqual(progress.remaining, "is Alex.")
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
        XCTAssertEqual(KeyPolicy.plan(for: .acceptWord, showing: typo), .acceptNextWord)
    }

    func testNothingIsSwallowedWithoutASuggestion() {
        let intents: [KeyIntent] = [.acceptWord, .acceptAll, .escape, .shortcut, .deleteBackward, .text("a"), .other]
        for intent in intents {
            XCTAssertEqual(KeyPolicy.plan(for: intent, showing: nil).decision, .passThrough)
            XCTAssertEqual(KeyPolicy.plan(for: intent, showing: ShownSuggestion(remaining: "", isTypo: false)).decision, .passThrough)
        }
        XCTAssertEqual(KeyPolicy.plan(for: .text("a"), showing: nil), .restart)
        XCTAssertEqual(KeyPolicy.plan(for: .shortcut, showing: nil), .dismiss, "⌘ keys never trigger a request")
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

    func testTextComparisonsTolerateSubstitutedCharacters() {
        XCTAssertTrue(TextRules.text("It\u{2019}s\u{00A0}", endsWith: "'s "))
        XCTAssertFalse(TextRules.text("abc", endsWith: "abcd"))
        XCTAssertTrue(TextRules.sameEnding(String(repeating: "x", count: 100) + "end", "y" + String(repeating: "x", count: 100) + "end"))
        XCTAssertFalse(TextRules.sameEnding("My na", "My nam"))
    }
}
