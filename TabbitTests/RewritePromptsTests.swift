import XCTest
@testable import Tabbit

final class RewritePromptsTests: XCTestCase {
    // MARK: Tones

    func testToneListOrderTitlesAndNumbers() {
        XCTAssertEqual(
            RewriteTone.allCases.map(\.title),
            ["Professional", "Casual", "Friendly", "Shorter", "Longer", "Fix grammar", "Simplify"]
        )
        XCTAssertEqual(RewriteTone.allCases.map(\.shortcutNumber), Array(1...7))
        for tone in RewriteTone.allCases {
            XCTAssertEqual(RewriteTone(shortcutNumber: tone.shortcutNumber), tone)
            XCTAssertNotNil(NSImage(systemSymbolName: tone.symbolName, accessibilityDescription: nil), tone.symbolName)
        }
        XCTAssertNil(RewriteTone(shortcutNumber: 0))
        XCTAssertNil(RewriteTone(shortcutNumber: 8))
    }

    // MARK: Instructions

    func testInstructionNeedsAToneOrText() {
        XCTAssertNil(RewriteInstruction(tone: nil, custom: nil))
        XCTAssertNil(RewriteInstruction(tone: nil, custom: "  \n "))
        let toneOnly = RewriteInstruction(tone: .casual, custom: "   ")
        XCTAssertEqual(toneOnly?.tone, .casual)
        XCTAssertNil(toneOnly?.custom)
        XCTAssertEqual(RewriteInstruction(tone: nil, custom: "  more formal ")?.custom, "more formal")
    }

    func testInstructionLabels() {
        XCTAssertEqual(RewriteInstruction(tone: .shorter, custom: nil)?.label, "Shorter")
        XCTAssertEqual(RewriteInstruction(tone: .shorter, custom: "no emoji")?.label, "Shorter + your note")
        XCTAssertEqual(RewriteInstruction(tone: nil, custom: "no emoji")?.label, "Your instruction")
    }

    // MARK: System prompt

    func testEverySystemPromptCarriesTheCoreRules() throws {
        for tone in RewriteTone.allCases {
            let prompt = RewritePrompts.system(for: try XCTUnwrap(RewriteInstruction(tone: tone, custom: nil)), writerName: "")
            XCTAssertTrue(prompt.contains("rewritten text only"), "\(tone) misses the output-only rule")
            XCTAssertTrue(prompt.contains("no quotation marks"), "\(tone) misses the no-quotes rule")
            XCTAssertTrue(prompt.contains("same language as the original. Never translate."), "\(tone) misses the language rule")
            XCTAssertTrue(prompt.contains("names, numbers"), "\(tone) misses the facts rule")
            XCTAssertTrue(prompt.contains("line breaks, paragraphs, lists"), "\(tone) misses the formatting rule")
            XCTAssertTrue(prompt.hasSuffix(RewritePrompts.toneTask(tone)), "\(tone) misses its task")
        }
    }

    func testToneTasksAreDistinctAndSpecific() {
        let tasks = RewriteTone.allCases.map(RewritePrompts.toneTask)
        XCTAssertEqual(Set(tasks).count, tasks.count)
        XCTAssertTrue(RewritePrompts.toneTask(.shorter).contains("half as long"))
        XCTAssertTrue(RewritePrompts.toneTask(.longer).contains("Do not invent facts"))
        XCTAssertTrue(RewritePrompts.toneTask(.fixGrammar).contains("spelling, grammar and punctuation only"))
    }

    func testCustomInstructionIsAppliedOnTopOfTheTone() throws {
        let prompt = RewritePrompts.system(for: try XCTUnwrap(RewriteInstruction(tone: .professional, custom: "mention the deadline")), writerName: "")
        let toneRange = try XCTUnwrap(prompt.range(of: RewritePrompts.toneTask(.professional)))
        let customRange = try XCTUnwrap(prompt.range(of: "mention the deadline"))
        XCTAssertLessThan(toneRange.lowerBound, customRange.lowerBound)
        XCTAssertTrue(prompt.contains("unless the user's instruction asks for another language"))
        XCTAssertFalse(prompt.contains("Never translate"))
    }

