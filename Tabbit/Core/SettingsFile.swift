import Foundation
import KeyboardShortcuts

/// All of the user's settings as one readable JSON file, to keep as a copy or to move to another Mac. The user saves
/// and loads it themselves; Tabbit never writes one on its own and never sends it anywhere.
///
/// Not in it: what belongs to this Mac (permissions, open at login, the model and its server, the welcome tour, a
/// running pause) and the statistics.
@MainActor
struct SettingsFile {
    static let format = 1
    static let fileExtension = "json"
    /// Far more than full lists need. A larger file is not one of ours.
    static let maxBytes = 5_000_000

    enum Problem: LocalizedError, Equatable {
        case notSettings
        case newerFormat

        var errorDescription: String? {
            switch self {
            case .notSettings: return tr("This is not a \(Brand.name) settings file.")
            case .newerFormat: return tr("This file comes from a newer \(Brand.name). Update \(Brand.name) first, then load it again.")
            }
        }
    }

    /// The global shortcuts live in the KeyboardShortcuts package, not in `Preferences`.
    @MainActor
    struct Hotkeys {
        var get: @MainActor (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut?
        var set: @MainActor (KeyboardShortcuts.Shortcut?, KeyboardShortcuts.Name) -> Void

        static let live = Hotkeys(get: { KeyboardShortcuts.getShortcut(for: $0) },
                                  set: { KeyboardShortcuts.setShortcut($0, for: $1) })
        static let names: [KeyboardShortcuts.Name] = [.toggleGlobally, .toggleCurrentApp, .rewriteSelection]
    }

    private let settings: [String: Any]

    /// Reads a file without changing anything yet.
    init(data: Data) throws {
        guard data.count <= Self.maxBytes,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["app"] as? String == Self.appMark, let format = root["format"] as? Int,
              let settings = root["settings"] as? [String: Any] else { throw Problem.notSettings }
        guard format <= Self.format else { throw Problem.newerFormat }
        self.settings = settings
    }

    /// The file for the settings as they are now.
    static func data(from preferences: Preferences, hotkeys: Hotkeys? = nil) throws -> Data {
        var settings: [String: Any] = [:]
        for field in fields(hotkeys ?? .live) { settings[field.key] = try field.read(preferences) }
        let root: [String: Any] = ["app": appMark, "format": format, "settings": settings]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    enum Mode {
        /// Every setting in the file takes the place of the one here.
        case replace
        /// Only what is missing here comes in: list entries, empty details and notes. What this Mac has stays, and so do
        /// its switches and keys, so nothing can be lost.
        case add
    }

    /// Takes the file's settings over. A setting the file does not have (from an older Tabbit), or that makes no sense,
    /// stays as it is.
    func apply(to preferences: Preferences, mode: Mode = .replace, hotkeys: Hotkeys? = nil) {
        for field in Self.fields(hotkeys ?? .live) {
            guard let value = settings[field.key],
                  let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) else { continue }
            switch mode {
            case .replace: field.write(data, preferences)
            case .add: field.add?(data, preferences)
            }
        }
    }

    static func fileName(on date: Date = Date(), calendar: Calendar = .current) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "\(Brand.name) settings %04d-%02d-%02d.\(fileExtension)", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    private static let appMark = "Tabbit"

    // MARK: Fields

    /// One setting: its name in the file, and how it gets there and back.
    private struct Field {
        let key: String
        let read: (Preferences) throws -> Any
        let write: (Data, Preferences) -> Void
        /// nil for a setting that `Mode.add` leaves alone.
        let add: ((Data, Preferences) -> Void)?

        /// `joined` gets this Mac's value and the file's, and says what adding makes of them.
        init<Value: Encodable>(_ key: String, get: @escaping (Preferences) -> Value,
                               decode: @escaping (Data) -> Value?, joined: ((Value, Value) -> Value)? = nil,
                               set: @escaping (Value, Preferences) -> Void) {
            self.key = key
            read = { try JSONSerialization.jsonObject(with: JSONEncoder().encode(get($0)), options: .fragmentsAllowed) }
            write = { data, preferences in
                if let value = decode(data) { set(value, preferences) }
            }
            add = joined.map { joined in
                { data, preferences in
                    if let value = decode(data) { set(joined(get(preferences), value), preferences) }
                }
            }
        }

