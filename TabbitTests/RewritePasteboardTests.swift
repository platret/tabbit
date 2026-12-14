import AppKit
import XCTest
@testable import Tabbit

@MainActor
final class RewritePasteboardTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private let customType = NSPasteboard.PasteboardType("app.tabbit.tests.custom")

    override func setUp() async throws {
        pasteboard = NSPasteboard(name: NSPasteboard.Name("RewritePasteboardTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        pasteboard = nil
    }

    func testSnapshotRestoresEveryItemAndType() {
        let first = NSPasteboardItem()
        first.setString("clipboard text", forType: .string)
        first.setData(Data([1, 2, 3]), forType: customType)
        let second = NSPasteboardItem()
        second.setString("https://tabbit.app", forType: .URL)
        pasteboard.writeObjects([first, second])

        let snapshot = RewritePasteboardSnapshot(of: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("something else", forType: .string)
        snapshot.restore(to: pasteboard)

        let items = pasteboard.pasteboardItems ?? []
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first?.string(forType: .string), "clipboard text")
        XCTAssertEqual(items.first?.data(forType: customType), Data([1, 2, 3]))
        XCTAssertEqual(items.last?.string(forType: .URL), "https://tabbit.app")
    }

    func testRestoringAnEmptySnapshotLeavesThePasteboardEmpty() {
        let snapshot = RewritePasteboardSnapshot(of: pasteboard)
        pasteboard.setString("temporary", forType: .string)
        snapshot.restore(to: pasteboard)
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertTrue(pasteboard.pasteboardItems?.isEmpty ?? true)
    }

    func testCopierReadsTheCopiedTextAndPutsTheClipboardBack() async {
        pasteboard.setString("what the user had copied", forType: .string)
        let pasteboard = pasteboard!
        var copyCommands = 0
        let copier = RewriteSelectionCopier(pasteboard: pasteboard, timeout: .seconds(1)) {
            copyCommands += 1
            pasteboard.clearContents()
            pasteboard.setString("the selected text", forType: .string)
        }

        let copied = await copier.copySelection()

        XCTAssertEqual(copyCommands, 1)
        XCTAssertEqual(copied, "the selected text")
        XCTAssertEqual(pasteboard.string(forType: .string), "what the user had copied")
    }

    func testCopierReturnsNilWhenNothingGetsCopied() async {
        pasteboard.setString("untouched", forType: .string)
        let changeCount = pasteboard.changeCount
        let copier = RewriteSelectionCopier(pasteboard: pasteboard, timeout: .milliseconds(60)) {}

        let copied = await copier.copySelection()

        XCTAssertNil(copied)
        XCTAssertEqual(pasteboard.changeCount, changeCount, "Nothing was copied, so the clipboard must not be rewritten")
        XCTAssertEqual(pasteboard.string(forType: .string), "untouched")
    }

    func testCopierWaitsForAppsThatCopyAsynchronously() async {
        let pasteboard = pasteboard!
        let copier = RewriteSelectionCopier(pasteboard: pasteboard, timeout: .seconds(1)) {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                pasteboard.clearContents()
                pasteboard.setString("late copy", forType: .string)
            }
        }

        let copied = await copier.copySelection()

        XCTAssertEqual(copied, "late copy")
        XCTAssertTrue(pasteboard.pasteboardItems?.isEmpty ?? true, "The empty clipboard is restored")
    }
}
