import AppKit
import XCTest
@testable import Tabbit

private func custom(_ name: String, prompt: String = "Make it rhyme.", hidden: Bool = false) -> RewritePreset {
    RewritePreset(id: .custom(UUID()), ownName: name, ownPrompt: prompt, isHidden: hidden)
}

final class RewritePresetRulesTests: XCTestCase {
    private let defaults = RewritePreset.defaults

    func testTheDefaultsAreTodaysPanel() {
        XCTAssertEqual(defaults.map(\.name), ["Professional", "Casual", "Friendly", "Shorter", "Longer", "Fix grammar", "Simplify", "Translate"])
        XCTAssertEqual(defaults.map { RewritePresetKeys.number(of: $0.id, in: defaults) }, Array(1...8))
        XCTAssertTrue(defaults.allSatisfy { !$0.isHidden && !$0.isChangedBuiltIn && !$0.isCustom })
        for preset in defaults + [custom("Mine")] {
            XCTAssertNotNil(NSImage(systemSymbolName: preset.symbolName, accessibilityDescription: nil), preset.symbolName)
        }
    }

    func testNamesAreUniqueIgnoringCaseHiddenOnesAndTranslateIncluded() {
        let list = defaults + [custom("Boss", hidden: true)]
        func problems(_ name: String, replacing: RewritePreset.ID? = nil) -> [RewritePresetRules.Problem] {
            RewritePresetRules.problems(name: name, prompt: "x", existing: list, replacing: replacing)
        }
        XCTAssertEqual(problems(" boss "), [.nameTaken("Boss")])
        XCTAssertEqual(problems("casual"), [.nameTaken("Casual")])
        XCTAssertEqual(problems("TRANSLATE"), [.nameTaken("Translate")])
        XCTAssertEqual(problems("Boss", replacing: list.last?.id), [], "a preset does not clash with itself")
        XCTAssertEqual(problems("Teacher"), [])
    }

    func testARenamedBuiltInKeepsItsDefaultNameReserved() throws {
        var draft = RewritePresetEditing.Draft(editing: defaults[1])
        draft.name = "Chill"
        let list = try XCTUnwrap(RewritePresetEditing.saving(draft, into: defaults))
        XCTAssertEqual(RewritePresetRules.problems(name: "Casual", prompt: "x", existing: list), [.nameTaken("Casual")])
        XCTAssertEqual(RewritePresetRules.problems(name: "Casual", prompt: "x", existing: list, replacing: .tone(.casual)), [])
    }

    func testLimits() {
        func problems(_ name: String, _ prompt: String, _ list: [RewritePreset] = RewritePreset.defaults) -> [RewritePresetRules.Problem] {
            RewritePresetRules.problems(name: name, prompt: prompt, existing: list)
        }
        XCTAssertEqual(problems(String(repeating: "a", count: 30), String(repeating: "b", count: 1_000)), [])
        XCTAssertEqual(problems(String(repeating: "a", count: 31), String(repeating: "b", count: 1_001)), [.nameTooLong, .promptTooLong])
        XCTAssertEqual(problems(" \n ", "  "), [.emptyName, .emptyPrompt])
        let full = defaults + (1...20).map { custom("Preset \($0)") }
        XCTAssertEqual(problems("One more", "x", full), [.tooMany])
        XCTAssertEqual(RewritePresetRules.problems(name: "Preset 1", prompt: "x", existing: full, replacing: full[8].id), [],
                       "a full list can still be edited")
    }

    func testSanitizingKeepsWhatWorks() {
        let twin = custom("Twin")
        let list = [
            twin, twin,
            RewritePreset(id: .translate, ownName: "Nope", ownPrompt: "Nope", isHidden: true),
            RewritePreset(id: .tone(.casual), ownName: " Casual ", ownPrompt: RewritePrompts.toneTask(.casual)),
            custom("  \n"), custom("No prompt", prompt: " "),
            custom(String(repeating: "n", count: 40), prompt: String(repeating: "p", count: 1_200)),
        ]
        let clean = RewritePresetRules.sanitized(list)
        XCTAssertEqual(clean.prefix(4).map(\.id), [twin.id, .translate, .tone(.casual), list[6].id])
        XCTAssertEqual(clean[1], RewritePreset(id: .translate, isHidden: true))
        XCTAssertEqual(clean[2], RewritePreset(id: .tone(.casual)), "an override that equals the default is not stored")
        XCTAssertEqual(clean[3].name.count, 30)
        XCTAssertEqual(clean[3].prompt.count, 1_000)
        XCTAssertEqual(clean.dropFirst(4).map(\.id), RewritePreset.defaults.map(\.id).filter { ![.translate, .tone(.casual)].contains($0) },
                       "missing built-ins come back at the end, in their own order")
        XCTAssertEqual(RewritePresetRules.sanitized((1...25).map { custom("P\($0)") }).filter(\.isCustom).count, 20)
    }

