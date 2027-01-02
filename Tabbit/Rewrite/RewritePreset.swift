import Foundation

/// One choice in the rewrite panel: a built-in tone, Translate, or a preset the user made. The list, its order and
/// what is hidden are the user's (Settings › Rewrite), stored only in `Preferences.rewritePresets`. A preset's prompt
/// goes to the model when the user picks it; it is never logged and never learned from.
struct RewritePreset: Codable, Equatable, Identifiable {
    /// Stored as "professional", "translate" or "custom.<UUID>".
    enum ID: Hashable, RawRepresentable, Codable {
        case tone(RewriteTone)
        case translate
        case custom(UUID)

        private static let translateValue = "translate"
        private static let customPrefix = "custom."

        /// nil for an ID this version does not know, such as a tone from a later Tabbit.
        init?(rawValue: String) {
            if let tone = RewriteTone(rawValue: rawValue) {
                self = .tone(tone)
            } else if rawValue == Self.translateValue {
                self = .translate
            } else if rawValue.hasPrefix(Self.customPrefix),
                      let uuid = UUID(uuidString: String(rawValue.dropFirst(Self.customPrefix.count))) {
                self = .custom(uuid)
            } else {
                return nil
            }
        }

        var rawValue: String {
            switch self {
            case .tone(let tone): return tone.rawValue
            case .translate: return Self.translateValue
            case .custom(let uuid): return Self.customPrefix + uuid.uuidString
            }
        }
    }

    let id: ID
    /// The name the user gave it. nil on Translate and on a built-in still called what Tabbit calls it, so a later
    /// Tabbit can improve what nobody changed. Always set on a custom preset.
    var ownName: String?
    /// The prompt the user wrote; nil under the same rule as `ownName`.
    var ownPrompt: String?
    /// Left out of the panel, but kept in Settings.
    var isHidden: Bool

    init(id: ID, ownName: String? = nil, ownPrompt: String? = nil, isHidden: Bool = false) {
        self.id = id
        self.ownName = ownName
        self.ownPrompt = ownPrompt
        self.isHidden = isHidden
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ID.self, forKey: .id)
        ownName = try container.decodeIfPresent(String.self, forKey: .ownName)
        ownPrompt = try container.decodeIfPresent(String.self, forKey: .ownPrompt)
        isHidden = try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case ownName = "name"
        case ownPrompt = "prompt"
        case isHidden = "hidden"
    }

    // MARK: What it shows and does

    var tone: RewriteTone? {
        if case .tone(let tone) = id { return tone }
        return nil
    }

    var isCustom: Bool {
        if case .custom = id { return true }
        return false
    }

    var name: String { ownName ?? Self.defaultName(of: id) }

    /// What the model is asked to do. Empty on Translate, which has its own prompt per language.
    var prompt: String { ownPrompt ?? Self.defaultPrompt(of: id) }

    /// SF Symbol shown on the chip and in Settings.
    var symbolName: String {
        switch id {
        case .tone(let tone): return tone.symbolName
        case .translate: return RewriteTranslation.symbolName
        case .custom: return "bookmark"
        }
    }

    /// A built-in with a name or a prompt of the user's own, so there is a default to go back to.
    var isChangedBuiltIn: Bool { tone != nil && (ownName != nil || ownPrompt != nil) }

    static func defaultName(of id: ID) -> String {
        switch id {
        case .tone(let tone): return tone.title
        case .translate: return RewriteTranslation.title
        case .custom: return ""
        }
    }

    static func defaultPrompt(of id: ID) -> String {
        guard case .tone(let tone) = id else { return "" }
        return RewritePrompts.toneTask(tone)
    }

    /// The panel nobody changed: the tones in order, then Translate.
    static let defaults: [RewritePreset] = RewriteTone.allCases.map { RewritePreset(id: .tone($0)) } + [RewritePreset(id: .translate)]
}

/// What makes a preset valid, with the messages Settings and the panel show when one is not.
enum RewritePresetRules {
    static let maxNameLength = 30
    static let maxPromptLength = 1_000
    static let maxCustomCount = 20

    enum Problem: Equatable {
        case tooMany
        case emptyName
        case nameTooLong
        /// Carries the name as the other preset has it.
        case nameTaken(String)
        case emptyPrompt
        case promptTooLong

        var message: String {
            switch self {
            case .tooMany: return tr("You can have up to 20 presets of your own.")
            case .emptyName: return tr("Give it a name.")
            case .nameTooLong: return tr("Keep the name to 30 characters.")
            case .nameTaken(let name): return tr("“\(name)” is already taken. Pick another name.")
            case .emptyPrompt: return tr("Add a prompt.")
            case .promptTooLong: return tr("Keep the prompt to 1,000 characters.")
            }
        }
    }

