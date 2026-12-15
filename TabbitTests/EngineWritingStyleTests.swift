import XCTest
@testable import Tabbit

@MainActor
final class EngineWritingStyleTests: XCTestCase {
    func testMailRequestsAreProfessional() async {
        let h = EngineHarness(replies: [[" soon"]])
        h.focus.bundleID = "com.apple.mail"
        h.focus.appName = "Mail"
        h.type("See you")
        await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
        XCTAssertEqual(h.backend.requests.last?.writingStyle, .professional)
    }

    func testAnAppWithNoStyleUsesTheDefault() async {
        let h = EngineHarness(replies: [[" soon"]])
        h.preferences.writingStyleDefault = .short
        h.type("See you")
        await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
        XCTAssertEqual(h.backend.requests.last?.writingStyle, .short, "TextEdit has no built-in style")
    }

    func testTheUsersChoiceWins() async {
        let h = EngineHarness(replies: [[" soon"]])
        h.focus.bundleID = "com.apple.mail"
        h.focus.appName = "Mail"
        h.preferences.setWritingStyle(.casual, for: BlockedApp(bundleID: "com.apple.mail", name: "Mail"))
        h.type("See you")
        await h.waitUntil("the model was asked") { !h.backend.requests.isEmpty }
        XCTAssertEqual(h.backend.requests.last?.writingStyle, .casual)
    }

    func testTheStyleFollowsTheAppWhileTyping() async {
        let h = EngineHarness(replies: [[" soon"], [" later"]])
        h.focus.bundleID = "com.tinyspeck.slackmacgap"
        h.focus.appName = "Slack"
        h.type("See you")
        await h.waitUntil("the model was asked") { h.backend.requests.count == 1 }
        XCTAssertEqual(h.backend.requests.last?.writingStyle, .short)

        h.focus.bundleID = "com.apple.MobileSMS"
        h.focus.appName = "Messages"
        h.focus.before = ""
        h.type("Talk")
        await h.waitUntil("the model was asked again") { h.backend.requests.count == 2 }
        XCTAssertEqual(h.backend.requests.last?.writingStyle, .casual)
    }
}
