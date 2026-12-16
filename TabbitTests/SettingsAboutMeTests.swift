import XCTest
@testable import Tabbit

/// Settings › About me: where the page sits, how search finds it, and its words.
@MainActor
final class SettingsAboutMeTests: XCTestCase {
    func testThePageSitsRightAfterStyle() {
        XCTAssertEqual(SettingsPage.allCases.firstIndex(of: .aboutMe), 3)
        XCTAssertEqual(SettingsPage.allCases.firstIndex(of: .style), 2)
        XCTAssertEqual(SettingsPage.aboutMe.title, "About me")
        XCTAssertEqual(SettingsPage.aboutMe.symbol, "person.crop.circle")
        XCTAssertEqual(IntentSettingsPage.aboutMe.page, .aboutMe)
        XCTAssertEqual(IntentSettingsPage.allCases.map(\.rawValue), SettingsPage.allCases.map(\.rawValue))
    }

    func testSearchFindsTheDetails() {
        for query in ["email", "natel", "plz", "autofill", "phone", "street", "company", "about me"] {
            XCTAssertTrue(SettingsSearchIndex.search(query).contains { $0.page == .aboutMe }, query)
        }
        let name = SettingsSearchIndex.search("your name")
        XCTAssertEqual(name.first?.title, AboutMeCopy.nameTitle, "the result reads like the row it leads to")
        XCTAssertEqual(name.first?.page, .aboutMe, "the name moved from General to About me")
        XCTAssertEqual(SettingsSearchIndex.search("name").first?.title, "Name")
        XCTAssertFalse(SettingsSearchIndex.search("name").contains { $0.page == .general && $0.title.hasSuffix("name") })
    }

    func testTheCopyHasNoDashes() {
        XCTAssertFalse(AboutMeCopy.all.isEmpty)
        for text in AboutMeCopy.all {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    func testEveryDetailHasOneRow() {
        let rows = AboutMeCopy.youRows + AboutMeCopy.addressRows + AboutMeCopy.workRows
        XCTAssertEqual(rows.map(\.detail).sorted { $0.rawValue < $1.rawValue },
                       AboutMeDetail.allCases.sorted { $0.rawValue < $1.rawValue })
    }

    func testThePageBuildsWithItsOwnPreferences() {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "SettingsAboutMeTests-\(UUID().uuidString)")!)
        preferences.userName = "Maya Rossi"
        preferences.setAboutMe("maya@example.com", for: .email)
        _ = AboutMePage(preferences: preferences).body
        XCTAssertEqual(preferences.aboutMe(.email), "maya@example.com", "showing the page changes nothing")
    }
}
