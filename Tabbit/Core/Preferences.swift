import Foundation
import Observation

/// All user settings, persisted in UserDefaults. Observable, main-actor only.
@MainActor
@Observable
final class Preferences {
    static let shared = Preferences()

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        suggestionsEnabled = defaults.object(forKey: Keys.suggestionsEnabled) as? Bool ?? true
        suggestionLength = defaults.object(forKey: Keys.suggestionLength) as? Int ?? 6
        triggerDelayMs = defaults.object(forKey: Keys.triggerDelayMs) as? Int ?? 0
        useScreenContext = defaults.object(forKey: Keys.useScreenContext) as? Bool ?? true
        useWebPageContext = defaults.object(forKey: Keys.useWebPageContext) as? Bool ?? true
        fixTypos = defaults.object(forKey: Keys.fixTypos) as? Bool ?? true
        learnVocabulary = defaults.object(forKey: Keys.learnVocabulary) as? Bool ?? true
        suggestionStyle = defaults.string(forKey: Keys.suggestionStyle).flatMap(SuggestionStyle.init(rawValue:)) ?? .automatic
        pausedUntil = defaults.object(forKey: Keys.pausedUntil) as? Date
        provider = (defaults.string(forKey: Keys.provider)).flatMap(ProviderKind.init(rawValue:)) ?? .llama
        selectedModelID = defaults.string(forKey: Keys.selectedModelID) ?? "gemma-4-e2b"
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        storedUserName = UserName.normalized(defaults.string(forKey: Keys.userName) ?? "")
        blockedApps = Self.decode([BlockedApp].self, defaults.data(forKey: Keys.blockedApps)) ?? Self.defaultBlockedApps
        blockedSites = Self.decode([String].self, defaults.data(forKey: Keys.blockedSites)) ?? []
        learnedWords = Self.decode([String].self, defaults.data(forKey: Keys.learnedWords)) ?? []
        acceptWordKey = Self.decode(KeyCombo.self, defaults.data(forKey: Keys.acceptWordKey)) ?? .tab
        acceptAllKey = Self.decode(KeyCombo.self, defaults.data(forKey: Keys.acceptAllKey)) ?? .grave
        undoKey = Self.decode(KeyCombo.self, defaults.data(forKey: Keys.undoKey)) ?? .escape
    }

    // MARK: General

    var suggestionsEnabled: Bool { didSet { defaults.set(suggestionsEnabled, forKey: Keys.suggestionsEnabled) } }
    /// Most words to suggest at once, 1...10.
    var suggestionLength: Int { didSet { defaults.set(suggestionLength, forKey: Keys.suggestionLength) } }
    /// Milliseconds after the last keystroke before suggesting, 0...1000.
    var triggerDelayMs: Int { didSet { defaults.set(triggerDelayMs, forKey: Keys.triggerDelayMs) } }
    var useScreenContext: Bool { didSet { defaults.set(useScreenContext, forKey: Keys.useScreenContext) } }
    var useWebPageContext: Bool { didSet { defaults.set(useWebPageContext, forKey: Keys.useWebPageContext) } }
    var fixTypos: Bool { didSet { defaults.set(fixTypos, forKey: Keys.fixTypos) } }
    var learnVocabulary: Bool { didSet { defaults.set(learnVocabulary, forKey: Keys.learnVocabulary) } }
    /// Grey text at the caret where it lines up, or always the floating bubble.
    var suggestionStyle: SuggestionStyle { didSet { defaults.set(suggestionStyle.rawValue, forKey: Keys.suggestionStyle) } }
    var pausedUntil: Date? { didSet { defaults.set(pausedUntil, forKey: Keys.pausedUntil) } }
    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) } }

    // MARK: You

    /// What the user wants to be called, e.g. "Maya Rossi". Empty when they skipped it. Stored trimmed and at
    /// most `UserName.maxLength` characters long, only in this Mac's UserDefaults. The local model gets it so
    /// sign-offs come out right; the UI greets with `firstName`.
    var userName: String {
        get { storedUserName }
        set { storedUserName = UserName.normalized(newValue) }
    }
    /// The first word of `userName`, for greetings. Empty when there is no name.
    var firstName: String { UserName.firstName(of: userName) }
    private var storedUserName: String { didSet { defaults.set(storedUserName, forKey: Keys.userName) } }

    // MARK: Models

    var provider: ProviderKind { didSet { defaults.set(provider.rawValue, forKey: Keys.provider) } }
    var selectedModelID: String { didSet { defaults.set(selectedModelID, forKey: Keys.selectedModelID) } }

    // MARK: Keyboard

    var acceptWordKey: KeyCombo { didSet { store(acceptWordKey, Keys.acceptWordKey) } }
    var acceptAllKey: KeyCombo { didSet { store(acceptAllKey, Keys.acceptAllKey) } }
    /// Takes back the last accept. Only acts while there is something to undo; otherwise the key passes through.
    var undoKey: KeyCombo { didSet { store(undoKey, Keys.undoKey) } }

    // MARK: Blocklist & vocabulary

    var blockedApps: [BlockedApp] { didSet { store(blockedApps, Keys.blockedApps) } }
    /// Lower-cased hosts, e.g. "mail.google.com". A host also blocks its subdomains.
    var blockedSites: [String] { didSet { store(blockedSites, Keys.blockedSites) } }
    var learnedWords: [String] { didSet { store(learnedWords, Keys.learnedWords) } }

    // MARK: Derived

    var isPaused: Bool {
        guard let until = pausedUntil else { return false }
        return until > Date()
    }

    /// True when suggestions should run at all (enabled and not paused).
    var isActive: Bool { suggestionsEnabled && !isPaused }

    func isBlocked(bundleID: String) -> Bool {
        blockedApps.contains { $0.bundleID == bundleID }
    }

    func isBlocked(host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return blockedSites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Restores the default keys. Only the keys: the user's name and other settings stay.
    func resetKeyboard() {
        acceptWordKey = .tab
        acceptAllKey = .grave
        undoKey = .escape
    }

    static let defaultBlockedApps: [BlockedApp] = [
        BlockedApp(bundleID: "com.apple.Terminal", name: "Terminal"),
        BlockedApp(bundleID: "com.googlecode.iterm2", name: "iTerm"),
        BlockedApp(bundleID: "com.mitchellh.ghostty", name: "Ghostty"),
        BlockedApp(bundleID: "dev.warp.Warp-Stable", name: "Warp"),
        BlockedApp(bundleID: "net.kovidgoyal.kitty", name: "kitty"),
    ]

    // MARK: Storage

    private func store<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    enum Keys {
        static let suggestionsEnabled = "suggestionsEnabled"
        static let suggestionLength = "suggestionLength"
        static let triggerDelayMs = "triggerDelayMs"
        static let useScreenContext = "useScreenContext"
        static let useWebPageContext = "useWebPageContext"
        static let fixTypos = "fixTypos"
        static let learnVocabulary = "learnVocabulary"
        static let suggestionStyle = "suggestionStyle"
        static let pausedUntil = "pausedUntil"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let userName = "userName"
        static let provider = "provider"
        static let selectedModelID = "selectedModelID"
        static let acceptWordKey = "acceptWordKey"
        static let acceptAllKey = "acceptAllKey"
        static let undoKey = "undoKey"
        static let blockedApps = "blockedApps"
        static let blockedSites = "blockedSites"
        static let learnedWords = "learnedWords"
    }
}

/// How suggestions are drawn.
enum SuggestionStyle: String, CaseIterable, Identifiable {
    /// Grey text right at the caret when the caret is known exactly and at the end of a line;
    /// otherwise the floating bubble under the line.
    case automatic
    /// Always the floating bubble.
    case alwaysBubble

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .alwaysBubble: return "Bubble"
        }
    }
}

extension KeyCombo {
    /// Esc without modifiers: the default undo key.
    static let escape = KeyCombo(keyCode: 53, modifiers: 0)
}