        /// A setting stored as it is; `clean` makes a value from outside safe, or refuses it with nil.
        init<Value: Codable>(_ key: String, _ path: ReferenceWritableKeyPath<Preferences, Value>,
                             joined: ((Value, Value) -> Value)? = nil, clean: @escaping (Value) -> Value? = { $0 }) {
            self.init(key, get: { $0[keyPath: path] },
                      decode: { (try? JSONDecoder().decode(Value.self, from: $0)).flatMap(clean) },
                      joined: joined, set: { $1[keyPath: path] = $0 })
        }
    }

    /// The three keys go together, so a file can never leave two of them on the same key.
    private struct Keys: Codable {
        var acceptWord, acceptAll, undo: KeyCombo

        var isUsable: Bool {
            Set([acceptWord, acceptAll, undo]).count == 3 && [acceptWord, acceptAll, undo].allSatisfy {
                $0 == .escape || KeyRecordingRules.outcome(keyCode: $0.keyCode, modifiers: $0.modifierFlags) == .record($0)
            }
        }
    }

    private static func fields(_ hotkeys: Hotkeys) -> [Field] {
        [
            Field("appLanguage", \.appLanguage),
            Field("suggestionsEnabled", \.suggestionsEnabled),
            Field("suggestionLength", \.suggestionLength) { min(max($0, 1), 10) },
            Field("triggerDelayMs", \.triggerDelayMs) { min(max($0, 0), 1000) },
            Field("suggestionStyle", \.suggestionStyle),
            Field("useScreenContext", \.useScreenContext),
            Field("useWebPageContext", \.useWebPageContext),
            Field("useClipboardContext", \.useClipboardContext),
            Field("fixTypos", \.fixTypos),
            Field("suggestEmoji", \.suggestEmoji),
            Field("quickMath", \.quickMath),
            Field("savesBattery", \.savesBattery),
            Field("swissSpelling", \.swissSpelling),
            Field("britishSpelling", \.britishSpelling),
            Field("translateLanguage", \.translateLanguage),
            Field("showRewriteChanges", \.showRewriteChanges),
            Field("showInDock", \.showInDock),
            Field("playSounds", \.playSounds),
            Field("learnVocabulary", \.learnVocabulary),
            Field("learnPhrases", \.learnPhrases),
            Field("learnedWords", \.learnedWords, joined: { joinedTexts($0, $1, limit: VocabularyStore.maximumWords) }) {
                unique($0, limit: VocabularyStore.maximumWords)
            },
            Field("learnedPhrases", \.learnedPhrases, joined: { joinedTexts($0, $1, limit: PhraseStore.maximumPhrases) }) {
                unique($0.filter { $0.count <= PhraseRules.maximumLength }, limit: PhraseStore.maximumPhrases)
            },
            Field("userName", \.userName, joined: { $0.isEmpty ? $1 : $0 }),
            Field("aboutMeEnabled", \.aboutMeEnabled),
            Field("aboutMe", get: { preferences in
                Dictionary(uniqueKeysWithValues: AboutMeDetail.allCases.map { ($0.rawValue, preferences.aboutMe($0)) })
            }, decode: { try? JSONDecoder().decode([String: String].self, from: $0) },
            joined: { here, file in here.merging(file) { $0.isEmpty ? $1 : $0 } }, set: { details, preferences in
                for detail in AboutMeDetail.allCases { preferences.setAboutMe(details[detail.rawValue] ?? "", for: detail) }
            }),
            Field("blockedApps", \.blockedApps, joined: joinedLists) { $0.reduce(into: []) { $0 = BlocklistEditing.adding($1, to: $0) } },
            Field("onlyChosenApps", \.onlyChosenApps),
            Field("chosenApps", \.chosenApps, joined: joinedLists) { $0.reduce(into: []) { $0 = BlocklistEditing.adding($1, to: $0) } },
            Field("blockedSites", \.blockedSites, joined: { $1.reduce($0) { BlocklistEditing.adding(host: $1, to: $0) } }) {
                $0.compactMap(BlocklistEditing.normalizedHost).reduce(into: []) { $0 = BlocklistEditing.adding(host: $1, to: $0) }
            },
            Field("writingStyleDefault", \.writingStyleDefault, joined: { $0 == .automatic ? $1 : $0 }),
            Field("writingStyleApps", get: { $0.writingStyleApps }, decode: list(Preferences.decodeWritingStyleApps),
                  joined: joinedLists, set: { $1.writingStyleApps = $0 }),
            Field("writingStyleSites", get: { $0.writingStyleSites }, decode: list(Preferences.decodeWritingStyleSites),
                  joined: joinedLists, set: { $1.writingStyleSites = $0 }),
            Field("writingInstructions", \.writingInstructions, joined: { $0.isEmpty ? $1 : $0 }) { String($0.prefix(WritingInstructions.maxLength)) },
            Field("writingInstructionsApps", \.writingInstructionsApps, joined: joinedLists) { notes in
                notes.map { AppInstructions(bundleID: $0.bundleID, text: String($0.text.prefix(WritingInstructions.maxLength))) }
            },
            Field("keys", get: { Keys(acceptWord: $0.acceptWordKey, acceptAll: $0.acceptAllKey, undo: $0.undoKey) },
                  decode: { (try? JSONDecoder().decode(Keys.self, from: $0)).flatMap { $0.isUsable ? $0 : nil } },
                  set: { keys, preferences in
                      preferences.acceptWordKey = keys.acceptWord
                      preferences.acceptAllKey = keys.acceptAll
                      preferences.undoKey = keys.undo
                  }),
            Field("acceptWithArrowKeys", \.acceptWithArrowKeys),
            Field("showWordChoices", \.showWordChoices),
            Field("showSynonyms", \.showSynonyms),
            Field("textShortcuts", \.textShortcuts, joined: { TextShortcutRules.sanitized($0 + $1) }) { TextShortcutRules.sanitized($0) },
            Field("rewritePresets", get: { $0.rewritePresets }, decode: list(RewritePresetRules.decoded),
                  joined: joinedPresets, set: { $1.rewritePresets = $0 }),
            // null for a shortcut the user removed.
            Field("globalShortcuts", get: { _ in
                Dictionary(uniqueKeysWithValues: Hotkeys.names.map { ($0.rawValue, hotkeys.get($0)) })
            }, decode: { try? JSONDecoder().decode([String: KeyboardShortcuts.Shortcut?].self, from: $0) }, set: { stored, _ in
                for name in Hotkeys.names { if let shortcut = stored[name.rawValue] { hotkeys.set(shortcut, name) } }
            }),
        ]
    }

