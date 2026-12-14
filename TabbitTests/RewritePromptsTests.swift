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
        let huge = String(repeating: "a", count: RewritePrompts.maxSelectionLength)
        XCTAssertEqual(RewritePrompts.maxTokens(forOriginal: huge, instruction: try XCTUnwrap(RewriteInstruction(tone: .longer, custom: nil))), 2_048)
    }
}
