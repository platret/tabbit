import XCTest
@testable import Tabbit

@MainActor
final class ModelAdviceTests: XCTestCase {
    private func advice(_ gigabytes: UInt64) -> ModelAdvice { ModelAdvice(memoryBytes: gigabytes << 30) }

    func testEveryMacGetsTheFastBaseModelRecommended() {
        for gigabytes: UInt64 in [8, 16, 18, 24, 36, 64, 128] {
            let advice = advice(gigabytes)
            XCTAssertEqual(advice.memory, Int(gigabytes))
            XCTAssertEqual(advice.recommendedID, "gemma-4-e2b-base")
            XCTAssertTrue(advice.note(appleIsAvailable: true).contains("\(gigabytes) GB"))
        }
    }

    func testTheBiggerModelNeedsRoom() {
        XCTAssertNil(advice(8).biggerID)
        XCTAssertNil(advice(18).biggerID)
        XCTAssertEqual(advice(24).biggerID, "gemma-4-e4b-base")
        XCTAssertNotNil(ModelCatalog.entry(for: ModelAdvice.biggerModelID))
        XCTAssertEqual(OnboardingModelChoice.offered(in: ModelCatalog.entries, advice: advice(16), appleIsAvailable: false).map(\.id), ["gemma-4-e2b-base"])
        XCTAssertEqual(OnboardingModelChoice.offered(in: ModelCatalog.entries, advice: advice(32), appleIsAvailable: false).map(\.id),
                       ["gemma-4-e2b-base", "gemma-4-e4b-base"])
    }

    func testASmallMacHearsAboutAWayOutItHas() {
        XCTAssertTrue(advice(8).note(appleIsAvailable: true).contains("Apple Intelligence"))
        let without = advice(8).note(appleIsAvailable: false)
        XCTAssertFalse(without.contains("Apple Intelligence"))
        XCTAssertTrue(without.contains("take Gemma 3 1B"), without)
    }

    func testTheSmallestModelIsOfferedOnlyOnASmallMacWithoutAppleIntelligence() {
        func offered(_ gigabytes: UInt64, apple: Bool) -> [String] {
            OnboardingModelChoice.offered(in: ModelCatalog.entries, advice: advice(gigabytes), appleIsAvailable: apple).map(\.id)
        }
        XCTAssertEqual(offered(8, apple: false), ["gemma-4-e2b-base", "gemma-3-1b"])
        XCTAssertEqual(offered(8, apple: true), ["gemma-4-e2b-base"])
        XCTAssertEqual(offered(16, apple: false), ["gemma-4-e2b-base"])
    }
}

@MainActor
final class ModelUpgradeTests: XCTestCase {
    private var folder: URL!
    private var preferences: Preferences!
    private var store: ModelStore!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ModelUpgradeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        preferences = Preferences(defaults: UserDefaults(suiteName: "ModelUpgradeTests-\(UUID().uuidString)")!)
        store = ModelStore(preferences: preferences, modelsFolder: folder) {}
        try touch(ModelCatalog.rewriteModelID)
        store.select(ModelCatalog.rewriteModelID)
        preferences.hasCompletedOnboarding = true
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func touch(_ id: String) throws {
        let name = try XCTUnwrap(ModelCatalog.entry(for: id)).fileName
        try Data(repeating: 0, count: 16).write(to: folder.appendingPathComponent(name))
        store.refresh()
    }

    private var offer: String? { ModelUpgrade.offer(preferences: preferences, store: store)?.id }

    func testOffersTheBetterModelToWhoeverHasTheOldOne() {
        XCTAssertEqual(offer, ModelCatalog.defaultModelID)
        XCTAssertEqual(store.state(for: ModelCatalog.defaultModelID), .notInstalled, "offering downloads nothing")
    }

    func testNotNowIsForGood() {
        preferences.hasDismissedModelUpgrade = true
        XCTAssertNil(offer)
    }

    func testNoOfferDuringTheTourOrWithAnotherModel() {
        preferences.hasCompletedOnboarding = false
        XCTAssertNil(offer)
        preferences.hasCompletedOnboarding = true
        store.select("gemma-3-1b")
        XCTAssertNil(offer, "their own choice")
        store.selectProvider(.apple)
        XCTAssertNil(offer)
    }

    func testSwitchesAtOnceWhenItIsAlreadyDownloaded() throws {
        try touch(ModelCatalog.defaultModelID)
        store.upgrade(to: ModelCatalog.defaultModelID)
        XCTAssertEqual(store.selectedID, ModelCatalog.defaultModelID)
        XCTAssertNil(offer)
        XCTAssertEqual(store.installedChatModel?.id, ModelCatalog.rewriteModelID, "the old one stays for Rewrite")
    }
}
