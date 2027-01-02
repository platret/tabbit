import Foundation

/// A text shortcut the user set up: typing `trigger` (e.g. ";addr") offers `expansion` (e.g. their address)
/// as the suggestion, and the accept keys swap the trigger for it. Entered by the user in Settings and stored
/// only in Preferences. The list is never put in the model's prompt and never learned from; once a shortcut is
/// expanded, its text is part of the field like anything else the user writes there.
struct TextShortcut: Codable, Hashable, Identifiable {
    /// ";" and then 1 to 20 letters, digits, "-" or "_". Matched without regard to case.
    var trigger: String
    /// What the trigger turns into. May span several lines and hold placeholders like `{date}` (`TextShortcutExpander`).
    var expansion: String

    var id: String { trigger.lowercased() }
}

/// A shortcut ready to apply in one field: the trigger exactly as it was typed there, and the text replacing it.
struct ShortcutExpansion: Equatable {
    /// The trigger exactly as typed in the field (its case may differ from the saved one).
    var trigger: String
    /// The expansion with its placeholders filled in.
    var text: String
}

/// What makes a shortcut valid, with the messages Settings shows when one is not.
enum TextShortcutRules {
    static let maxCount = 100
    static let maxExpansionLength = 2000
    static let maxTriggerBodyLength = 20
    static let triggerMark: Character = ";"

    /// ";" and then 1 to `maxTriggerBodyLength` letters, digits, "-" or "_" (letters from any language).
    static func isValidTrigger(_ trigger: String) -> Bool {
        guard trigger.first == triggerMark else { return false }
        let body = trigger.dropFirst()
        return (1...maxTriggerBodyLength).contains(body.count) && body.allSatisfy(isTriggerCharacter)
    }

    static func isTriggerCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "-" || character == "_"
    }

    enum Problem: Equatable {
        case badTrigger
        /// Carries the trigger the user already has, as saved.
        case duplicateTrigger(String)
        case emptyExpansion
        case expansionTooLong
        case tooMany

        var message: String {
            switch self {
            case .badTrigger: return tr("Start with ; and then up to 20 letters or numbers, like ;addr.")
            case .duplicateTrigger(let trigger): return tr("You already have a shortcut called \(trigger).")
            case .emptyExpansion: return tr("Add the text it turns into.")
            case .expansionTooLong: return tr("Keep it under 2,000 characters.")
            case .tooMany: return tr("You can have up to 100 shortcuts.")
            }
        }
    }

    /// Everything wrong with saving `trigger` → `expansion` into `existing`, in the order Settings lists them.
    /// `replacing` is the shortcut being edited: it does not count as a duplicate of itself or towards the limit.
    static func problems(trigger: String, expansion: String, existing: [TextShortcut],
                         replacing: TextShortcut? = nil) -> [Problem] {
        var problems: [Problem] = []
        let others = existing.filter { $0.id != replacing?.id }
        if others.count >= maxCount {
            problems.append(.tooMany)
        }
        if !isValidTrigger(trigger) {
            problems.append(.badTrigger)
        } else if let twin = others.first(where: { $0.id == trigger.lowercased() }) {
            problems.append(.duplicateTrigger(twin.trigger))
        }
        if expansion.allSatisfy(\.isWhitespace) {
            problems.append(.emptyExpansion)
        } else if expansion.count > maxExpansionLength {
            problems.append(.expansionTooLong)
        }
        return problems
    }

    /// Shortcuts as loaded from disk, made safe to use: invalid ones and later duplicates (in any case) go,
    /// and at most `maxCount` stay.
    static func sanitized(_ shortcuts: [TextShortcut]) -> [TextShortcut] {
        var seen: Set<String> = []
        var kept: [TextShortcut] = []
        for shortcut in shortcuts where kept.count < maxCount {
            guard isValidTrigger(shortcut.trigger),
                  !shortcut.expansion.allSatisfy(\.isWhitespace),
                  shortcut.expansion.count <= maxExpansionLength,
                  seen.insert(shortcut.id).inserted else { continue }
            kept.append(shortcut)
        }
        return kept
    }
}

/// Finds the shortcut whose trigger the user just typed.
enum TextShortcutMatcher {
    /// Characters that may stand right before a trigger besides whitespace: opening brackets and quotes.
    static let openingCharacters: Set<Character> = ["(", "[", "{", "\"", "'", "\u{201C}", "\u{2018}", "\u{00AB}"]

    /// The shortcut whose trigger ends `prefix` as a whole word (ignoring case): at the start of the text, or
    /// after whitespace or an opening bracket or quote. Nil when none does.
    static func match(prefix: String, shortcuts: [TextShortcut]) -> TextShortcut? {
        guard prefix.last.map(TextShortcutRules.isTriggerCharacter) == true,
              let mark = prefix.lastIndex(of: TextShortcutRules.triggerMark) else { return nil }
        if mark > prefix.startIndex {
            let before = prefix[prefix.index(before: mark)]
            guard before.isWhitespace || openingCharacters.contains(before) else { return nil }
        }
        let typed = prefix[mark...]
        guard TextShortcutRules.isValidTrigger(String(typed)) else { return nil }
        let key = typed.lowercased()
        return shortcuts.first { $0.id == key }
    }
}

/// Fills in the placeholders of an expansion: `{date}`, `{time}` and `{weekday}`, written exactly so. A date and
/// a weekday may be moved by whole days: `{date+7}` is a week from now, `{weekday-1}` was yesterday. Nothing else
/// is ever read (never the clipboard).
enum TextShortcutExpander {
    static func expand(_ expansion: String, now: Date = Date(), locale: Locale = .autoupdatingCurrent,
                       timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return expansion.replacing(/\{(?:(time)|(date|weekday)([+-][0-9]{1,4})?)\}/) { match in
            guard let name = match.output.2 else {
                return format(now, date: .none, time: .short, locale: locale, timeZone: timeZone)
            }
            // Whole calendar days, so a clock change in between does not land on the day before.
            let days = match.output.3.flatMap { Int($0) } ?? 0
            guard let day = calendar.date(byAdding: .day, value: days, to: now) else { return String(match.output.0) }
            return name == "date" ? format(day, date: .medium, time: .none, locale: locale, timeZone: timeZone)
                : weekday(day, locale: locale, timeZone: timeZone)
        }
    }

    /// The day's name on its own ("Tuesday"), in the Mac's language.
    private static func weekday(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("cccc")
        return formatter.string(from: date)
    }

    private static func format(_ date: Date, date dateStyle: DateFormatter.Style, time timeStyle: DateFormatter.Style,
                               locale: Locale, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter.string(from: date)
    }
}

/// The one line of grey text shown for a shortcut: an arrow, the first line of the expansion, and " …" when
/// more lines follow (accepting inserts all of them).
enum ShortcutPreview {
    static func text(_ expansion: String, maxLength: Int = 60) -> String {
        let lines = expansion.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let index = lines.firstIndex(where: { !$0.isEmpty }) else { return "" }
        var first = lines[index]
        if first.count > maxLength {
            first = String(first.prefix(max(1, maxLength - 1))).trimmingCharacters(in: .whitespaces) + "…"
        }
        let more = lines[(index + 1)...].contains { !$0.isEmpty }
        return " → " + first + (more ? " …" : "")
    }
}
