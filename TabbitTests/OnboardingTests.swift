import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

final class OnboardingPlaygroundTests: XCTestCase {
    private let keys = PlaygroundKeys.defaults
    private let option = NSEvent.ModifierFlags.option

    private func press(_ script: inout PlaygroundScript, _ combo: KeyCombo) -> PlaygroundEvent {
        script.handle(keyCode: combo.keyCode, modifiers: combo.modifierFlags, keys: keys)
    }

    func testChunksKeepTheLeadingSpaceWithTheWord() {
        XCTAssertEqual(PlaygroundScript.chunks(of: " final draft by Friday."), [" final", " draft", " by", " Friday."])
        XCTAssertEqual(PlaygroundScript.chunks(of: "word"), ["word"])
        XCTAssertEqual(PlaygroundScript.chunks(of: ""), [])
    }

    func testTabTakesOneWordAndFinishesTheFirstLesson() {
        var script = PlaygroundScript(lesson: .word)
        XCTAssertEqual(script.ghost, PlaygroundScript.suggestion)
        XCTAssertEqual(press(&script, keys.acceptWord), .acceptedWord(lessonDone: true))
        XCTAssertEqual(script.committed, PlaygroundScript.opening + " final")
        XCTAssertEqual(script.ghost, " draft by Friday.")
        XCTAssertTrue(script.isLessonDone)
    }

    func testWholeLineKeyTakesTheRest() {
        var script = PlaygroundScript(lesson: .line)
        XCTAssertEqual(press(&script, keys.acceptAll), .acceptedLine)
        XCTAssertEqual(script.committed, PlaygroundScript.opening + PlaygroundScript.suggestion)
        XCTAssertEqual(script.ghost, "")
        XCTAssertTrue(script.completed.contains(.line))
        XCTAssertEqual(press(&script, keys.acceptAll), .ignored, "nothing left to take")
    }

    func testUndoTakesTheLastTakeBackAndOffersNothingInItsPlace() {
        var script = PlaygroundScript(lesson: .undo)
        XCTAssertEqual(press(&script, keys.undo), .undone)
        XCTAssertEqual(script.committed, PlaygroundScript.opening + " final")
        XCTAssertEqual(script.ghost, "", "like the app: what was taken back is not offered again")
        XCTAssertTrue(script.isLessonDone)
        XCTAssertEqual(press(&script, keys.acceptWord), .ignored, "nothing to take")
        // walks back chunk by chunk
        XCTAssertEqual(press(&script, keys.undo), .undone)
        XCTAssertEqual(script.committed, PlaygroundScript.opening)
        XCTAssertEqual(script.ghost, "")
        XCTAssertEqual(press(&script, keys.undo), .ignored, "nothing left to undo")

        var word = PlaygroundScript(lesson: .word)
        XCTAssertEqual(press(&word, keys.acceptWord), .acceptedWord(lessonDone: true))
        XCTAssertEqual(press(&word, keys.undo), .undone)
        XCTAssertEqual(word.committed, PlaygroundScript.opening)
        XCTAssertEqual(word.ghost, "", "the rest goes too, as in the app")
    }

    func testUndoKeyIsIgnoredWhenNothingWasTaken() {
        var script = PlaygroundScript(lesson: .word)
        XCTAssertEqual(press(&script, keys.undo), .ignored)
        XCTAssertEqual(script.committed, PlaygroundScript.opening)
    }

    func testTypoLessonAppliesTheFix() {
        var script = PlaygroundScript(lesson: .typo)
        XCTAssertEqual(script.typo?.wrong, "recieve")
        XCTAssertEqual(press(&script, keys.acceptWord), .fixedTypo)
        XCTAssertNil(script.typo)
        XCTAssertEqual(script.committed + script.trailing, "Let me know when you receive it.")
    }

    func testTypoIsDrawnAsOneSwap() {
        XCTAssertEqual(PlaygroundScript.typoSegments(wrong: "recieve", right: "receive"), [
            DiffSegment(kind: .unchanged, text: "rec"), DiffSegment(kind: .removed, text: "ie"),
            DiffSegment(kind: .added, text: "ei"), DiffSegment(kind: .unchanged, text: "ve"),
        ])
        XCTAssertEqual(PlaygroundScript.typoSegments(wrong: "teh", right: "the"), [
            DiffSegment(kind: .unchanged, text: "t"), DiffSegment(kind: .removed, text: "eh"),
            DiffSegment(kind: .added, text: "he"),
        ])
        XCTAssertEqual(PlaygroundScript.typoSegments(wrong: "same", right: "same"), [DiffSegment(kind: .unchanged, text: "same")])
    }

