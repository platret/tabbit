import XCTest
@testable import Tabbit

private func shortcut(_ trigger: String, _ expansion: String = "Some text") -> TextShortcut {
    TextShortcut(trigger: trigger, expansion: expansion)
}

final class ShortcutMatchingTests: XCTestCase {
    private let shortcuts = [shortcut(";addr", "12 Elm Street"), shortcut(";sig", "Best, Alex"), shortcut(";ty", "Thank you!")]

    func testMatchesATriggerAtTheEnd() {
        XCTAssertEqual(TextShortcutMatcher.match(prefix: "Send it to ;addr", shortcuts: shortcuts)?.trigger, ";addr")
        XCTAssertEqual(TextShortcutMatcher.match(prefix: "Thanks ;sig", shortcuts: shortcuts)?.expansion, "Best, Alex")
    }

    func testIgnoresCase() {
        XCTAssertEqual(TextShortcutMatcher.match(prefix: "Hi ;ADDR", shortcuts: shortcuts)?.trigger, ";addr")
        XCTAssertEqual(TextShortcutMatcher.match(prefix: ";Sig", shortcuts: [shortcut(";SIG")])?.trigger, ";SIG")
    }

    func testMatchesAtTheStartAndAfterSpacesNewlinesAndOpeningMarks() {
        for prefix in [";addr", "Hi ;addr", "Hi\n;addr", "Hi\t;addr", "(;addr", "[;addr", "\";addr", "\u{201C};addr", "\u{00AB};addr"] {
            XCTAssertEqual(TextShortcutMatcher.match(prefix: prefix, shortcuts: shortcuts)?.trigger, ";addr", prefix)
        }
    }

    func testNoMatchInsideAWord() {
        for prefix in ["x;addr", "a;addr", "Hi a;addr", "1;addr", ";;addr", ".;addr"] {
            XCTAssertNil(TextShortcutMatcher.match(prefix: prefix, shortcuts: shortcuts), prefix)
        }
    }

    func testTheTriggerMustBeTheWholeWord() {
        XCTAssertNil(TextShortcutMatcher.match(prefix: "Hi ;addrx", shortcuts: shortcuts))
        XCTAssertNil(TextShortcutMatcher.match(prefix: "Hi ;add", shortcuts: shortcuts))
        XCTAssertNil(TextShortcutMatcher.match(prefix: "Hi ;addr ", shortcuts: shortcuts), "a space after it ends the chance")
        XCTAssertNil(TextShortcutMatcher.match(prefix: "Hi ;addr.", shortcuts: shortcuts))
        XCTAssertNil(TextShortcutMatcher.match(prefix: "", shortcuts: shortcuts))
        XCTAssertNil(TextShortcutMatcher.match(prefix: "Hi ;addr", shortcuts: []))
    }

    func testTriggersWithDashesUnderscoresAndAccents() {
        let list = [shortcut(";my-addr"), shortcut(";grüsse"), shortcut(";a_b")]
        XCTAssertEqual(TextShortcutMatcher.match(prefix: "x ;my-addr", shortcuts: list)?.trigger, ";my-addr")
        XCTAssertEqual(TextShortcutMatcher.match(prefix: "x ;GRÜSSE", shortcuts: list)?.trigger, ";grüsse")
        XCTAssertEqual(TextShortcutMatcher.match(prefix: "x ;a_b", shortcuts: list)?.trigger, ";a_b")
        XCTAssertNil(TextShortcutMatcher.match(prefix: "x ;addr", shortcuts: list))
    }
}

final class ShortcutValidationTests: XCTestCase {
    func testValidTriggers() {
        for trigger in [";a", ";addr", ";ADDR", ";my-addr", ";a_b", ";grüsse", ";2fa", ";" + String(repeating: "x", count: 20)] {
            XCTAssertTrue(TextShortcutRules.isValidTrigger(trigger), trigger)
        }
    }

