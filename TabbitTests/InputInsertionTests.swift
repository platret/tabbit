import AppKit
import ApplicationServices
import XCTest
@testable import Tabbit

final class InputInsertionTests: XCTestCase {
    // MARK: Verification

    func testInsertionAtCaretIsApplied() {
        let before = FieldTextState(length: 10, selection: 4..<4)
        let after = FieldTextState(length: 15, selection: 9..<9)
        XCTAssertEqual(InsertionOutcome(before: before, after: after, insertedLength: 5), .applied)
    }

    func testReplacingASelectionIsApplied() {
        let before = FieldTextState(length: 20, selection: 5..<12)
        let after = FieldTextState(length: 16, selection: 8..<8)
        XCTAssertEqual(InsertionOutcome(before: before, after: after, insertedLength: 3), .applied)
    }

    func testIgnoredCallIsUnchanged() {
        let state = FieldTextState(length: 10, selection: 4..<4)
        XCTAssertEqual(InsertionOutcome(before: state, after: state, insertedLength: 5), .unchanged)
    }

    func testReformattedResultIsUnexpected() {
        let before = FieldTextState(length: 10, selection: 4..<4)
        let after = FieldTextState(length: 16, selection: 10..<10)
        XCTAssertEqual(InsertionOutcome(before: before, after: after, insertedLength: 5), .unexpected)
    }

    // MARK: Method memory

    func testNativeAppsTryAccessibilityFirst() {
        let memory = InsertionMethodMemory()
        XCTAssertEqual(memory.methods(bundleID: "com.apple.TextEdit", family: .native, text: "hello"),
                       [.accessibility, .typing, .paste])
    }

    func testChromiumAndElectronNeverUseAccessibility() {
        let memory = InsertionMethodMemory()
        XCTAssertEqual(memory.methods(bundleID: "com.google.Chrome", family: .chromiumBrowser, text: "hi"),
                       [.typing, .paste])
        XCTAssertEqual(memory.methods(bundleID: "com.tinyspeck.slackmacgap", family: .electron, text: "hi"),
                       [.typing, .paste])
    }

    func testQueuedKeyEventsKeepTheTextInTheEventStream() {
        let memory = InsertionMethodMemory()
        XCTAssertEqual(memory.methods(bundleID: "a", family: .native, text: "fix", keyEventsInFlight: true),
                       [.typing, .paste])
    }

    func testMultilineTextIsPastedNotTyped() {
        let memory = InsertionMethodMemory()
        XCTAssertEqual(memory.methods(bundleID: "a", family: .native, text: "one\ntwo"), [.accessibility, .paste])
        XCTAssertEqual(memory.methods(bundleID: "b", family: .electron, text: "one\r\ntwo"), [.paste])
    }

    func testAppsThatIgnoreAccessibilityAreRemembered() {
        var memory = InsertionMethodMemory()
        memory.recordAccessibility(.unchanged, bundleID: "com.example.Stubborn")
        XCTAssertEqual(memory.methods(bundleID: "com.example.Stubborn", family: .native, text: "x"), [.typing, .paste])
        XCTAssertEqual(memory.methods(bundleID: "com.example.Other", family: .native, text: "x"),
                       [.accessibility, .typing, .paste])

        memory.recordAccessibility(.unexpected, bundleID: "com.example.Stubborn")
        XCTAssertEqual(memory.methods(bundleID: "com.example.Stubborn", family: .native, text: "x"), [.typing, .paste])
        memory.recordAccessibility(.applied, bundleID: "com.example.Stubborn")
        XCTAssertEqual(memory.methods(bundleID: "com.example.Stubborn", family: .native, text: "x"),
                       [.accessibility, .typing, .paste])
    }

    // MARK: Pasteboard

    func testPasteboardSnapshotRestoresEveryItemAndType() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("InputTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let custom = NSPasteboard.PasteboardType("com.example.custom")
        let first = NSPasteboardItem()
        first.setString("first", forType: .string)
        first.setData(Data([1, 2, 3]), forType: custom)
        let second = NSPasteboardItem()
        second.setString("https://example.com", forType: .URL)
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([first, second]))

        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("temporary", forType: .string)
        snapshot.restore(to: pasteboard)

        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].string(forType: .string), "first")
        XCTAssertEqual(items[0].data(forType: custom), Data([1, 2, 3]))
        XCTAssertEqual(items[1].string(forType: .URL), "https://example.com")
    }

    func testEmptyPasteboardIsRestoredEmpty() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("InputTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.setString("temporary", forType: .string)
        snapshot.restore(to: pasteboard)
        XCTAssertEqual(pasteboard.pasteboardItems?.count ?? 0, 0)
    }

    // MARK: Guards

    @MainActor
    func testSecureFieldsAreNeverWritten() {
        let inserter = AXTextInserter(pasteboard: NSPasteboard(name: NSPasteboard.Name("InputTests-\(UUID().uuidString)")))
        let field = Self.field(isSecure: true)
        XCTAssertFalse(inserter.insert("secret", into: field))
        XCTAssertFalse(inserter.replaceSelection(with: "secret", in: field))
        XCTAssertFalse(inserter.deleteBackward(3, in: field))
    }

    @MainActor
    func testEmptyOperationsSucceedWithoutTouchingTheField() {
        let inserter = AXTextInserter(pasteboard: NSPasteboard(name: NSPasteboard.Name("InputTests-\(UUID().uuidString)")))
        let field = Self.field(isSecure: false)
        XCTAssertTrue(inserter.insert("", into: field))
        XCTAssertTrue(inserter.deleteBackward(0, in: field))
    }

    // MARK: Diagnostics

    func testDiagnosticsNeverContainUserText() {
        var field = Self.field(isSecure: false)
        field.textBeforeCaret = "my secret plan"
        field.textAfterCaret = " tomorrow"
        field.selectedText = "plan"
        field.browserHost = "bank.example.com"
        field.windowTitle = "Private chat"
        field.caretRect = CGRect(x: 10, y: 20, width: 1, height: 16)
        let line = InputDiagnostics.describe(field)
        for secret in ["secret", "plan", "tomorrow", "bank", "Private"] {
            XCTAssertFalse(line.contains(secret), secret)
        }
        XCTAssertTrue(line.contains("before=14"))
        XCTAssertTrue(line.contains("caret=(10,20 1x16)"))
        XCTAssertEqual(InputDiagnostics.describe(nil), "no editable field")
    }

    private static func field(isSecure: Bool) -> FieldSnapshot {
        FieldSnapshot(
            appBundleID: "com.example.app", appName: "Example", pid: getpid(),
            element: AXUIElementCreateApplication(getpid()),
            textBeforeCaret: "", textAfterCaret: "", selectedText: "", caretRect: nil, fieldFrame: nil,
            fontSize: nil, isSecure: isSecure, browserHost: nil, windowTitle: nil)
    }
}