    func testToneLessonOpensTheMenuAndPicksByNumber() {
        var script = PlaygroundScript(lesson: .tone)
        XCTAssertTrue(script.isSelected)
        XCTAssertEqual(press(&script, KeyCombo(keyCode: 48, modifiers: 0)), .ignored)
        XCTAssertEqual(script.handle(keyCode: 50, modifiers: option, keys: keys), .openedTones)
        XCTAssertTrue(script.tonesOpen)
        XCTAssertEqual(script.handle(keyCode: 21, modifiers: [], keys: keys), .rewrote(.shorter))  // "4"
        XCTAssertEqual(script.committed, PlaygroundScript.rewrite(.shorter))
        XCTAssertFalse(script.tonesOpen)
        XCTAssertTrue(script.isFinished)
        script.reselect()
        XCTAssertEqual(script.committed, PlaygroundScript.roughSentence)
        XCTAssertTrue(script.isSelected)
        XCTAssertEqual(script.pick(.casual), .rewrote(.casual))
        XCTAssertEqual(script.handle(keyCode: 50, modifiers: option, keys: keys), .openedTones,
                       "the rewrite key again tries another tone")
        XCTAssertEqual(script.committed, PlaygroundScript.roughSentence)
    }

    func testEscapeClosesTheToneMenu() {
        var script = PlaygroundScript(lesson: .tone)
        XCTAssertEqual(script.openTones(), .openedTones)
        XCTAssertEqual(script.handle(keyCode: 53, modifiers: [], keys: keys), .closedTones)
        XCTAssertFalse(script.tonesOpen)
        XCTAssertEqual(script.handle(keyCode: 18, modifiers: [], keys: keys), .ignored, "digits only pick while open")
    }

    func testCustomBindingsAreRespected() {
        let custom = PlaygroundKeys(acceptWord: KeyCombo(keyCode: 124, modifiers: 0),
                                    acceptAll: KeyCombo(keyCode: 124, modifiers: option.rawValue),
                                    undo: KeyCombo(keyCode: 6, modifiers: NSEvent.ModifierFlags.command.rawValue),
                                    rewrite: nil)
        var script = PlaygroundScript(lesson: .word)
        XCTAssertEqual(script.handle(keyCode: 48, modifiers: [], keys: custom), .ignored, "Tab is not bound")
        XCTAssertEqual(script.handle(keyCode: 124, modifiers: [], keys: custom), .acceptedWord(lessonDone: true))
        XCTAssertEqual(script.handle(keyCode: 124, modifiers: option, keys: custom), .acceptedLine)
        XCTAssertEqual(script.handle(keyCode: 6, modifiers: .command, keys: custom), .undone)
        XCTAssertNil(custom.expected(for: .tone))
    }

    func testModifiersMustMatchExactly() {
        XCTAssertTrue(PlaygroundKeys.matches(keyCode: 48, modifiers: [.capsLock], .tab))
        XCTAssertFalse(PlaygroundKeys.matches(keyCode: 48, modifiers: [.shift], .tab))
        XCTAssertFalse(PlaygroundKeys.matches(keyCode: 48, modifiers: [], nil))
    }

    func testRestartingALessonResetsTheField() {
        var script = PlaygroundScript(lesson: .word)
        _ = press(&script, keys.acceptWord)
        script.start(.word)
        XCTAssertEqual(script.committed, PlaygroundScript.opening)
        XCTAssertEqual(script.ghost, PlaygroundScript.suggestion)
        XCTAssertTrue(script.completed.contains(.word), "finished lessons stay ticked")
    }
}

