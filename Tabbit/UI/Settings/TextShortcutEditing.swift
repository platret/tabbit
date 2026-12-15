import Foundation

/// Pure helpers behind the Shortcuts page, kept out of the views so they can be tested. The rules themselves
/// (what a trigger may be, the limits) are `TextShortcutRules`; this is the list editing and what the editor says.
enum TextShortcutEditing {
    /// The shortcut being written in the editor.
    struct Draft: Equatable {
        var trigger = ""
        var expansion = ""
        /// The saved shortcut being changed; nil for a new one.
        var original: TextShortcut?
        /// Save was pressed: from now on every problem shows, empty fields included.
        var triedToSave = false

        init(editing original: TextShortcut? = nil) {
            self.original = original
            trigger = original?.trigger ?? ""
            expansion = original?.expansion ?? ""
        }

        /// The trigger without stray spaces around it.
        var cleanTrigger: String { trigger.trimmingCharacters(in: .whitespacesAndNewlines) }

        var shortcut: TextShortcut { TextShortcut(trigger: cleanTrigger, expansion: expansion) }

        func problems(in existing: [TextShortcut]) -> [TextShortcutRules.Problem] {
            TextShortcutRules.problems(trigger: cleanTrigger, expansion: expansion, existing: existing, replacing: original)
        }

        /// The problems to show right now. Before the first Save, an empty field is not called out yet (the user
        /// just has not got to it), but everything else shows while typing.
        func visibleProblems(in existing: [TextShortcut]) -> [TextShortcutRules.Problem] {
            let all = problems(in: existing)
            guard !triedToSave else { return all }
            return all.filter { problem in
                switch problem {
                case .badTrigger: return !cleanTrigger.isEmpty
                case .emptyExpansion: return false
                case .duplicateTrigger, .expansionTooLong, .tooMany: return true
                }
            }
        }
    }

    /// Saves the draft into `list`: a new shortcut goes at the end, an edited one stays where it was.
    /// Nil when the draft has problems (nothing changes then).
    static func saving(_ draft: Draft, into list: [TextShortcut]) -> [TextShortcut]? {
        guard draft.problems(in: list).isEmpty else { return nil }
        if let original = draft.original {
            return replacing(original, with: draft.shortcut, in: list)
        }
        return adding(draft.shortcut, to: list)
    }

    /// Adds at the end, unless a shortcut with the same trigger (in any case) is there already.
    static func adding(_ shortcut: TextShortcut, to list: [TextShortcut]) -> [TextShortcut] {
        guard !list.contains(where: { $0.id == shortcut.id }) else { return list }
        return list + [shortcut]
    }

    /// Puts `new` where `old` was; adds it at the end when `old` is gone meanwhile.
    static func replacing(_ old: TextShortcut, with new: TextShortcut, in list: [TextShortcut]) -> [TextShortcut] {
        guard let index = list.firstIndex(where: { $0.id == old.id }) else { return adding(new, to: list) }
        var list = list
        list[index] = new
        return list
    }

    static func removing(_ shortcut: TextShortcut, from list: [TextShortcut]) -> [TextShortcut] {
        list.filter { $0.id != shortcut.id }
    }

    /// The first line with text in it, trimmed, for the list. Empty when there is none.
    static func firstLine(_ expansion: String) -> String {
        expansion.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }

    /// The first line, with " …" when more lines follow, so a multi-line address reads as one.
    static func summary(_ expansion: String) -> String {
        let lines = expansion.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        return firstLine(expansion) + (lines.count > 1 ? " …" : "")
    }

    /// True once the list is full, so the page can turn "Add Shortcut…" off and say why.
    static func isFull(_ list: [TextShortcut]) -> Bool {
        list.count >= TextShortcutRules.maxCount
    }
}