    func testCustomInstructionAlone() throws {
        let prompt = RewritePrompts.system(for: try XCTUnwrap(RewriteInstruction(tone: nil, custom: "translate to German")), writerName: "")
        XCTAssertTrue(prompt.hasSuffix("Task: Apply the user's instruction: translate to German"))
        for tone in RewriteTone.allCases {
            XCTAssertFalse(prompt.contains(RewritePrompts.toneTask(tone)))
        }
    }

    func testUserMessageWrapsTheTextVerbatim() {
        let text = "Line one\n\n- item\n- item 2"
        XCTAssertEqual(RewritePrompts.user(text: text), "Rewrite this text:\n<text>\n\(text)\n</text>")
    }

    // MARK: Token budget

    func testTokenBudgetScalesWithToneAndIsCapped() throws {
        let text = String(repeating: "word ", count: 200) // 1000 characters
        func budget(_ tone: RewriteTone?, _ custom: String? = nil) throws -> Int {
            RewritePrompts.maxTokens(forOriginal: text, instruction: try XCTUnwrap(RewriteInstruction(tone: tone, custom: custom)))
        }
        let shorter = try budget(.shorter)
        let professional = try budget(.professional)
        let longer = try budget(.longer)
        XCTAssertLessThan(shorter, professional)
        XCTAssertLessThan(professional, longer)
        XCTAssertGreaterThanOrEqual(shorter, 1000 / 4, "Shorter must still fit the whole original")
        XCTAssertGreaterThan(try budget(nil, "make it a haiku"), professional)

        XCTAssertEqual(RewritePrompts.maxTokens(forOriginal: "Hi", instruction: try XCTUnwrap(RewriteInstruction(tone: .longer, custom: nil))), 96)
        XCTAssertEqual(RewritePrompts.maxTokens(forOriginal: "Hi", instruction: try XCTUnwrap(RewriteInstruction(tone: nil, custom: "an email"))), 512,
                       "an instruction can turn two letters into a page")
        let huge = String(repeating: "a", count: RewritePrompts.maxSelectionLength)
        XCTAssertEqual(RewritePrompts.maxTokens(forOriginal: huge, instruction: try XCTUnwrap(RewriteInstruction(tone: .longer, custom: nil))), 2_048)
    }

    func testTheRequestNamesTheLanguageOfTheText() throws {
        let german = "Hoi Peter, ich kann morgen leider nicht an die Sitzung kommen, weil mein Zug ausfällt."
        let japanese = "明日の会議には電車の都合で参加できません。午後に変更してもらえますか。"
        let english = "Hey Peter, I can't make it to the meeting tomorrow because my train got cancelled."
        let professional = try XCTUnwrap(RewriteInstruction(tone: .professional, custom: nil))
        XCTAssertEqual(RewritePrompts.user(text: german, instruction: professional), "Rewrite this text in German:\n<text>\n\(german)\n</text>")
        XCTAssertTrue(RewritePrompts.user(text: japanese, instruction: professional).hasPrefix("Rewrite this text in Japanese:"))
        XCTAssertTrue(RewritePrompts.user(text: english, instruction: professional).hasPrefix("Rewrite this text:"))
        XCTAssertTrue(RewritePrompts.user(text: "Merci!", instruction: professional).hasPrefix("Rewrite this text:"), "too short to tell")
        let fixGrammar = try XCTUnwrap(RewriteInstruction(tone: .fixGrammar, custom: nil))
        XCTAssertTrue(RewritePrompts.user(text: german, instruction: fixGrammar).hasPrefix("Rewrite this text:"), "a dialect stays a dialect")

        let typed = try XCTUnwrap(RewriteInstruction(tone: nil, custom: "translate to English"))
        XCTAssertTrue(RewritePrompts.user(text: german, instruction: typed).hasPrefix("Rewrite this German text:"),
                      "an instruction may ask for another language")
        XCTAssertTrue(RewritePrompts.user(text: german, instruction: RewriteInstruction(translation: .french, custom: nil))
            .hasPrefix("Translate this text into French:"))
    }

    func testAJapaneseTextHasRoomForATokenPerCharacter() throws {
        let text = String(repeating: "明日の会議", count: 100) // 500 characters
        for tone in [RewriteTone.professional, .friendly, .longer] {
            let budget = RewritePrompts.maxTokens(forOriginal: text, instruction: try XCTUnwrap(RewriteInstruction(tone: tone, custom: nil)))
            XCTAssertGreaterThanOrEqual(budget, text.count, "\(tone)")
        }
    }