@MainActor
final class OnboardingModelTests: XCTestCase {
    func testStepMoodsFollowTheStory() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, isSnapshot: true)
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: false), .hello)
        model.pointerGaze = .left
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: false), .curious(.left))
        model.go(to: .model)
        XCTAssertEqual(model.mood(downloading: true, modelReady: false, permissionsGranted: true), .munching)
        XCTAssertNotEqual(model.line(permissionsGranted: true, downloading: true, modelReady: true),
                          model.line(permissionsGranted: true, downloading: true, modelReady: false),
                          "a second brain on its way doesn't sound as if there were none yet")
        XCTAssertEqual(model.mood(downloading: false, modelReady: true, permissionsGranted: true), .happy())
        model.go(to: .permissions)
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: true), .happy())
    }

    func testPracticeKeysOnlyActOnThePracticeStep() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, isSnapshot: true)
        XCTAssertFalse(model.handleKey(keyCode: 48, modifiers: []))
        model.go(to: .tryIt)
        XCTAssertTrue(model.handleKey(keyCode: 48, modifiers: []))
        XCTAssertEqual(model.script.committed, PlaygroundScript.opening + " final")
        XCTAssertFalse(model.handleKey(keyCode: 0, modifiers: []), "other keys pass through")
        XCTAssertEqual(model.nudges, 1)
    }

    func testOnlyRealWinsLightTheField() {
        let model = OnboardingModel(step: .tryIt, lesson: .word, keys: .defaults, isSnapshot: true)
        XCTAssertFalse(model.handleKey(keyCode: 0, modifiers: []))
        XCTAssertEqual(model.successes, 0, "a wrong key is a nudge, not a win")
        XCTAssertTrue(model.handleKey(keyCode: 48, modifiers: []))
        XCTAssertEqual(model.successes, 1)
        XCTAssertTrue(model.handleKey(keyCode: 53, modifiers: []), "undo is used")
        XCTAssertEqual(model.successes, 1, "taking it back is an oops, not a win")
        model.start(.typo)
        XCTAssertTrue(model.handleKey(keyCode: 48, modifiers: []))
        XCTAssertEqual(model.successes, 2)
        model.start(.tone)
        model.openTones()
        model.pick(.shorter)
        XCTAssertEqual(model.successes, 3)
    }

    func testDoneStepLooksUpAtTheMenuBar() {
        let keys = PlaygroundKeys(acceptWord: .tab, acceptAll: .grave, undo: .escape, rewrite: nil)
        let model = OnboardingModel(step: .done, keys: keys, isSnapshot: true)
        XCTAssertNil(model.keys.rewrite)
        XCTAssertEqual(model.mood(downloading: false, modelReady: true, permissionsGranted: true), .happy(.upRight),
                       "the bunny looks up, pleased, at its menu bar icon")
    }

    func testBubblesLeaveKeyGlyphsToTheKeycapHint() {
        let keys = PlaygroundKeys.defaults
        let glyphs = Set(KeyComboFormatter.capLabels(for: keys.acceptAll) + KeyComboFormatter.capLabels(for: keys.undo)
            + KeyComboFormatter.capLabels(for: keys.rewrite!))
        for lesson in PlaygroundLesson.allCases {
            let model = OnboardingModel(step: .tryIt, lesson: lesson, keys: keys, isSnapshot: true)
            let text = model.line(permissionsGranted: true, downloading: false, modelReady: true).text
            for glyph in glyphs {
                XCTAssertFalse(text.contains(" \(glyph) ") || text.contains(" \(glyph)."), "\(lesson): \(text)")
            }
            if lesson != .tone {
                XCTAssertNotNil(keys.expected(for: lesson), "the hint row shows the key as a keycap")
            }
        }
        let noRewrite = PlaygroundKeys(acceptWord: .tab, acceptAll: .grave, undo: .escape, rewrite: nil)
        let tone = OnboardingModel(step: .tryIt, lesson: .tone, keys: noRewrite, isSnapshot: true)
        XCTAssertTrue(tone.line(permissionsGranted: true, downloading: false, modelReady: true).text.contains("Click Rewrite"))
    }

    func testUndoIsPraisedNotScolded() {
        let model = OnboardingModel(step: .tryIt, lesson: .undo, keys: .defaults, isSnapshot: true)
        XCTAssertEqual(model.script.pendingUndo, " draft by Friday.", "the span Esc takes back is marked")
        XCTAssertTrue(model.handleKey(keyCode: 53, modifiers: []))
        XCTAssertNil(model.script.pendingUndo)
        XCTAssertEqual(model.line(permissionsGranted: true, downloading: false, modelReady: true).title, "Taken back.")
    }

    func testReturnIsLeftToTheButtons() {
        let model = OnboardingModel(step: .tryIt, lesson: .word, keys: .defaults, isSnapshot: true)
        XCTAssertFalse(model.handleKey(keyCode: 36, modifiers: []))
        XCTAssertEqual(model.nudges, 0)
    }

    func testWelcomeBubbleDemonstratesASuggestion() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, isSnapshot: true)
        let line = model.line(permissionsGranted: false, downloading: false, modelReady: false)
        let demo = try? XCTUnwrap(line.demo)
        XCTAssertEqual(demo?.ghost, " type, in any app.")
        XCTAssertEqual(line.text, "I finish your sentences right where you type, in any app. Want to see how?")
    }

    func testDownloadEstimate() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let estimate = DownloadEstimate()
        XCTAssertNil(estimate.update(0.1, now: start))
        XCTAssertNil(estimate.update(0.2, now: start.addingTimeInterval(1)), "too early to tell")
        let left = estimate.update(0.3, now: start.addingTimeInterval(20))
        XCTAssertEqual(left ?? 0, 70, accuracy: 0.01)    // 20 s per 0.2 → 0.7 left takes 70 s
        XCTAssertEqual(DownloadEstimate.text(progress: 0.42, totalBytes: 3_100_000_000, secondsLeft: 125),
                       "1.3 of 3.1 GB · about 2 min left")
        XCTAssertEqual(DownloadEstimate.text(progress: 0.5, totalBytes: 2_000_000_000, secondsLeft: nil), "1.0 of 2.0 GB")
    }

    func testRewriteHotkeyOnlyOpensTonesInTheToneLesson() {
        let model = OnboardingModel(step: .tryIt, lesson: .word, keys: .defaults, isSnapshot: true)
        XCTAssertFalse(model.handleRewriteHotkey())
        model.start(.tone)
        XCTAssertTrue(model.handleRewriteHotkey())
        XCTAssertTrue(model.script.tonesOpen)
        XCTAssertTrue(model.handleRewriteHotkey())
        XCTAssertFalse(model.script.tonesOpen, "the key again closes the menu")
    }

    func testBridgeIgnoresTheKeyWhenTheOnboardingWindowIsNotKey() {
        var called = false
        OnboardingKeyBridge.shared.rewriteHandler = { called = true; return true }
        defer { OnboardingKeyBridge.shared.rewriteHandler = nil }
        XCTAssertFalse(OnboardingKeyBridge.shared.handleRewriteKey())
        XCTAssertFalse(called)
    }
}

@MainActor
final class OnboardingNameStepTests: XCTestCase {
    func testTheNameStepComesRightAfterHello() {
        XCTAssertEqual(OnboardingStep.allCases, [.welcome, .name, .permissions, .model, .personalize, .tryIt, .done])
        XCTAssertEqual(OnboardingStep.welcome.next, .name)
        XCTAssertEqual(OnboardingStep.name.next, .permissions)
        XCTAssertEqual(OnboardingStep.permissions.previous, .name)
        XCTAssertEqual(OnboardingStep.name.title, "Your name")
    }

