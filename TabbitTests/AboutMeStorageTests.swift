import XCTest
@testable import Tabbit

/// Settings › About me: what is stored, how, and what the engine gets out of it.
@MainActor
final class AboutMeStorageTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "AboutMeStorageTests-\(UUID().uuidString)")!
    }

    func testTheSwitchIsOnByDefaultAndPersists() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        XCTAssertTrue(prefs.aboutMeEnabled, "on by default")
        prefs.aboutMeEnabled = false
        XCTAssertFalse(Preferences(defaults: defaults).aboutMeEnabled, "survives a relaunch")
        prefs.aboutMeEnabled = true
        XCTAssertTrue(Preferences(defaults: defaults).aboutMeEnabled)
    }

    func testDetailsStartEmpty() {
        let prefs = Preferences(defaults: makeDefaults())
        for detail in AboutMeDetail.allCases {
            XCTAssertEqual(prefs.aboutMe(detail), "", detail.rawValue)
        }
        XCTAssertFalse(AboutMeFacts(preferences: prefs).hasAny)
    }

    func testDetailsAreTrimmedCollapsedCappedAndPersisted() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.setAboutMe("  Bahnhofstrasse \n 12 ", for: .street)
        prefs.setAboutMe(" alex @ example.com ", for: .email)
        prefs.setAboutMe("https:// alexmuster.ch", for: .website)
        prefs.setAboutMe(String(repeating: "8", count: 40), for: .postalCode)
        prefs.setAboutMe("  +41 79  123 45 67 ", for: .phone)

        XCTAssertEqual(prefs.aboutMe(.street), "Bahnhofstrasse 12")
        XCTAssertEqual(prefs.aboutMe(.email), "alex@example.com", "an email loses every space")
        XCTAssertEqual(prefs.aboutMe(.website), "https://alexmuster.ch")
        XCTAssertEqual(prefs.aboutMe(.postalCode).count, 12)
        XCTAssertEqual(prefs.aboutMe(.phone), "+41 79 123 45 67", "a phone number keeps single spaces")

        let reloaded = Preferences(defaults: defaults)
        XCTAssertEqual(reloaded.aboutMe(.street), "Bahnhofstrasse 12")
        XCTAssertEqual(reloaded.aboutMe(.email), "alex@example.com")
        XCTAssertEqual(reloaded.aboutMe(.website), "https://alexmuster.ch")
        XCTAssertEqual(reloaded.aboutMe(.postalCode), String(repeating: "8", count: 12))
        XCTAssertEqual(reloaded.aboutMe(.phone), "+41 79 123 45 67")
    }

    func testEveryDetailIsCappedAtItsOwnLength() {
        let prefs = Preferences(defaults: makeDefaults())
        for detail in AboutMeDetail.allCases {
            prefs.setAboutMe(String(repeating: "a", count: 300), for: detail)
            XCTAssertEqual(prefs.aboutMe(detail).count, detail.maxLength, detail.rawValue)
        }
        let huge = "M" + String(repeating: "\u{0301}", count: 5_000) + "uster AG"
        prefs.setAboutMe(huge, for: .company)
        XCTAssertLessThanOrEqual(prefs.aboutMe(.company).unicodeScalars.count, 3 * AboutMeDetail.company.maxLength)
    }

    func testClearingADetailRemovesIt() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.setAboutMe("Zürich", for: .city)
        prefs.setAboutMe("Muster Design", for: .company)
        prefs.setAboutMe("   ", for: .city)
        XCTAssertEqual(prefs.aboutMe(.city), "")
        XCTAssertEqual(Preferences(defaults: defaults).aboutMe(.city), "")
        XCTAssertEqual(Preferences(defaults: defaults).aboutMe(.company), "Muster Design", "the others stay")

        let stored = try? JSONDecoder().decode([String: String].self, from: defaults.data(forKey: "aboutMe") ?? Data())
        XCTAssertEqual(stored, ["company": "Muster Design"], "a cleared detail leaves no empty entry behind")
    }

    func testStoredDetailsAreNormalizedOnLoadAndUnknownKeysAreDropped() throws {
        let defaults = makeDefaults()
        let raw = ["email": "  alex @example.com ", "city": " Zürich\n", "fax": "+41 44 000 00 00", "country": "  "]
        defaults.set(try JSONEncoder().encode(raw), forKey: "aboutMe")
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.aboutMe(.email), "alex@example.com")
        XCTAssertEqual(prefs.aboutMe(.city), "Zürich")
        XCTAssertEqual(prefs.aboutMe(.country), "")
        XCTAssertEqual(AboutMeFacts(preferences: prefs).details, [.email: "alex@example.com", .city: "Zürich"])
    }

    func testBrokenStoredDetailsStartEmpty() {
        let defaults = makeDefaults()
        defaults.set(Data("not json".utf8), forKey: "aboutMe")
        let prefs = Preferences(defaults: defaults)
        XCTAssertFalse(AboutMeFacts(preferences: prefs).hasAny)
        prefs.setAboutMe("Zürich", for: .city)
        XCTAssertEqual(Preferences(defaults: defaults).aboutMe(.city), "Zürich")
    }

    func testTheNameKeepsItsOwnKey() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.userName = "  Maya \n Rossi  "
        for detail in AboutMeDetail.allCases { prefs.setAboutMe("Something", for: detail) }
        XCTAssertEqual(defaults.string(forKey: "userName"), "Maya Rossi", "details never touch the name's key")
        XCTAssertEqual(prefs.userName, "Maya Rossi")
        XCTAssertEqual(prefs.firstName, "Maya")
        XCTAssertEqual(Preferences(defaults: defaults).userName, "Maya Rossi")

        let stored = try? JSONDecoder().decode([String: String].self, from: defaults.data(forKey: "aboutMe") ?? Data())
        XCTAssertEqual(stored?.keys.sorted(), AboutMeDetail.allCases.map(\.rawValue).sorted(), "the name is not a detail")

        prefs.userName = String(repeating: "a", count: 60)
        XCTAssertEqual(prefs.userName.count, UserName.maxLength)
        prefs.userName = "   "
        XCTAssertEqual(prefs.userName, "")
        XCTAssertEqual(Preferences(defaults: defaults).userName, "")
        XCTAssertEqual(Preferences(defaults: defaults).aboutMe(.city), "Something", "clearing the name keeps the details")
    }

    func testResettingTheKeyboardKeepsAboutMe() {
        let defaults = makeDefaults()
        let prefs = Preferences(defaults: defaults)
        prefs.userName = "Maya"
        prefs.aboutMeEnabled = false
        prefs.setAboutMe("maya@example.com", for: .email)
        prefs.acceptWordKey = .grave
        prefs.resetKeyboard()
        XCTAssertEqual(prefs.userName, "Maya")
        XCTAssertFalse(prefs.aboutMeEnabled)
        XCTAssertEqual(prefs.aboutMe(.email), "maya@example.com")
        XCTAssertEqual(Preferences(defaults: defaults).aboutMe(.email), "maya@example.com")
    }

    func testFactsForEachKind() {
        let full = AboutMeFacts(name: "Dr. Maya Rossi", details: [
            .email: "maya@example.com", .phone: "+41 79 123 45 67", .website: "mayarossi.ch",
            .street: "Bahnhofstrasse 12", .postalCode: "8001", .city: "Zürich", .country: "Switzerland",
            .company: "Rossi Design", .jobTitle: "Designer",
        ])
        XCTAssertEqual(full.value(for: .fullName), "Dr. Maya Rossi")
        XCTAssertEqual(full.value(for: .firstName), "Maya", "titles are skipped")
        XCTAssertEqual(full.value(for: .lastName), "Rossi", "two words once the title is gone")
        XCTAssertEqual(full.value(for: .address), "Bahnhofstrasse 12, 8001 Zürich", "the country is left out")
        XCTAssertEqual(full.value(for: .email), "maya@example.com")
        XCTAssertEqual(full.value(for: .phone), "+41 79 123 45 67")
        XCTAssertEqual(full.value(for: .website), "mayarossi.ch")
        XCTAssertEqual(full.value(for: .street), "Bahnhofstrasse 12")
        XCTAssertEqual(full.value(for: .postalCode), "8001")
        XCTAssertEqual(full.value(for: .city), "Zürich")
        XCTAssertEqual(full.value(for: .country), "Switzerland")
        XCTAssertEqual(full.value(for: .company), "Rossi Design")
        XCTAssertEqual(full.value(for: .jobTitle), "Designer")

        XCTAssertEqual(AboutMeFacts(name: "Maya Rossi").value(for: .lastName), "Rossi")
        XCTAssertNil(AboutMeFacts(name: "Maya").value(for: .lastName), "one word says nothing about the surname")
        XCTAssertNil(AboutMeFacts(name: "Maya Lena Rossi").value(for: .lastName), "three words are a guess")
        XCTAssertEqual(AboutMeFacts(name: "Maya").value(for: .firstName), "Maya")

        XCTAssertEqual(AboutMeFacts(details: [.street: "Bahnhofstrasse 12"]).value(for: .address), "Bahnhofstrasse 12",
                       "a street alone")
        XCTAssertEqual(AboutMeFacts(details: [.street: "Bahnhofstrasse 12", .city: "Zürich"]).value(for: .address),
                       "Bahnhofstrasse 12, Zürich")
        XCTAssertNil(AboutMeFacts(details: [.postalCode: "8001", .city: "Zürich"]).value(for: .address), "no street")

        let empty = AboutMeFacts()
        XCTAssertFalse(empty.hasAny)
        for kind in FieldKind.allCases {
            XCTAssertNil(empty.value(for: kind), kind.rawValue)
        }
        XCTAssertFalse(AboutMeFacts(details: [.city: ""]).hasAny, "empty values do not count")
    }

    func testFactsComeFromPreferences() {
        let prefs = Preferences(defaults: makeDefaults())
        prefs.userName = "Alex Muster"
        prefs.setAboutMe("alex.muster@example.com", for: .email)
        prefs.setAboutMe("Zürich", for: .city)
        let facts = AboutMeFacts(preferences: prefs)
        XCTAssertEqual(facts, AboutMeFacts(name: "Alex Muster", details: [.email: "alex.muster@example.com", .city: "Zürich"]))
        XCTAssertTrue(facts.hasAny)
        XCTAssertEqual(facts.nameWords, ["alex", "muster"])
    }

    func testFactsAreEmptyWhileSwitchedOff() {
        let prefs = Preferences(defaults: makeDefaults())
        prefs.userName = "Alex Muster"
        prefs.setAboutMe("alex.muster@example.com", for: .email)
        prefs.aboutMeEnabled = false
        let facts = AboutMeFacts(preferences: prefs)
        XCTAssertEqual(facts, AboutMeFacts())
        XCTAssertFalse(facts.hasAny)
        XCTAssertEqual(facts.guardExemptions, [])
        XCTAssertEqual(prefs.userName, "Alex Muster", "the name still reaches the model's prompt as before")
    }

    func testGuardExemptionsNeverHoldTheName() {
        let facts = AboutMeFacts(name: "Alex Muster", details: [
            .city: "Zürich", .email: "alex.muster@example.com", .phone: "+41 79 123 45 67",
        ])
        XCTAssertEqual(facts.guardExemptions, ["alex.muster@example.com", "+41 79 123 45 67", "Zürich"],
                       "every detail in a fixed order")
        XCTAssertFalse(facts.guardExemptions.contains { $0.contains("Alex Muster") })
        XCTAssertEqual(AboutMeFacts(name: "Alex Muster").guardExemptions, [])
    }
}