    // MARK: Translate

    func testTranslateIsTheKeyAfterTheTones() {
        XCTAssertEqual(RewritePresetKeys.number(of: .translate, in: RewritePreset.defaults), 8)
        XCTAssertEqual(RewriteTranslation.title, "Translate")
        XCTAssertNotNil(NSImage(systemSymbolName: RewriteTranslation.symbolName, accessibilityDescription: nil))
        XCTAssertEqual(WritingLanguage.allCases.map(\.nativeName), ["English", "Deutsch", "Français", "Italiano", "Español"])
    }

    func testTranslationInstructionAndLabels() {
        let german = RewriteInstruction(translation: .german, custom: nil)
        XCTAssertEqual(german.label, "Deutsch")
        XCTAssertNil(german.tone)
        XCTAssertNil(german.custom)
        XCTAssertEqual(german.translation, .german)
        let withNote = RewriteInstruction(translation: .german, custom: " use Sie ")
        XCTAssertEqual(withNote.custom, "use Sie")
        XCTAssertEqual(withNote.label, "Deutsch + your note")
        XCTAssertNil(RewriteInstruction(translation: .french, custom: "  \n ").custom)
        XCTAssertEqual(RewriteInstruction(translation: .french, custom: nil).label, "Français")
        XCTAssertNil(RewriteInstruction(tone: .shorter, custom: nil)?.translation, "a tone is never a translation")
        XCTAssertNil(RewriteInstruction(tone: nil, custom: "translate to German")?.translation)
    }

    func testOfferedLanguagesLeaveOutTheSourceAndPutTheLastOneFirst() {
        XCTAssertEqual(RewriteTranslation.offeredLanguages(source: .english, last: nil), [.german, .french, .italian, .spanish])
        XCTAssertEqual(RewriteTranslation.offeredLanguages(source: nil, last: nil), WritingLanguage.allCases)
        XCTAssertEqual(RewriteTranslation.offeredLanguages(source: .english, last: .italian), [.italian, .german, .french, .spanish])
        XCTAssertEqual(RewriteTranslation.offeredLanguages(source: .german, last: .german), [.english, .french, .italian, .spanish],
                       "the last language is not offered when it is the selection's own")
        XCTAssertEqual(RewriteTranslation.offeredLanguages(source: nil, last: .spanish), [.spanish, .english, .german, .french, .italian])
        let french = LanguageDetection.detect(LanguageSamples.french)
        XCTAssertEqual(french, .french)
        XCTAssertFalse(RewriteTranslation.offeredLanguages(source: french, last: nil).contains(.french))
    }

    func testTranslationPromptNamesTheTargetAndKeepsTheRules() {
        for language in WritingLanguage.allCases {
            let instruction = RewriteInstruction(translation: language, custom: nil)
            let prompt = RewritePrompts.system(for: instruction, writerName: "")
            let task = RewritePrompts.task(for: instruction)
            XCTAssertTrue(prompt.hasPrefix("You translate text"), "\(language)")
            XCTAssertTrue(prompt.contains("translated text only"), "\(language) misses the output-only rule")
            XCTAssertTrue(prompt.contains("No introduction such as \"Here is the translation\""), "\(language)")
            XCTAssertTrue(prompt.contains("Write in \(language.name) only."), "\(language) misses the target")
            XCTAssertTrue(prompt.contains("names, numbers, links"), "\(language) misses the keep rule")
            XCTAssertTrue(prompt.contains("emoji"), "\(language)")
            XCTAssertTrue(prompt.contains("line breaks, paragraphs, lists"), "\(language) misses the formatting rule")
            XCTAssertTrue(prompt.contains("material to translate"), "\(language) misses the injection rule")
            XCTAssertTrue(prompt.hasSuffix("Task: " + task), "\(language) misses its task")
            XCTAssertTrue(task.hasPrefix("Translate it into \(language.name)."), task)
            XCTAssertFalse(prompt.contains("Never translate"), "\(language)")
            XCTAssertFalse(prompt.contains("same language as the original"), "\(language)")
        }
        XCTAssertEqual(RewritePrompts.task(for: RewriteInstruction(translation: .german, custom: nil)),
                       "Translate it into German. Keep the meaning, tone, names, numbers, links, emoji, line breaks and formatting. Translate only; add nothing.")
    }