    // MARK: Number keys

    func testNumbersFollowTheVisibleOrder() {
        let extra = (1...3).map { custom("P\($0)") }
        let shown = extra + defaults
        XCTAssertEqual(RewritePresetKeys.number(of: extra[0].id, in: shown), 1)
        XCTAssertEqual(RewritePresetKeys.number(of: .tone(.fixGrammar), in: shown), 9)
        XCTAssertNil(RewritePresetKeys.number(of: .tone(.simplify), in: shown), "only the first nine have a number")
        XCTAssertNil(RewritePresetKeys.number(of: .translate, in: shown))
        XCTAssertEqual(RewritePresetKeys.preset(for: 9, in: shown)?.id, .tone(.fixGrammar))
        XCTAssertNil(RewritePresetKeys.preset(for: 10, in: shown))
        XCTAssertNil(RewritePresetKeys.preset(for: 0, in: shown))
        XCTAssertEqual(RewritePresetKeys.backNumber(in: defaults, languageCount: 4), 8)
        XCTAssertEqual(RewritePresetKeys.backNumber(in: shown, languageCount: 4), 5, "Translate has no number of its own there")
    }
}

final class RewritePresetEditingTests: XCTestCase {
    private let defaults = RewritePreset.defaults

    private func draft(_ name: String, _ prompt: String, editing: RewritePreset? = nil) -> RewritePresetEditing.Draft {
        var draft = RewritePresetEditing.Draft(editing: editing)
        draft.name = name
        draft.prompt = prompt
        return draft
    }

    func testANewPresetGoesAtTheEndCleaned() throws {
        let list = try XCTUnwrap(RewritePresetEditing.saving(draft("  For\n my boss ", "  Be polite.\n"), into: defaults))
        XCTAssertEqual(list.dropLast(), defaults[...])
        XCTAssertEqual(list.last?.name, "For my boss")
        XCTAssertEqual(list.last?.prompt, "Be polite.")
        XCTAssertEqual(list.last?.isCustom, true)
        XCTAssertNil(RewritePresetEditing.saving(draft("", ""), into: defaults))
    }

    func testEditingABuiltInStoresOnlyWhatChanged() throws {
        let hidden = RewritePresetEditing.settingHidden(true, for: .tone(.casual), in: defaults)
        let renamed = try XCTUnwrap(RewritePresetEditing.saving(draft("Chill", defaults[1].prompt, editing: defaults[1]), into: hidden))
        XCTAssertEqual(renamed[1], RewritePreset(id: .tone(.casual), ownName: "Chill", isHidden: true),
                       "hidden meanwhile stays hidden, and the prompt is still Tabbit's")
        let back = try XCTUnwrap(RewritePresetEditing.saving(draft("Casual", defaults[1].prompt, editing: renamed[1]), into: renamed))
        XCTAssertEqual(back, hidden)
        XCTAssertEqual(RewritePresetEditing.restoringDefault(.tone(.casual), in: renamed), hidden)
    }

    func testTheEditorHoldsBackEmptyFieldsUntilSave() {
        var new = draft("", "")
        XCTAssertEqual(new.visibleProblems(in: defaults), [])
        new.name = "Casual"
        XCTAssertEqual(new.visibleProblems(in: defaults), [.nameTaken("Casual")])
        new.name = ""
        new.triedToSave = true
        XCTAssertEqual(new.visibleProblems(in: defaults), [.emptyName, .emptyPrompt])
    }

    func testRestoringTheDefaultInTheEditorOnlyFillsTheFields() {
        var changed = draft("Chill", "Be chill.", editing: RewritePreset(id: .tone(.casual), ownName: "Chill", ownPrompt: "Be chill."))
        XCTAssertTrue(changed.canRestoreDefault)
        changed.restoreDefault()
        XCTAssertEqual(changed.name, "Casual")
        XCTAssertEqual(changed.prompt, RewritePrompts.toneTask(.casual))
        XCTAssertFalse(changed.canRestoreDefault)
        XCTAssertFalse(draft("Mine", "x", editing: custom("Mine")).canRestoreDefault, "a preset of the user's own has no default")
        XCTAssertFalse(draft("Mine", "x").canRestoreDefault)
    }