    /// A name on one line, without stray spaces.
    static func cleanName(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func cleanPrompt(_ prompt: String) -> String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isFull(_ list: [RewritePreset]) -> Bool {
        list.filter(\.isCustom).count >= maxCustomCount
    }

    /// Everything wrong with saving this name and prompt into `existing`, in the order Settings lists them.
    /// `replacing` is the preset being edited: it does not clash with itself or count towards the limit.
    static func problems(name: String, prompt: String, existing: [RewritePreset],
                         replacing: RewritePreset.ID? = nil) -> [Problem] {
        var problems: [Problem] = []
        let name = cleanName(name)
        let prompt = cleanPrompt(prompt)
        if !existing.contains(where: { $0.id == replacing }), isFull(existing) {
            problems.append(.tooMany)
        }
        if name.isEmpty {
            problems.append(.emptyName)
        } else if name.count > maxNameLength {
            problems.append(.nameTooLong)
        } else if let twin = takenNames(in: existing, except: replacing).first(where: { $0.lowercased() == name.lowercased() }) {
            problems.append(.nameTaken(twin))
        }
        if prompt.isEmpty {
            problems.append(.emptyPrompt)
        } else if prompt.count > maxPromptLength {
            problems.append(.promptTooLong)
        }
        return problems
    }

    /// Every name in the list, hidden ones too. A renamed built-in keeps its default name reserved, so
    /// "Restore Default" can never make two presets with one name.
    static func takenNames(in list: [RewritePreset], except id: RewritePreset.ID? = nil) -> [String] {
        list.filter { $0.id != id }.flatMap { $0.tone == nil ? [$0.name] : [$0.name, RewritePreset.defaultName(of: $0.id)] }
    }

    /// The preset with its texts cleaned and cut to the limits. An override that says what the default says is
    /// dropped. nil for a custom preset with no name or no prompt.
    static func normalized(_ preset: RewritePreset) -> RewritePreset? {
        var preset = preset
        preset.ownName = own(preset.ownName.map { cleanPrompt(String(cleanName($0).prefix(maxNameLength))) },
                             unless: RewritePreset.defaultName(of: preset.id))
        preset.ownPrompt = own(preset.ownPrompt.map { cleanPrompt(String(cleanPrompt($0).prefix(maxPromptLength))) },
                               unless: RewritePreset.defaultPrompt(of: preset.id))
        switch preset.id {
        case .tone:
            break
        case .translate:
            preset.ownName = nil
            preset.ownPrompt = nil
        case .custom:
            guard preset.ownName != nil, preset.ownPrompt != nil else { return nil }
        }
        return preset
    }

    private static func own(_ text: String?, unless defaultText: String) -> String? {
        guard let text, !text.isEmpty, text != defaultText else { return nil }
        return text
    }

    /// The list as loaded from disk, made safe to use: later duplicates and presets that cannot work go, texts are
    /// cut to the limits, at most `maxCustomCount` custom presets stay, and built-ins missing from it (new in this
    /// version, or lost) are added at the end.
    static func sanitized(_ list: [RewritePreset]) -> [RewritePreset] {
        var seen: Set<RewritePreset.ID> = []
        var kept: [RewritePreset] = []
        for preset in list {
            guard let preset = normalized(preset), !(preset.isCustom && isFull(kept)), seen.insert(preset.id).inserted else { continue }
            kept.append(preset)
        }
        return kept + RewritePreset.defaults.filter { !seen.contains($0.id) }
    }

    /// The stored JSON as a usable list. An entry that does not decode (damaged, or a tone from a later Tabbit) is
    /// left out on its own; without a readable list at all, the defaults.
    static func decoded(_ data: Data?) -> [RewritePreset] {
        guard let data, let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return RewritePreset.defaults }
        return sanitized(entries.compactMap(\.preset))
    }

    private struct Entry: Decodable {
        let preset: RewritePreset?

        init(from decoder: Decoder) {
            preset = try? RewritePreset(from: decoder)
        }
    }
}

/// Which number key runs which chip. The numbers follow what shows, so hiding a preset frees its number.
enum RewritePresetKeys {
    /// Only the digits 1 to 9: a preset further down is clicked.
    static let maxNumber = 9

    /// - Parameter shown: the presets in the panel, in order, without the hidden ones.
    static func number(of id: RewritePreset.ID, in shown: [RewritePreset]) -> Int? {
        guard let index = shown.firstIndex(where: { $0.id == id }), index < maxNumber else { return nil }
        return index + 1
    }

    static func preset(for number: Int, in shown: [RewritePreset]) -> RewritePreset? {
        guard (1...maxNumber).contains(number), shown.indices.contains(number - 1) else { return nil }
        return shown[number - 1]
    }

    /// The key that leaves the language row: Translate's own number, or the one after the last language when a
    /// language needs that number or Translate has none.
    static func backNumber(in shown: [RewritePreset], languageCount: Int) -> Int {
        guard let own = number(of: .translate, in: shown), own > languageCount else { return languageCount + 1 }
        return own
    }
}