    func testTheBunnyAsksAndLooksAtTheField() {
        let model = OnboardingModel(step: .welcome, keys: .defaults, name: "", isSnapshot: true)
        model.go(to: .name)
        let line = model.line(permissionsGranted: false, downloading: false, modelReady: false)
        XCTAssertEqual(line.title, "What should I call you?")
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: false),
                       .curious(OnboardingModel.nameFieldGaze))
        XCTAssertGreaterThan(OnboardingModel.nameFieldGaze.x, 0, "the field is to its right")
    }

    func testContinueKeepsTheNameAndSaysHello() {
        let model = OnboardingModel(step: .name, keys: .defaults, name: "", isSnapshot: true)
        model.nameDraft = "  Maya Rossi "
        XCTAssertTrue(model.canSubmitName)
        XCTAssertEqual(model.submitName(), .named("Maya Rossi"))
        XCTAssertEqual(model.name, "Maya Rossi")
        XCTAssertEqual(model.firstName, "Maya")
        XCTAssertTrue(model.isGreeting)
        XCTAssertEqual(model.line(permissionsGranted: false, downloading: false, modelReady: false).title,
                       "Nice to meet you, Maya!")
        XCTAssertEqual(model.mood(downloading: false, modelReady: false, permissionsGranted: false), .hello,
                       "a wave hello, not the clap that belongs to taking a suggestion")
        XCTAssertEqual(model.submitName(), .ignored, "a second Return while it greets does nothing")
        model.go(to: .permissions)
        XCTAssertFalse(model.isGreeting)
    }

    func testTheGreetingStaysLongEnoughToRead() {
        // The title and sentence type at 52 characters a second (plus the title's delay); the step should
        // move on only after there has been time to read the whole line.
        let title = "Nice to meet you, Maya!", text = "Let’s get you set up."
        let typing = Double(title.count) / 48 + Double(text.count) / 52
        XCTAssertGreaterThanOrEqual(OnboardingModel.greetingSeconds(voiceOver: false) - typing, 1.0)
        XCTAssertGreaterThan(OnboardingModel.greetingSeconds(voiceOver: true),
                             OnboardingModel.greetingSeconds(voiceOver: false))
    }

    func testABlankFieldDoesNothingLikeTheDisabledButton() {
        let model = OnboardingModel(step: .name, keys: .defaults, name: "", isSnapshot: true)
        model.nameDraft = "   "
        XCTAssertFalse(model.canSubmitName)
        XCTAssertEqual(model.submitName(), .blank)
        XCTAssertFalse(model.isGreeting)
        XCTAssertEqual(model.step, .name)
        XCTAssertEqual(model.name, "")
        XCTAssertEqual(model.cue?.gesture, .twitch, "an ear flick: still waiting")
    }

    func testClearingASavedNameForgetsIt() {
        let model = OnboardingModel(step: .name, lesson: .line, keys: .defaults, name: "Maya", isSnapshot: true)
        model.nameDraft = ""
        XCTAssertTrue(model.canSubmitName, "Continue can clear a saved name")
        XCTAssertEqual(model.submitName(), .cleared)
        XCTAssertEqual(model.name, "")
        XCTAssertFalse(model.isGreeting)
        XCTAssertNil(model.script.signOff)
    }

    func testTheFieldStartsWithTheSavedNameElseAGuess() {
        XCTAssertEqual(OnboardingModel.initialNameDraft(saved: "Sam", accountFullName: "Maya Rossi"), "Sam")
        XCTAssertEqual(OnboardingModel.initialNameDraft(saved: "", accountFullName: "Dr. Maya Rossi"), "Maya")
        XCTAssertEqual(OnboardingModel.initialNameDraft(saved: "", accountFullName: "admin"), "")
    }

    func testSkippingLeavesTheNameAlone() {
        let model = OnboardingModel(step: .name, keys: .defaults, name: "", isSnapshot: true)
        model.nameDraft = "Maya"
        model.go(to: .permissions)                      // Skip
        XCTAssertEqual(model.name, "", "a skipped guess is not kept")
        XCTAssertEqual(model.firstName, "")
        model.go(to: .done)
        XCTAssertEqual(model.script.signOff, nil)

        let again = OnboardingModel(step: .name, keys: .defaults, name: "Sam", isSnapshot: true)
        XCTAssertEqual(again.nameDraft, "Sam", "running onboarding again starts from the saved name")
        again.go(to: .permissions)
        XCTAssertEqual(again.name, "Sam")
    }

    func testLaterStepsUseTheNameAndFallBackWithoutIt() {
        let named = OnboardingModel(step: .permissions, keys: .defaults, name: "Maya", isSnapshot: true)
        XCTAssertEqual(named.line(permissionsGranted: true, downloading: false, modelReady: false).title,
                       "Both on. Thanks, Maya!")
        let anonymous = OnboardingModel(step: .permissions, keys: .defaults, name: "", isSnapshot: true)
        XCTAssertEqual(anonymous.line(permissionsGranted: true, downloading: false, modelReady: false).title,
                       "Both on. Thank you!")
    }

    func testPracticeSignsOffWithTheName() {
        let keys = PlaygroundKeys.defaults
        let model = OnboardingModel(step: .tryIt, lesson: .line, keys: keys, name: "Maya Rossi", isSnapshot: true)
        XCTAssertEqual(model.script.signOff, "Maya")
        XCTAssertTrue(model.script.ghost.hasSuffix("by Friday. Best, Maya"))
        XCTAssertTrue(model.line(permissionsGranted: true, downloading: false, modelReady: true).text.contains("sign-off"))
        XCTAssertTrue(model.handleKey(keyCode: keys.acceptAll.keyCode, modifiers: keys.acceptAll.modifierFlags))
        XCTAssertEqual(model.script.committed, "Thanks! I’ll send the final draft by Friday. Best, Maya")
    }

    func testSubmittingANameRestartsThePracticeWithIt() {
        let model = OnboardingModel(step: .name, keys: .defaults, name: "", isSnapshot: true)
        XCTAssertNil(model.script.signOff)
        model.nameDraft = "Maya"
        _ = model.submitName()
        model.go(to: .tryIt)
        XCTAssertEqual(model.script.ghost, PlaygroundScript.suggestion + " Best, Maya")
    }

    func testThePracticeMessageIsNotFromSamToSam() {
        XCTAssertEqual(PlaygroundScript(signOff: nil).recipient, "Sam")
        XCTAssertEqual(PlaygroundScript(signOff: "Maya").recipient, "Sam")
        XCTAssertEqual(PlaygroundScript(signOff: "Sam").recipient, "Jo")
    }

    func testTheSignOffIsLeftOutWhenItWouldNotFit() {
        XCTAssertNil(PlaygroundScript.signOffName(""))
        XCTAssertNil(PlaygroundScript.signOffName("Maximilianusiusiusius"), "over 20 letters")
        XCTAssertEqual(PlaygroundScript.signOffName("Alexandrina-Louise"), "Alexandrina-Louise", "long but narrow fits")
        XCTAssertNil(PlaygroundScript.signOffName("WWWWWWWWWWWWWW"), "measured by width, not by letters")
        XCTAssertEqual(PlaygroundScript.signOffName("Maya"), "Maya")
        XCTAssertEqual(PlaygroundScript.signOffName("Bartholomew"), "Bartholomew")
        let script = PlaygroundScript(lesson: .word, signOff: nil)
        XCTAssertEqual(script.committed, PlaygroundScript.opening)
        XCTAssertEqual(script.ghost, PlaygroundScript.suggestion)
    }

    func testTheOnboardingNameIsTheAboutMeName() {
        let defaults = UserDefaults(suiteName: "OnboardingNameStepTests-\(UUID().uuidString)")!
        let preferences = Preferences(defaults: defaults)
        let model = OnboardingModel.forApp(preferences: preferences, keys: .defaults)
        while model.step != .name, let next = model.step.next { model.go(to: next) }
        model.nameDraft = "  Maya Rossi "
        guard case .named(let name) = model.submitName() else { return XCTFail("the name was not taken") }
        preferences.userName = name                     // what the tour's Continue does with it
        let facts = AboutMeFacts(preferences: Preferences(defaults: defaults))
        XCTAssertEqual(facts.value(for: .firstName), "Maya")
        XCTAssertEqual(facts.value(for: .fullName), "Maya Rossi", "Settings › About me shows the same name")
        XCTAssertEqual(facts.value(for: .lastName), "Rossi")
    }
}