    /// The lists that skip single damaged entries read something out of anything; only a real list counts here.
    private static func list<Value>(_ decode: @escaping (Data?) -> Value) -> (Data) -> Value? {
        { (try? JSONSerialization.jsonObject(with: $0)) is [Any] ? decode($0) : nil }
    }

    /// This Mac's entries, then the file's that are not there yet.
    private static func joinedLists<Entry: Identifiable>(_ here: [Entry], _ file: [Entry]) -> [Entry] {
        var seen = Set(here.map(\.id))
        return here + file.filter { seen.insert($0.id).inserted }
    }

    /// The same for words and phrases, in any capitalisation. A full list takes no more.
    private static func joinedTexts(_ here: [String], _ file: [String], limit: Int) -> [String] {
        var seen = Set(here.map { $0.lowercased() })
        return here + file.filter { seen.insert($0.lowercased()).inserted }.prefix(max(0, limit - here.count))
    }

    /// The file's whole list, order and hidden ones included, on a Mac whose presets nobody changed. Otherwise only the
    /// user's own presets come in, as long as their names are free.
    private static func joinedPresets(_ here: [RewritePreset], _ file: [RewritePreset]) -> [RewritePreset] {
        guard here != RewritePreset.defaults else { return file }
        return file.reduce(into: here) { list, preset in
            guard preset.isCustom, !list.contains(where: { $0.id == preset.id }),
                  RewritePresetRules.problems(name: preset.name, prompt: preset.ownPrompt ?? "", existing: list).isEmpty
            else { return }
            list.append(preset)
        }
    }

    /// Trimmed, without empty and repeated entries, the newest `limit` of them.
    private static func unique(_ texts: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        return Array(texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.suffix(limit))
    }
}

extension SuggestionStyle: Codable {}
extension WritingLanguage: Codable {}