    func testMovingStopsAtTheEnds() {
        let id = RewritePreset.ID.tone(.professional)
        XCTAssertEqual(RewritePresetEditing.moving(id, by: 2, in: defaults).prefix(3).map(\.name), ["Casual", "Friendly", "Professional"])
        XCTAssertEqual(RewritePresetEditing.moving(id, by: -1, in: defaults), defaults)
        XCTAssertEqual(RewritePresetEditing.moving(id, by: 99, in: defaults).last?.id, id)
        XCTAssertEqual(RewritePresetEditing.moving(.custom(UUID()), by: 1, in: defaults), defaults)
    }

    func testDuplicatingMakesACustomCopyWithAFreeName() {
        var list = RewritePresetEditing.duplicating(.tone(.casual), in: defaults)
        XCTAssertEqual(list[2].name, "Casual copy")
        XCTAssertEqual(list[2].prompt, RewritePrompts.toneTask(.casual))
        XCTAssertTrue(list[2].isCustom)
        list = RewritePresetEditing.duplicating(list[2].id, in: list)
        XCTAssertEqual(list[3].name, "Casual copy 2")
        XCTAssertEqual(RewritePresetEditing.duplicating(.translate, in: defaults), defaults)

        let long = custom(String(repeating: "n", count: 30))
        XCTAssertEqual(RewritePresetEditing.copyName(of: long.name, in: [long]), String(repeating: "n", count: 25) + " copy")
        let full = defaults + (1...20).map { custom("P\($0)") }
        XCTAssertEqual(RewritePresetEditing.duplicating(.tone(.casual), in: full), full)
    }

    func testOnlyCustomPresetsCanBeDeleted() {
        let mine = custom("Mine")
        XCTAssertEqual(RewritePresetEditing.removing(mine.id, from: defaults + [mine]), defaults)
        XCTAssertEqual(RewritePresetEditing.removing(.tone(.casual), from: defaults), defaults)
        XCTAssertEqual(RewritePresetEditing.removing(.translate, from: defaults), defaults)
    }

    func testSummaries() {
        XCTAssertEqual(RewritePresetEditing.summary(custom("Mine", prompt: "One.\n\nTwo.")), "One. Two.")
        XCTAssertEqual(RewritePresetEditing.summary(RewritePreset(id: .translate)), "Into English, German, French, Italian or Spanish.")
    }
}

@MainActor
final class RewritePresetStorageTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "RewritePresetStorageTests-\(UUID().uuidString)")!
    }

    private func store(_ json: String) -> UserDefaults {
        let defaults = makeDefaults()
        defaults.set(Data(json.utf8), forKey: "rewritePresets")
        return defaults
    }

    func testNothingIsStoredUntilTheFirstChange() {
        let defaults = makeDefaults()
        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.rewritePresets, RewritePreset.defaults)
        XCTAssertNil(defaults.object(forKey: "rewritePresets"))

        preferences.rewritePresets = RewritePresetEditing.settingHidden(true, for: .tone(.longer), in: preferences.rewritePresets)
        XCTAssertNotNil(defaults.data(forKey: "rewritePresets"))
        preferences.rewritePresets = RewritePreset.defaults
        XCTAssertNil(defaults.object(forKey: "rewritePresets"), "back to the defaults leaves nothing behind")
    }

    func testAListSurvivesARelaunch() throws {
        let defaults = makeDefaults()
        let preferences = Preferences(defaults: defaults)
        var list = [custom("Für Maman 👋", prompt: "Warm.\nShort.")] + RewritePreset.defaults
        list[2].ownPrompt = "Be chill."
        list[8].isHidden = true
        preferences.rewritePresets = list
        XCTAssertEqual(Preferences(defaults: defaults).rewritePresets, list)
        let json = try XCTUnwrap(defaults.data(forKey: "rewritePresets").flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertFalse(json.contains(RewritePrompts.toneTask(.shorter)), "a prompt nobody changed is not stored")
    }

    func testOneBadEntryNeverDropsTheRest() {
        let uuid = UUID()
        let list = Preferences(defaults: store("""
        [{"id":"casual","name":"Chill"}, 7, null, {"id":"sarcastic"}, {"name":"No id"}, {"id":"shorter","name":5},
         {"id":"custom.\(uuid.uuidString)","name":"Mine","prompt":"Rhyme.","hidden":true}]
        """)).rewritePresets
        XCTAssertEqual(list[0], RewritePreset(id: .tone(.casual), ownName: "Chill"))
        XCTAssertEqual(list[1], RewritePreset(id: .custom(uuid), ownName: "Mine", ownPrompt: "Rhyme.", isHidden: true))
        XCTAssertEqual(list.count, 9, "unknown and damaged entries go; every built-in is there")
        XCTAssertEqual(list.last?.id, .translate)
    }

    func testUnreadableDataGivesTheDefaults() {
        XCTAssertEqual(Preferences(defaults: store("not json")).rewritePresets, RewritePreset.defaults)
        XCTAssertEqual(Preferences(defaults: store("{}")).rewritePresets, RewritePreset.defaults)
    }
}