/// "Make it yours": what Tabbit may learn from your writing. Phrase learning starts on only for someone setting
/// Tabbit up for the first time, and only until they have seen the switch.
@MainActor
final class OnboardingPersonalizeStepTests: XCTestCase {
    private func makePreferences() -> (Preferences, UserDefaults) {
        let defaults = UserDefaults(suiteName: "OnboardingPersonalizeStepTests-\(UUID().uuidString)")!
        return (Preferences(defaults: defaults), defaults)
    }

    /// Walks a tour model forward from where it is to `target`, one step at a time, as Continue does.
    private func walk(_ model: OnboardingModel, to target: OnboardingStep) {
        while model.step != target, let next = model.step.next { model.go(to: next) }
    }

    func testComesAfterTheBrainAndBeforePractice() {
        XCTAssertEqual(OnboardingStep.model.next, .personalize)
        XCTAssertEqual(OnboardingStep.personalize.next, .tryIt)
        XCTAssertEqual(OnboardingStep.tryIt.previous, .personalize)
        XCTAssertEqual(OnboardingStep.personalize.title, "Make it yours")
        XCTAssertEqual(LearningKind.words.title, "Learn names and acronyms")
        XCTAssertEqual(LearningKind.phrases.title, "Learn my phrases")
    }

    func testTheBunnyExplainsAndLooksAtTheSwitches() {
        let model = OnboardingModel(step: .model, keys: .defaults, isSnapshot: true)
        model.go(to: .personalize)
        let line = model.line(permissionsGranted: true, downloading: false, modelReady: true)
        XCTAssertEqual(line.title, "Make it yours.")
        XCTAssertTrue(line.text.contains("names and phrases"))
        XCTAssertFalse(line.text.contains("!"), "plain, calm copy")
        XCTAssertEqual(model.mood(downloading: false, modelReady: true, permissionsGranted: true), .happy(.down))
    }