    func testInvalidTriggers() {
        for trigger in ["", ";", "addr", "a;ddr", ";a b", ";addr ", " ;addr", ";a.b", ";a/b", ";;a", ";" + String(repeating: "x", count: 21)] {
            XCTAssertFalse(TextShortcutRules.isValidTrigger(trigger), trigger)
        }
    }

    func testAGoodShortcutHasNoProblems() {
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";addr", expansion: "12 Elm Street", existing: []), [])
    }

    func testBadTrigger() {
        XCTAssertEqual(TextShortcutRules.problems(trigger: "addr", expansion: "x", existing: []), [.badTrigger])
        XCTAssertEqual(TextShortcutRules.Problem.badTrigger.message,
                       "Start with ; and then up to 20 letters or numbers, like ;addr.")
    }

    func testDuplicatesInAnyCase() {
        let existing = [shortcut(";Addr")]
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";addr", expansion: "x", existing: existing), [.duplicateTrigger(";Addr")])
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";ADDR", expansion: "x", existing: existing), [.duplicateTrigger(";Addr")])
        XCTAssertEqual(TextShortcutRules.Problem.duplicateTrigger(";Addr").message, "You already have a shortcut called ;Addr.")
    }

    func testEditingTheSameShortcutIsNotADuplicate() {
        let addr = shortcut(";addr")
        let existing = [addr, shortcut(";sig")]
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";addr", expansion: "new", existing: existing, replacing: addr), [])
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";ADDR", expansion: "new", existing: existing, replacing: addr), [])
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";sig", expansion: "new", existing: existing, replacing: addr),
                       [.duplicateTrigger(";sig")], "renaming onto another one is")
    }

    func testEmptyExpansion() {
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";a", expansion: "", existing: []), [.emptyExpansion])
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";a", expansion: " \n\t", existing: []), [.emptyExpansion])
        XCTAssertEqual(TextShortcutRules.Problem.emptyExpansion.message, "Add the text it turns into.")
    }

    func testExpansionLength() {
        let limit = String(repeating: "a", count: 2000)
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";a", expansion: limit, existing: []), [])
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";a", expansion: limit + "a", existing: []), [.expansionTooLong])
        XCTAssertEqual(TextShortcutRules.Problem.expansionTooLong.message, "Keep it under 2,000 characters.")
    }

    func testAtMostAHundred() {
        let ninetyNine = (0..<99).map { shortcut(";s\($0)") }
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";new", expansion: "x", existing: ninetyNine), [])
        let hundred = ninetyNine + [shortcut(";s99")]
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";new", expansion: "x", existing: hundred), [.tooMany])
        XCTAssertEqual(TextShortcutRules.problems(trigger: ";s5", expansion: "changed", existing: hundred, replacing: hundred[5]), [],
                       "editing one of a full list is fine")
        XCTAssertEqual(TextShortcutRules.Problem.tooMany.message, "You can have up to 100 shortcuts.")
    }

    func testEveryProblemAtOnce() {
        let hundred = (0..<100).map { shortcut(";s\($0)") }
        XCTAssertEqual(TextShortcutRules.problems(trigger: "bad", expansion: "", existing: hundred),
                       [.tooMany, .badTrigger, .emptyExpansion])
    }

    func testSanitizedDropsInvalidAndLaterDuplicatesAndCaps() {
        let loaded = [
            shortcut(";addr", "first"), shortcut("nope"), shortcut(";ADDR", "second"), shortcut(";empty", "  "),
            shortcut(";long", String(repeating: "a", count: 2001)), shortcut(";sig", "Best"),
        ]
        XCTAssertEqual(TextShortcutRules.sanitized(loaded), [shortcut(";addr", "first"), shortcut(";sig", "Best")])

        let many = (0..<130).map { shortcut(";s\($0)") }
        XCTAssertEqual(TextShortcutRules.sanitized(many), Array(many.prefix(100)))
    }
}

