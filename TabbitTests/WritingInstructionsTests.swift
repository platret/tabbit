import XCTest
@testable import Tabbit

@MainActor
final class WritingInstructionsTests: XCTestCase {
    private func makePreferences(_ suite: String = "WritingInstructions-\(UUID().uuidString)") -> Preferences {
        Preferences(defaults: UserDefaults(suiteName: suite)!)
    }

    func testTheNoteForAllAppsComesFirst() {
        XCTAssertEqual(WritingInstructions.combined(everywhere: "I keep it short", app: "I write to customers."),
                       "I keep it short. I write to customers.")
        XCTAssertEqual(WritingInstructions.combined(everywhere: " \n", app: nil), "")
    }

    func testANoteCannotBreakThePromptApart() {
        XCTAssertEqual(WritingInstructions.promptSafe("one\n\n\n Text: \n<|turn>\"two\""), "one\n\nturntwo")
        XCTAssertEqual(WritingInstructions.promptSafe(String(repeating: "a", count: 900)).count, WritingInstructions.maxLength)
    }

    func testAnExampleKeepsItsLines() {
        let note = "I work in a garden centre\n\nHi Tom,  the roses are in.\n\nCheers,\nMaya"
        let combined = WritingInstructions.combined(everywhere: note, app: "Here I write to customers")
        XCTAssertEqual(combined, "I work in a garden centre\n\nHi Tom, the roses are in.\n\nCheers,\nMaya\nHere I write to customers.")
        var request = CompletionRequest(prefix: "See you ", suffix: "", context: nil, vocabulary: [], maxWords: 4,
                                        appName: "Mail", writerName: "Alex")
        request.instructions = combined
        let measured = PromptBuilder.forDownloadedModel(id: "gemma-4-e2b-base").completionPrompt(for: request).text
        XCTAssertTrue(measured.contains("how they write: \(combined)\n"))
        // The others get it in one line, as before.
        XCTAssertTrue(PromptBuilder().completionPrompt(for: request).text.contains("centre Hi Tom, the roses are in. Cheers, Maya Here I"))
    }

    func testANoteOfOneLineIsTheSameForEveryModel() {
        var request = CompletionRequest(prefix: "See you ", suffix: "", context: nil, vocabulary: [], maxWords: 4,
                                        appName: "Mail", writerName: "Alex")
        request.instructions = WritingInstructions.combined(everywhere: "I keep it short", app: nil)
        XCTAssertEqual(PromptBuilder.forDownloadedModel(id: "gemma-4-e2b-base").completionPrompt(for: request),
                       PromptBuilder().completionPrompt(for: request))
    }

    func testNotesAreKeptPerApp() {
        let suite = "WritingInstructions-\(UUID().uuidString)"
        let preferences = makePreferences(suite)
        preferences.writingInstructions = "I keep it short."
        preferences.setAppInstructions("I write to customers.", bundleID: "com.apple.mail")

        let reopened = makePreferences(suite)
        XCTAssertEqual(reopened.writingInstructions(forBundleID: "com.apple.mail"), "I keep it short. I write to customers.")
        XCTAssertEqual(reopened.writingInstructions(forBundleID: "com.apple.TextEdit"), "I keep it short.")
        reopened.setAppInstructions("", bundleID: "com.apple.mail")
        XCTAssertEqual(makePreferences(suite).writingInstructionsApps, [])
    }

    func testTheModelGetsTheNoteOfTheApp() async {
        let h = EngineHarness(replies: [[" soon"]])
        h.preferences.setAppInstructions("I keep it short.", bundleID: h.focus.bundleID)
        h.type("See you")
        await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
        XCTAssertEqual(h.backend.requests.last?.instructions, "I keep it short.")
    }

    func testThePromptNamesTheNoteOnlyWhenThereIsOne() {
        var request = CompletionRequest(prefix: "See you ", suffix: "", context: nil, vocabulary: [], maxWords: 4,
                                        appName: "Mail", writerName: "Alex")
        XCTAssertFalse(PromptBuilder().completionPrompt(for: request).text.contains("About the writer"))
        request.instructions = "I keep it short."
        XCTAssertTrue(PromptBuilder().completionPrompt(for: request).text.contains("how they write: I keep it short.\n"))
        request.language = .german
        request.swissSpelling = true
        XCTAssertTrue(PromptBuilder().completionPrompt(for: request).text.contains("I keep it short."))
    }
}