    func testSwissSpellingLineOnlyForGermanTranslationsWithTheSettingOn() throws {
        let line = WritingLanguage.swissSpellingLine
        let german = RewriteInstruction(translation: .german, custom: nil)
        XCTAssertTrue(RewritePrompts.system(for: german, writerName: "", swissSpelling: true).contains(line))
        XCTAssertFalse(RewritePrompts.system(for: german, writerName: "", swissSpelling: false).contains(line))
        XCTAssertFalse(RewritePrompts.system(for: RewriteInstruction(translation: .french, custom: nil), writerName: "",
                                             swissSpelling: true).contains(line))
        let professional = try XCTUnwrap(RewriteInstruction(tone: .professional, custom: nil))
        let swiss = RewritePrompts.system(for: professional, writerName: "Maya", swissSpelling: true)
        XCTAssertFalse(swiss.contains(line))
        XCTAssertEqual(swiss, RewritePrompts.system(for: professional, writerName: "Maya", swissSpelling: false),
                       "a tone's prompt does not change")
        XCTAssertEqual(swiss, RewritePrompts.system(for: professional, writerName: "Maya"))
    }

    func testTranslationNoteGoesOnTop() {
        let instruction = RewriteInstruction(translation: .german, custom: "use Sie")
        let task = RewritePrompts.task(for: instruction)
        XCTAssertTrue(task.hasPrefix("Translate it into German."))
        XCTAssertTrue(task.hasSuffix("Then also apply the user's instruction: use Sie"), task)
        XCTAssertTrue(RewritePrompts.system(for: instruction, writerName: "").hasSuffix(task))
    }

    func testTranslationWritersNameIsKeptWithoutASignOff() {
        let prompt = RewritePrompts.system(for: RewriteInstruction(translation: .italian, custom: nil), writerName: "Maya")
        XCTAssertTrue(prompt.contains("The user's name is Maya. Keep it exactly as written; do not add a sign-off."))
        XCTAssertFalse(RewritePrompts.system(for: RewriteInstruction(translation: .italian, custom: nil), writerName: "")
            .contains("The user's name"))
    }

    func testTranslationUserMessage() throws {
        let text = "Line one\n\n- item"
        XCTAssertEqual(RewritePrompts.user(text: text, instruction: RewriteInstruction(translation: .spanish, custom: nil)),
                       "Translate this text into Spanish:\n<text>\n\(text)\n</text>",
                       "the target is in the user turn too, which survives when a long prompt loses its start")
        XCTAssertTrue(RewritePrompts.user(text: text, instruction: RewriteInstruction(translation: .german, custom: "formal"))
            .hasPrefix("Translate this text into German:\n"))
        let tone = try XCTUnwrap(RewriteInstruction(tone: .casual, custom: nil))
        XCTAssertEqual(RewritePrompts.user(text: text, instruction: tone), "Rewrite this text:\n<text>\n\(text)\n</text>")
        XCTAssertEqual(RewritePrompts.user(text: text, instruction: nil), "Rewrite this text:\n<text>\n\(text)\n</text>")
    }

    func testTranslationTokenBudget() throws {
        let text = String(repeating: "word ", count: 200) // 1000 characters
        let translation = RewritePrompts.maxTokens(forOriginal: text, instruction: RewriteInstruction(translation: .german, custom: nil))
        let professional = RewritePrompts.maxTokens(forOriginal: text, instruction: try XCTUnwrap(RewriteInstruction(tone: .professional, custom: nil)))
        let customOnly = RewritePrompts.maxTokens(forOriginal: text, instruction: try XCTUnwrap(RewriteInstruction(tone: nil, custom: "haiku")))
        XCTAssertGreaterThan(translation, professional)
        XCTAssertEqual(translation, customOnly)
        let huge = String(repeating: "a", count: RewritePrompts.maxSelectionLength)
        XCTAssertEqual(RewritePrompts.maxTokens(forOriginal: huge, instruction: RewriteInstruction(translation: .french, custom: nil)), 2_048)
    }
}