final class ShortcutPlaceholderTests: XCTestCase {
    private let zurich = TimeZone(identifier: "Europe/Zurich")!
    /// 15 December 2026, 14:05 in Zurich.
    private var now: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zurich
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 14, minute: 5))!
    }

    private func expand(_ text: String, _ locale: String) -> String {
        TextShortcutExpander.expand(text, now: now, locale: Locale(identifier: locale), timeZone: zurich)
            .replacingOccurrences(of: "\u{202F}", with: " ") // the narrow space some locales put before AM/PM
    }

    func testDateAndTimeInEnglish() {
        XCTAssertEqual(expand("Today is {date}.", "en_US"), "Today is Dec 15, 2026.")
        XCTAssertEqual(expand("At {time}", "en_US"), "At 2:05 PM")
        XCTAssertEqual(expand("{date}, {time}, {date}", "en_US"), "Dec 15, 2026, 2:05 PM, Dec 15, 2026")
    }

    func testDateAndTimeInSwissGerman() {
        XCTAssertEqual(expand("{date}", "de_CH"), "15.12.2026")
        XCTAssertEqual(expand("{time}", "de_CH"), "14:05")
    }

    func testTheTimeZoneIsUsed() {
        let tokyo = TextShortcutExpander.expand("{time}", now: now, locale: Locale(identifier: "de_CH"),
                                                timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertEqual(tokyo, "22:05")
    }

    func testTextWithoutPlaceholdersIsUnchanged() {
        let text = "Alex Muster\nBahnhofstrasse 1\n8001 Zürich {not a placeholder}"
        XCTAssertEqual(expand(text, "en_US"), text)
    }

    func testOnlyTheTwoExactPlaceholders() {
        XCTAssertEqual(expand("{clipboard} {DATE} {Time} { date } {date", "en_US"), "{clipboard} {DATE} {Time} { date } {date")
    }
}

final class ShortcutPreviewTests: XCTestCase {
    func testASingleLine() {
        XCTAssertEqual(ShortcutPreview.text("12 Elm Street"), " → 12 Elm Street")
        XCTAssertEqual(ShortcutPreview.text("  padded  "), " → padded")
    }

    func testSeveralLinesShowTheFirstWithAHint() {
        XCTAssertEqual(ShortcutPreview.text("Alex Muster\nBahnhofstrasse 1\n8001 Zürich"), " → Alex Muster …")
        XCTAssertEqual(ShortcutPreview.text("\n\nAlex\n"), " → Alex", "blank lines around it are not more lines")
        XCTAssertEqual(ShortcutPreview.text("\nAlex\n\nZürich"), " → Alex …")
    }

    func testLongTextIsCut() {
        let text = ShortcutPreview.text(String(repeating: "word ", count: 40), maxLength: 20)
        XCTAssertTrue(text.hasSuffix("…"), text)
        XCTAssertLessThanOrEqual(text.count, " → ".count + 20)
    }

    func testNothingVisible() {
        XCTAssertEqual(ShortcutPreview.text(" \n "), "")
    }
}

final class ShortcutEditingTests: XCTestCase {
    /// ";" is how every shortcut starts, so searching Settings for it finds the Shortcuts page.
    func testSearchingForTheTriggerMarkFindsShortcuts() {
        let results = SettingsSearchIndex.search(";")
        XCTAssertEqual(results.first?.title, "Add a shortcut")
        XCTAssertTrue(results.allSatisfy { $0.page == .shortcuts }, "\(results.map(\.title))")
        XCTAssertEqual(SettingsSearchIndex.search("llama.cpp").first?.title, "Credits", "dots still count")
    }

    func testAddingReplacingRemoving() {
        let addr = shortcut(";addr", "12 Elm Street")
        let sig = shortcut(";sig", "Best")
        var list = TextShortcutEditing.adding(addr, to: [])
        list = TextShortcutEditing.adding(sig, to: list)
        XCTAssertEqual(list, [addr, sig])
        XCTAssertEqual(TextShortcutEditing.adding(shortcut(";ADDR"), to: list), list, "no twin in another case")

        let moved = shortcut(";home", "34 Oak Road")
        XCTAssertEqual(TextShortcutEditing.replacing(addr, with: moved, in: list), [moved, sig], "stays in its place")
        XCTAssertEqual(TextShortcutEditing.replacing(shortcut(";gone"), with: moved, in: list), [addr, sig, moved])
        XCTAssertEqual(TextShortcutEditing.removing(shortcut(";ADDR"), from: list), [sig])
    }

