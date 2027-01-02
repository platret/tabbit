import Foundation

/// Pure helpers behind the Rewrite page and the panel's "Save as preset", kept out of the views so they can be
/// tested. What a preset may be is `RewritePresetRules`; this is the list editing and what the editor says.
enum RewritePresetEditing {
    /// The preset being written.
    struct Draft: Equatable {
        var name = ""
        var prompt = ""
        /// The saved preset being changed; nil for a new one.
        var original: RewritePreset?
        /// Save was pressed: from now on every problem shows, empty fields included.
        var triedToSave = false

        init(editing original: RewritePreset? = nil) {
            self.original = original
            name = original?.name ?? ""
            prompt = original?.prompt ?? ""
        }

        func problems(in existing: [RewritePreset]) -> [RewritePresetRules.Problem] {
            RewritePresetRules.problems(name: name, prompt: prompt, existing: existing, replacing: original?.id)
        }

        /// The problems to show right now. Before the first Save, an empty field is not called out yet (the user
        /// just has not got to it), but everything else shows while typing.
        func visibleProblems(in existing: [RewritePreset]) -> [RewritePresetRules.Problem] {
            let all = problems(in: existing)
            return triedToSave ? all : all.filter { $0 != .emptyName && $0 != .emptyPrompt }
        }

        /// A built-in whose fields say something else than Tabbit's own text.
        var canRestoreDefault: Bool {
            guard let original, original.tone != nil else { return false }
            return RewritePresetRules.cleanName(name) != RewritePreset.defaultName(of: original.id)
                || RewritePresetRules.cleanPrompt(prompt) != RewritePreset.defaultPrompt(of: original.id)
        }

        /// Puts Tabbit's own text back into the fields. Nothing is stored until Save.
        mutating func restoreDefault() {
            guard canRestoreDefault, let original else { return }
            name = RewritePreset.defaultName(of: original.id)
            prompt = RewritePreset.defaultPrompt(of: original.id)
        }
    }

    /// Saves the draft into `list`: a new preset goes at the end, an edited one stays where it was, hidden or not.
    /// Nil when the draft has problems (nothing changes then).
    static func saving(_ draft: Draft, into list: [RewritePreset]) -> [RewritePreset]? {
        guard draft.problems(in: list).isEmpty else { return nil }
        var preset = list.first { $0.id == draft.original?.id } ?? RewritePreset(id: .custom(UUID()))
        preset.ownName = draft.name
        preset.ownPrompt = draft.prompt
        guard let saved = RewritePresetRules.normalized(preset) else { return nil }
        guard let index = list.firstIndex(where: { $0.id == saved.id }) else { return list + [saved] }
        var list = list
        list[index] = saved
        return list
    }

    /// Moves a preset by `steps` places (negative is up), stopping at the ends of the list.
    static func moving(_ id: RewritePreset.ID, by steps: Int, in list: [RewritePreset]) -> [RewritePreset] {
        guard let from = list.firstIndex(where: { $0.id == id }) else { return list }
        let to = min(max(from + steps, 0), list.count - 1)
        guard to != from else { return list }
        var list = list
        list.insert(list.remove(at: from), at: to)
        return list
    }

    static func settingHidden(_ isHidden: Bool, for id: RewritePreset.ID, in list: [RewritePreset]) -> [RewritePreset] {
        list.map { preset in
            var preset = preset
            if preset.id == id { preset.isHidden = isHidden }
            return preset
        }
    }

    /// A custom copy right after the original, with a free name. Unchanged for Translate and when the list is full.
    static func duplicating(_ id: RewritePreset.ID, in list: [RewritePreset]) -> [RewritePreset] {
        guard id != .translate, !RewritePresetRules.isFull(list),
              let index = list.firstIndex(where: { $0.id == id }) else { return list }
        let copy = RewritePreset(id: .custom(UUID()), ownName: copyName(of: list[index].name, in: list), ownPrompt: list[index].prompt)
        var list = list
        list.insert(copy, at: index + 1)
        return list
    }

    /// "Casual copy", then "Casual copy 2" and so on, cut to fit the name limit.
    static func copyName(of name: String, in list: [RewritePreset]) -> String {
        let taken = Set(RewritePresetRules.takenNames(in: list).map { $0.lowercased() })
        let base = name.replacing(/\ copy( \d+)?$/, with: "")
        var number = 1
        while true {
            let suffix = number == 1 ? " copy" : " copy \(number)"
            let room = RewritePresetRules.maxNameLength - suffix.count
            let candidate = RewritePresetRules.cleanName(String(base.prefix(room)) + suffix)
            if !taken.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
    }

    /// Deletes a custom preset. Built-ins and Translate stay: they can only be hidden.
    static func removing(_ id: RewritePreset.ID, from list: [RewritePreset]) -> [RewritePreset] {
        list.filter { !($0.id == id && $0.isCustom) }
    }

    /// Gives a built-in its own name and prompt back. It stays where it is, hidden or not.
    static func restoringDefault(_ id: RewritePreset.ID, in list: [RewritePreset]) -> [RewritePreset] {
        list.map { $0.id == id && !$0.isCustom ? RewritePreset(id: id, isHidden: $0.isHidden) : $0 }
    }

    /// The grey line under the name in Settings: the prompt on one line, or what Translate offers.
    static func summary(_ preset: RewritePreset) -> String {
        guard preset.id != .translate else {
            let languages = WritingLanguage.allCases.map { tr(AppText(key: $0.name)) }
            let locale = AppTexts.shared.language.locale ?? Locale(identifier: "en_GB")
            return tr("Into \(languages.formatted(.list(type: .or).locale(locale))).")
        }
        return RewritePresetRules.cleanName(preset.prompt)
    }
}