    func testBothSwitchesOffChangesTheLineAndTheLook() {
        let model = OnboardingModel(step: .personalize, keys: .defaults, isSnapshot: true)
        model.toggleLearning(.words)
        XCTAssertEqual(model.mood(downloading: false, modelReady: true, permissionsGranted: true), .happy(.down),
                       "one switch on is still something to learn")
        model.toggleLearning(.phrases)
        XCTAssertEqual(model.draftLearning, [])
        XCTAssertEqual(model.mood(downloading: false, modelReady: true, permissionsGranted: true), .curious(.down))
        let line = model.line(permissionsGranted: true, downloading: false, modelReady: true)
        XCTAssertTrue(line.text.contains("Settings"), "it says where to change your mind")
        XCTAssertFalse(line.text.contains("!"))
    }

    func testTheSeedRule() {
        XCTAssertTrue(OnboardingModel.phraseLearningStartsOn(firstRun: true, reachedBefore: false), "a new user")
        XCTAssertFalse(OnboardingModel.phraseLearningStartsOn(firstRun: true, reachedBefore: true),
                       "they already saw the switch: its state is their choice")
        XCTAssertFalse(OnboardingModel.phraseLearningStartsOn(firstRun: false, reachedBefore: false),
                       "a finished tour shown again never flips it")
    }

    func testANewUserFindsPhraseLearningOnAndItIsSaved() {
        let (prefs, defaults) = makePreferences()
        XCTAssertFalse(prefs.learnPhrases, "off until the step is reached")
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        walk(model, to: .model)
        XCTAssertFalse(prefs.learnPhrases, "nothing is switched on before they see it")
        model.go(to: .personalize)
        XCTAssertTrue(model.learns(.phrases))
        XCTAssertTrue(model.learns(.words))
        let reloaded = Preferences(defaults: defaults)
        XCTAssertTrue(reloaded.learnPhrases)
        XCTAssertTrue(reloaded.learnVocabulary)
    }

    func testTheSwitchesWriteThePreferencesAtOnce() {
        let (prefs, defaults) = makePreferences()
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        walk(model, to: .personalize)
        model.toggleLearning(.words)
        model.toggleLearning(.phrases)
        XCTAssertFalse(model.learns(.words))
        XCTAssertFalse(model.learns(.phrases))
        let reloaded = Preferences(defaults: defaults)
        XCTAssertFalse(reloaded.learnVocabulary)
        XCTAssertFalse(reloaded.learnPhrases)
        model.toggleLearning(.phrases)
        XCTAssertTrue(Preferences(defaults: defaults).learnPhrases)
    }

    func testTurningItOffSticksThroughBackAndForth() {
        let (prefs, _) = makePreferences()
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        walk(model, to: .personalize)
        model.toggleLearning(.phrases)
        model.go(to: .model)
        model.go(to: .personalize)
        XCTAssertFalse(prefs.learnPhrases)
        model.go(to: .tryIt)
        model.go(to: .personalize)
        XCTAssertFalse(prefs.learnPhrases)
    }

    func testTurningItOffSticksThroughARelaunch() {
        let (prefs, defaults) = makePreferences()
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        walk(model, to: .personalize)
        model.toggleLearning(.phrases)

        // macOS's "Quit & Reopen", or a crash: the tour opens on this step again.
        let relaunched = OnboardingModel.forApp(preferences: Preferences(defaults: defaults), keys: .defaults)
        XCTAssertEqual(relaunched.step, .personalize)
        XCTAssertFalse(relaunched.learns(.phrases))
        relaunched.go(to: .model)
        relaunched.go(to: .personalize)
        XCTAssertFalse(Preferences(defaults: defaults).learnPhrases, "the earlier choice is kept")
    }

    func testAResumedTourThatHadNotReachedTheStepStillStartsItOn() {
        let (prefs, defaults) = makePreferences()
        prefs.tourProgress = OnboardingResumePoint(step: .permissions, furthest: .model).progress
        let model = OnboardingModel.forApp(preferences: Preferences(defaults: defaults), keys: .defaults)
        walk(model, to: .personalize)
        XCTAssertTrue(Preferences(defaults: defaults).learnPhrases)
    }

    func testSomeoneWhoFinishedSetupBeforeKeepsPhraseLearningOff() {
        let (prefs, defaults) = makePreferences()
        prefs.hasCompletedOnboarding = true
        // About › Show Welcome Tour.
        let model = OnboardingModel.forApp(preferences: prefs, keys: .defaults)
        walk(model, to: .personalize)
        XCTAssertFalse(model.learns(.phrases))
        XCTAssertFalse(Preferences(defaults: defaults).learnPhrases)
        XCTAssertNil(defaults.object(forKey: Preferences.Keys.learnPhrases), "nothing written on their behalf")
        // Their own click still counts.
        model.toggleLearning(.phrases)
        XCTAssertTrue(Preferences(defaults: defaults).learnPhrases)
    }

