import AppKit
import XCTest
@testable import Tabbit

final class RewriteKeyCommandTests: XCTestCase {
    private func command(
        _ keyCode: UInt16,
        _ characters: String?,
        _ modifiers: NSEvent.ModifierFlags = [],
        editing: Bool = false,
        result: Bool = false,
        retry: Bool = false
    ) -> RewriteKeyCommand? {
        RewriteKeyCommand.command(
            keyCode: keyCode, characters: characters, modifiers: modifiers,
            isEditingText: editing, hasResult: result, canRetry: retry
        )
    }

    func testNumberKeysPickTones() {
        XCTAssertEqual(command(18, "1"), .chooseTone(.professional))
        XCTAssertEqual(command(26, "7"), .chooseTone(.simplify))
        // AZERTY: digits need Shift.
        XCTAssertEqual(command(19, "2", .shift), .chooseTone(.casual))
        XCTAssertEqual(command(28, "8"), .typeInstruction("8"))
    }

    func testEscapeAlwaysCloses() {
        XCTAssertEqual(command(53, "\u{1b}"), .close)
        XCTAssertEqual(command(53, "\u{1b}", editing: true), .close)
    }

    func testReturnReplacesOnlyWithAResult() {
        XCTAssertEqual(command(36, "\r", result: true), .replace)
        XCTAssertEqual(command(76, "\u{3}", result: true), .replace)
        XCTAssertNil(command(36, "\r"))
    }

    func testCommandShortcuts() {
        XCTAssertEqual(command(8, "c", .command, result: true), .copy)
        XCTAssertNil(command(8, "c", .command))
        XCTAssertEqual(command(15, "r", .command, retry: true), .retry)
        XCTAssertNil(command(15, "r", .command))
        XCTAssertNil(command(12, "q", .command))
    }

    func testTheInstructionFieldGetsKeysWhileEditing() {
        XCTAssertNil(command(18, "1", editing: true))
        XCTAssertNil(command(36, "\r", editing: true, result: true))
        XCTAssertNil(command(8, "c", .command, editing: true, result: true))
    }

    func testTypingStartsAnInstruction() {
        XCTAssertEqual(command(0, "a"), .typeInstruction("a"))
        XCTAssertEqual(command(0, "A", .shift), .typeInstruction("A"))
        XCTAssertNil(command(49, " "))
        XCTAssertNil(command(48, "\t"))
        XCTAssertNil(command(123, "\u{F702}"), "Arrow keys are not text")
        XCTAssertNil(command(0, "a", .control))
        XCTAssertNil(command(0, "å", .option))
    }
}