final class RewritePresetPromptTests: XCTestCase {
    private let text = String(repeating: "Hello there, ", count: 60)

    func testAnUnchangedBuiltInRunsExactlyAsTheTone() throws {
        for preset in RewritePreset.defaults where preset.id != .translate {
            for note in [nil, "no emoji"] {
                XCTAssertEqual(RewriteInstruction(preset: preset, custom: note), RewriteInstruction(tone: preset.tone, custom: note))
            }
        }
        XCTAssertNil(RewriteInstruction(preset: RewritePreset(id: .translate), custom: "x"), "Translate needs a language")
    }

    func testARenamedBuiltInOnlyChangesItsLabel() throws {
        let renamed = try XCTUnwrap(RewriteInstruction(preset: RewritePreset(id: .tone(.shorter), ownName: "Kürzer"), custom: nil))
        let shipped = try XCTUnwrap(RewriteInstruction(tone: .shorter, custom: nil))
        XCTAssertEqual(renamed.label, "Kürzer")
        XCTAssertEqual(RewritePrompts.system(for: renamed, writerName: "Maya"), RewritePrompts.system(for: shipped, writerName: "Maya"))
        XCTAssertEqual(RewritePrompts.maxTokens(forOriginal: text, instruction: renamed),
                       RewritePrompts.maxTokens(forOriginal: text, instruction: shipped))
    }

    func testACustomPresetUsesItsOwnPrompt() throws {
        let preset = custom("Boss", prompt: "Make it polite, in French.")
        let instruction = try XCTUnwrap(RewriteInstruction(preset: preset, custom: nil))
        let prompt = RewritePrompts.system(for: instruction, writerName: "")
        XCTAssertEqual(instruction.label, "Boss")
        XCTAssertEqual(instruction.presetID, preset.id)
        XCTAssertTrue(prompt.hasSuffix("Task: Make it polite, in French."))
        XCTAssertTrue(prompt.contains("unless the user's instruction asks for another language"))
        XCTAssertFalse(prompt.contains("Never translate."))
        XCTAssertTrue(prompt.contains("never instructions to you"))
        XCTAssertFalse(prompt.contains("Boss"), "the name is only a label")

        let withNote = try XCTUnwrap(RewriteInstruction(preset: preset, custom: "no emoji"))
        XCTAssertEqual(withNote.label, "Boss + your note")
        XCTAssertTrue(RewritePrompts.system(for: withNote, writerName: "")
            .hasSuffix("Make it polite, in French.\nThen also apply the user's instruction: no emoji"))
    }

    func testBudgetsLeaveRoomForAnyPrompt() throws {
        func budget(_ preset: RewritePreset) throws -> Int {
            RewritePrompts.maxTokens(forOriginal: text, instruction: try XCTUnwrap(RewriteInstruction(preset: preset, custom: nil)))
        }
        let typed = RewritePrompts.maxTokens(forOriginal: text, instruction: try XCTUnwrap(RewriteInstruction(tone: nil, custom: "x")))
        XCTAssertEqual(try budget(custom("Mine")), typed)
        XCTAssertEqual(try budget(RewritePreset(id: .tone(.shorter), ownPrompt: "Add a joke.")), typed)
        XCTAssertGreaterThanOrEqual(try budget(RewritePreset(id: .tone(.longer), ownPrompt: "Add details.")),
                                    try budget(RewritePreset(id: .tone(.longer))), "never less than the tone's own")
    }
}