    func testSnapshotsAndBareModelsWriteNothing() {
        let model = OnboardingModel(step: .model, keys: .defaults, isSnapshot: true)
        XCTAssertNil(model.learningPreferences)
        model.go(to: .personalize)
        XCTAssertEqual(model.draftLearning, [.words, .phrases], "drawn as a new user sees it")
        model.toggleLearning(.words)
        XCTAssertEqual(model.draftLearning, [.phrases])
        XCTAssertFalse(model.learns(.words))
    }

    func testEscapeGoesBackAndTheBunnyStaysInItsCorner() {
        XCTAssertTrue(OnboardingNavigationKey.isBack(keyCode: OnboardingNavigationKey.escape, modifiers: [],
                                                     step: .personalize))
        XCTAssertFalse(OnboardingModel.travels(from: .model, to: .personalize))
        XCTAssertFalse(OnboardingModel.travels(from: .personalize, to: .tryIt))
    }

    func testARelaunchCanOpenOnTheStep() {
        let point = OnboardingResumePoint(TourProgress(step: OnboardingStep.personalize.rawValue,
                                                       furthest: OnboardingStep.personalize.rawValue))
        XCTAssertEqual(point, OnboardingResumePoint(step: .personalize, furthest: .personalize))
    }
}

/// Writes review renders of every onboarding step (light and dark) and a mood gallery when
/// TABBIT_ONBOARDING_RENDER names a folder (pass it to xcodebuild as TEST_RUNNER_TABBIT_ONBOARDING_RENDER).
@MainActor
final class OnboardingRenderTests: XCTestCase {
    func testWritesOnboardingRendersWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_ONBOARDING_RENDER"] else {
            throw XCTSkip("set TABBIT_ONBOARDING_RENDER=/some/folder to write onboarding review PNGs")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        var shots: [(String, () -> OnboardingModel)] = [
            ("1-hello", { OnboardingModel(step: .welcome, keys: .defaults, isSnapshot: true) }),
            ("1b-name", {
                let model = OnboardingModel(step: .name, keys: .defaults, isSnapshot: true)
                model.nameDraft = "Maya"
                return model
            }),
            ("1b-name-empty", { OnboardingModel(step: .name, keys: .defaults, isSnapshot: true) }),
            ("1b-name-greeted", {
                let model = OnboardingModel(step: .name, keys: .defaults, isSnapshot: true)
                model.nameDraft = "Maya"
                _ = model.submitName()
                return model
            }),
            ("2-permissions", {
                let model = OnboardingModel(step: .permissions, keys: .defaults, isSnapshot: true)
                model.grantedOverride = []
                return model
            }),
            ("2-permissions-one-on", {
                let model = OnboardingModel(step: .permissions, keys: .defaults, isSnapshot: true)
                model.grantedOverride = [.accessibility]
                return model
            }),
            ("2-permissions-both-on", {
                let model = OnboardingModel(step: .permissions, keys: .defaults, isSnapshot: true)
                model.grantedOverride = [.accessibility, .inputMonitoring]
                return model
            }),
            ("3-brain", {
                let model = OnboardingModel(step: .model, keys: .defaults, isSnapshot: true)
                model.modelStateOverride = .notInstalled
                return model
            }),
            ("3-brain-8gb", {
                let model = OnboardingModel(step: .model, keys: .defaults, isSnapshot: true)
                model.modelStateOverride = .notInstalled
                model.modelAdvice = ModelAdvice(memoryBytes: 8 << 30)
                return model
            }),
            ("3-brain-32gb", {
                let model = OnboardingModel(step: .model, keys: .defaults, isSnapshot: true)
                model.modelStateOverride = .notInstalled
                model.modelAdvice = ModelAdvice(memoryBytes: 32 << 30)
                return model
            }),
            ("3-brain-downloading", {
                let model = OnboardingModel(step: .model, keys: .defaults, isSnapshot: true)
                model.modelStateOverride = .downloading(progress: 0.42)
                return model
            }),
            ("3-brain-ready", {
                let model = OnboardingModel(step: .model, keys: .defaults, isSnapshot: true)
                model.modelStateOverride = .installed
                return model
            }),
            ("3c-make-it-yours", { OnboardingModel(step: .personalize, keys: .defaults, isSnapshot: true) }),
            ("3c-make-it-yours-phrases-off", {
                let model = OnboardingModel(step: .personalize, keys: .defaults, isSnapshot: true)
                model.toggleLearning(.phrases)
                return model
            }),
            ("3c-make-it-yours-both-off", {
                let model = OnboardingModel(step: .personalize, keys: .defaults, isSnapshot: true)
                model.draftLearning = []
                return model
            }),
        ]
        // Each lesson as a real user reaches it: every earlier lesson already ticked.
        func before(_ lesson: PlaygroundLesson) -> Set<PlaygroundLesson> {
            Set(PlaygroundLesson.allCases.filter { $0.rawValue < lesson.rawValue })
        }
        func practice(_ lesson: PlaygroundLesson) -> OnboardingModel {
            OnboardingModel(step: .tryIt, lesson: lesson, completed: before(lesson), keys: .defaults, isSnapshot: true)
        }
        for lesson in PlaygroundLesson.allCases {
            shots.append(("4-practice-\(lesson.rawValue + 1)-\(lesson.title.lowercased().replacingOccurrences(of: " ", with: "-"))", {
                practice(lesson)
            }))
        }
        shots.append(("4-practice-1-word-taken", {
            let model = practice(.word)
            _ = model.handleKey(keyCode: 48, modifiers: [])
            return model
        }))
        shots.append(("4-practice-2-rest-taken", {
            let model = practice(.line)
            _ = model.handleKey(keyCode: 50, modifiers: [])
            return model
        }))
        shots.append(("4-practice-3-undo-taken-back", {
            let model = practice(.undo)
            _ = model.handleKey(keyCode: 53, modifiers: [])
            return model
        }))
        shots.append(("4-practice-4-typo-fixed", {
            let model = practice(.typo)
            _ = model.handleKey(keyCode: 48, modifiers: [])
            return model
        }))
        shots.append(("4-practice-5-tone-menu", {
            let model = practice(.tone)
            model.openTones()
            return model
        }))
        shots.append(("4-practice-5-tone-rewritten", {
            let model = practice(.tone)
            model.openTones()
            model.pick(.friendly)
            return model
        }))
        shots.append(("5-done", { OnboardingModel(step: .done, keys: .defaults, isSnapshot: true) }))
        shots.append(("5-done-named", { OnboardingModel(step: .done, keys: .defaults, name: "Maya", isSnapshot: true) }))
        shots.append(("5-done-long-name", {
            OnboardingModel(step: .done, keys: .defaults, name: "Bartholomew", isSnapshot: true)
        }))
        shots.append(("4-practice-1-word-named", {
            OnboardingModel(step: .tryIt, lesson: .word, keys: .defaults, name: "Maya", isSnapshot: true)
        }))
        shots.append(("4-practice-2-rest-named", {
            OnboardingModel(step: .tryIt, lesson: .line, completed: [.word], keys: .defaults, name: "Maya",
                            isSnapshot: true)
        }))
        shots.append(("1b-name-greeted-long-name", {
            let model = OnboardingModel(step: .name, keys: .defaults, isSnapshot: true)
            model.nameDraft = "Bartholomew"
            _ = model.submitName()
            return model
        }))
        // About the widest first name that still gets a sign-off (measured; ten capital Ws).
        shots.append(("4-practice-2-rest-wide-name", {
            OnboardingModel(step: .tryIt, lesson: .line, completed: [.word], keys: .defaults, name: "WWWWWWWWWW",
                            isSnapshot: true)
        }))
        shots.append(("4-practice-2-rest-taken-wide-name", {
            let model = OnboardingModel(step: .tryIt, lesson: .line, completed: [.word], keys: .defaults,
                                        name: "WWWWWWWWWW", isSnapshot: true)
            _ = model.handleKey(keyCode: 50, modifiers: [])
            return model
        }))
        shots.append(("4-practice-1-word-named-sam", {
            OnboardingModel(step: .tryIt, lesson: .word, keys: .defaults, name: "Sam", isSnapshot: true)
        }))

