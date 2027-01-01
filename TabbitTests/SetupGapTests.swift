import XCTest
@testable import Tabbit

@MainActor
final class SetupGapTests: XCTestCase {
    private func gaps(accessibility: Bool = true, inputMonitoring: Bool = true, eventTapRunning: Bool? = true,
                      needsRestart: Bool = false, provider: ProviderKind = .llama,
                      modelState: ModelInstallState = .installed,
                      apple: AppleIntelligenceStatus = .available) -> [SetupGap] {
        SetupGap.find(accessibility: accessibility, inputMonitoring: inputMonitoring, eventTapRunning: eventTapRunning,
                      needsRestart: needsRestart, provider: provider, modelState: modelState, apple: apple)
    }

    func testNothingIsMissingOnceEverythingIsThere() {
        XCTAssertEqual(gaps(), [])
        XCTAssertEqual(gaps(provider: .apple, modelState: .notInstalled), [], "no download needed")
        XCTAssertEqual(gaps(provider: .ollama, modelState: .notInstalled), [], "has its own message")
    }

    func testPermissionsComeFirst() {
        XCTAssertEqual(gaps(accessibility: false, inputMonitoring: false, eventTapRunning: false, modelState: .notInstalled),
                       [.accessibility, .inputMonitoring, .model])
        XCTAssertEqual(gaps(inputMonitoring: false), [], "the keys arrive all the same")
        XCTAssertEqual(gaps(eventTapRunning: false, needsRestart: true), [.restart])
    }

    func testOnlyADownloadTakesCareOfItself() {
        XCTAssertEqual(gaps(modelState: .downloading(progress: 0.4)).map(\.needsAction), [false])
        XCTAssertEqual(gaps(modelState: .failed("No space")).map(\.needsAction), [true])
        XCTAssertEqual(gaps(provider: .apple, apple: .notEnabled), [.appleIntelligence(.notEnabled)])
        XCTAssertEqual(SetupGap.downloading(progress: 0.999).title, "Downloading · 99%", "not 100 before it is there")
    }

    func testTheStatusSaysWhatIsMissing() {
        func status(enabled: Bool = true, until: Date? = nil, gap: SetupGap?) -> ActivityStatus {
            ActivityStatus.make(suggestionsEnabled: enabled, pausedUntil: until, wordsToday: 0, gap: gap)
        }
        XCTAssertEqual(status(gap: .accessibility), ActivityStatus(state: .notReady, summary: "Accessibility is off",
                                                                   headline: "Tabbit isn’t ready yet"))
        XCTAssertEqual(status(gap: .downloading(progress: 0.42)).headline, "Tabbit is getting ready")
        XCTAssertEqual(status(enabled: false, gap: .model).state, .off, "turned off on purpose comes first")
        XCTAssertEqual(status(until: .distantFuture, gap: .model).state, .paused)
    }

    // MARK: The tour's last page

    func testTheLastPageCelebratesOnlyWhenReady() {
        var heard: [TourSoundEvent] = []
        let model = OnboardingModel(step: .tryIt, keys: .defaults, name: "", isSnapshot: true)
        model.onSound = { heard.append($0) }
        model.go(to: .done, isReady: false)
        XCTAssertEqual(heard, [.stepForward])
        model.celebrateReady()
        XCTAssertEqual(heard, [.stepForward, .finale])
    }

    func testFixingAStepLeadsBackToTheLastPage() {
        let model = OnboardingModel(step: .done, keys: .defaults, name: "", isSnapshot: true)
        model.fix(.permissions)
        XCTAssertEqual(model.step, .permissions)
        XCTAssertEqual(model.nextStep, .done)
        model.go(to: .done)
        XCTAssertNil(model.nextStep)
        XCTAssertFalse(model.isFixing)
    }

    func testARestartWhileFixingStillLeadsBackToTheLastPage() throws {
        let suite = "SetupGapTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = OnboardingModel.forApp(preferences: Preferences(defaults: defaults), keys: .defaults)
        first.go(to: .tryIt)
        first.go(to: .done, isReady: false)
        first.fix(.permissions)

        let second = OnboardingModel.forApp(preferences: Preferences(defaults: defaults), keys: .defaults)
        XCTAssertEqual(second.step, .permissions)
        XCTAssertEqual(second.nextStep, .done)
    }
}