    func testFirstLineAndSummary() {
        XCTAssertEqual(TextShortcutEditing.firstLine("\n  Alex Muster  \nZürich"), "Alex Muster")
        XCTAssertEqual(TextShortcutEditing.summary("Alex Muster\nZürich"), "Alex Muster …")
        XCTAssertEqual(TextShortcutEditing.summary("Best, Alex"), "Best, Alex")
        XCTAssertEqual(TextShortcutEditing.firstLine(""), "")
    }

    func testSavingADraft() {
        let addr = shortcut(";addr", "12 Elm Street")
        var draft = TextShortcutEditing.Draft()
        draft.trigger = "  ;sig "
        draft.expansion = "Best,\nAlex"
        XCTAssertEqual(TextShortcutEditing.saving(draft, into: [addr]), [addr, shortcut(";sig", "Best,\nAlex")],
                       "spaces around the trigger are dropped")

        var edit = TextShortcutEditing.Draft(editing: addr)
        XCTAssertEqual(edit.trigger, ";addr")
        edit.expansion = "34 Oak Road"
        XCTAssertEqual(TextShortcutEditing.saving(edit, into: [addr]), [shortcut(";addr", "34 Oak Road")])

        draft.trigger = "sig"
        XCTAssertNil(TextShortcutEditing.saving(draft, into: [addr]))
    }

    func testEmptyFieldsAreOnlyCalledOutAfterSave() {
        var draft = TextShortcutEditing.Draft()
        XCTAssertEqual(draft.visibleProblems(in: []), [])
        draft.trigger = "addr"
        XCTAssertEqual(draft.visibleProblems(in: []), [.badTrigger], "a bad trigger shows while typing")
        draft.trigger = ";addr"
        XCTAssertEqual(draft.visibleProblems(in: [shortcut(";Addr")]), [.duplicateTrigger(";Addr")])
        XCTAssertEqual(draft.visibleProblems(in: []), [])
        draft.triedToSave = true
        XCTAssertEqual(draft.visibleProblems(in: []), [.emptyExpansion])
    }

    func testFull() {
        XCTAssertFalse(TextShortcutEditing.isFull((0..<99).map { shortcut(";s\($0)") }))
        XCTAssertTrue(TextShortcutEditing.isFull((0..<100).map { shortcut(";s\($0)") }))
    }
}

@MainActor
final class ShortcutPreferencesTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "ShortcutPreferencesTests-\(UUID().uuidString)")!
    }

    func testNoShortcutsToStartWith() {
        XCTAssertEqual(Preferences(defaults: makeDefaults()).textShortcuts, [])
    }

    func testShortcutsPersist() {
        let defaults = makeDefaults()
        let list = [shortcut(";addr", "Alex Muster\nBahnhofstrasse 1\n8001 Zürich"), shortcut(";date", "Today is {date}")]
        Preferences(defaults: defaults).textShortcuts = list
        XCTAssertEqual(Preferences(defaults: defaults).textShortcuts, list)
    }

    func testCorruptDataLoadsAsNoShortcuts() {
        let defaults = makeDefaults()
        defaults.set(Data("not json".utf8), forKey: Preferences.Keys.textShortcuts)
        XCTAssertEqual(Preferences(defaults: defaults).textShortcuts, [])
    }

    func testInvalidAndDuplicateShortcutsAreDroppedOnLoad() throws {
        let defaults = makeDefaults()
        let stored = [shortcut(";addr", "one"), shortcut(";ADDR", "two"), shortcut("bad", "three"), shortcut(";sig", "")]
        defaults.set(try JSONEncoder().encode(stored), forKey: Preferences.Keys.textShortcuts)
        XCTAssertEqual(Preferences(defaults: defaults).textShortcuts, [shortcut(";addr", "one")])
    }
}