        for (name, makeModel) in shots {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = OnboardingView(model: makeModel())
                let data = try XCTUnwrap(Self.png(of: view, size: OnboardingStage.size, appearance: appearance))
                try data.write(to: url.appendingPathComponent("onboarding-\(name)-\(suffix).png"))
            }
        }

        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let data = try XCTUnwrap(Self.png(of: MoodSheet(), size: MoodSheet.size, appearance: appearance))
            try data.write(to: url.appendingPathComponent("moods-\(suffix).png"))
        }
    }

    /// Draws a SwiftUI view offscreen at 2x in the given appearance. Uses `ImageRenderer` (SwiftUI's own
    /// drawing); `cacheDisplay` mis-draws stroked capsules.
    static func png<V: View>(of view: V, size: CGSize, appearance: NSAppearance.Name) -> Data? {
        let scheme: ColorScheme = appearance == .darkAqua ? .dark : .light
        let renderer = ImageRenderer(content: view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme))
        renderer.scale = 2
        var image: CGImage?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            image = renderer.cgImage
        }
        guard let image else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}

/// Every mood's signature pose: the free-standing orange bunny (painted eyes) at full and at the onboarding's
/// corner size, white on its orange tile (cut-out eyes), and the menu bar template.
private struct MoodSheet: View {
    static let size = CGSize(width: 1080, height: 400)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Bunny moods")
                .font(.system(size: 22, weight: .bold, design: .rounded))
            HStack(spacing: 18) {
                ForEach(BunnyMood.allCases, id: \.name) { mood in
                    VStack(spacing: 10) {
                        BunnyView(mood: mood, size: 84, style: .standing, motion: .still)
                        // the size the onboarding corner steps draw it (190 × 0.5)
                        BunnyView(mood: mood, size: 48, style: .standing, motion: .still)
                        BunnyView(mood: mood, size: 46, style: .white, motion: .still)
                            .frame(width: 84, height: 64)
                            .background(BunnyStyle.brandOrange, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Image(nsImage: MenuBarMarkImages.image(mood: mood, pointSize: 18))
                            .renderingMode(.template)
                            .foregroundStyle(.primary)
                            .frame(height: 24)
                        Text(mood.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 96)
                }
            }
        }
        .padding(32)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.canvas)
    }
}
