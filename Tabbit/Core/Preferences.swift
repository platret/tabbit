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
        // Four: the model's confidence decides the real length within the cap. A length the user saved is kept.
        suggestionLength = defaults.object(forKey: Keys.suggestionLength) as? Int ?? 4
        triggerDelayMs = defaults.object(forKey: Keys.triggerDelayMs) as? Int ?? 0
        useScreenContext = defaults.object(forKey: Keys.useScreenContext) as? Bool ?? true
        useWebPageContext = defaults.object(forKey: Keys.useWebPageContext) as? Bool ?? true
        fixTypos = defaults.object(forKey: Keys.fixTypos) as? Bool ?? true
        learnVocabulary = defaults.object(forKey: Keys.learnVocabulary) as? Bool ?? true
        // Off unless the user turns it on: people who set Tabbit up before phrases existed never agreed to it.
        // New users choose in onboarding, where the switch starts on.
        learnPhrases = defaults.object(forKey: Keys.learnPhrases) as? Bool ?? false
        suggestionStyle = defaults.string(forKey: Keys.suggestionStyle).flatMap(SuggestionStyle.init(rawValue:)) ?? .automatic
        swissSpelling = defaults.object(forKey: Keys.swissSpelling) as? Bool ?? Self.swissSpellingDefault()
        translateLanguage = defaults.string(forKey: Keys.translateLanguage).flatMap(WritingLanguage.init(rawValue:))
        pausedUntil = defaults.object(forKey: Keys.pausedUntil) as? Date
        provider = ProviderKind(storedValue: defaults.string(forKey: Keys.provider))
        selectedModelID = defaults.string(forKey: Keys.selectedModelID) ?? "gemma-4-e2b"
        ollamaAddress = defaults.string(forKey: Keys.ollamaAddress) ?? ""
        lmStudioAddress = defaults.string(forKey: Keys.lmStudioAddress) ?? ""
        ollamaModel = defaults.string(forKey: Keys.ollamaModel) ?? ""
        lmStudioModel = defaults.string(forKey: Keys.lmStudioModel) ?? ""
        onboardingVersion = defaults.object(forKey: Keys.onboardingVersion) as? Int ?? 0
        showInDock = defaults.object(forKey: Keys.showInDock) as? Bool ?? true
        hasLearnedBrandWord = defaults.bool(forKey: Keys.hasLearnedBrandWord)
        playSounds = defaults.object(forKey: Keys.playSounds) as? Bool ?? true
        tourProgress = Self.decode(TourProgress.self, defaults.data(forKey: Keys.tourProgress))
            .flatMap { $0.version == Self.currentOnboardingVersion ? $0 : nil }
        storedUserName = UserName.normalized(defaults.string(forKey: Keys.userName) ?? "")
        aboutMeEnabled = defaults.object(forKey: Keys.aboutMeEnabled) as? Bool ?? true
        storedAboutMe = AboutMe.normalized(Self.decode([String: String].self, defaults.data(forKey: Keys.aboutMe)) ?? [:])
        blockedApps = Self.decode([BlockedApp].self, defaults.data(forKey: Keys.blockedApps)) ?? Self.defaultBlockedApps
        blockedSites = Self.decode([String].self, defaults.data(forKey: Keys.blockedSites)) ?? []
        writingStyleDefault = defaults.string(forKey: Keys.writingStyleDefault).flatMap(WritingStyle.init(rawValue:)) ?? .automatic
        writingStyleApps = Self.decodeWritingStyleApps(defaults.data(forKey: Keys.writingStyleApps))
        learnedWords = Self.decode([String].self, defaults.data(forKey: Keys.learnedWords)) ?? []
        learnedPhrases = Self.decode([String].self, defaults.data(forKey: Keys.learnedPhrases)) ?? []
        acceptWordKey = Self.decode(KeyCombo.self, defaults.data(forKey: Keys.acceptWordKey)) ?? .tab
        acceptAllKey = Self.decode(KeyCombo.self, defaults.data(forKey: Keys.acceptAllKey)) ?? .grave
        undoKey = Self.decode(KeyCombo.self, defaults.data(forKey: Keys.undoKey)) ?? .escape
        acceptWithArrowKeys = defaults.object(forKey: Keys.acceptWithArrowKeys) as? Bool ?? true
        textShortcuts = TextShortcutRules.sanitized(Self.decode([TextShortcut].self, defaults.data(forKey: Keys.textShortcuts)) ?? [])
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
    /// Learn sentences the user keeps typing (see `PhraseStore`). Only the learning: phrases already learned or
    /// added by hand are still suggested while this is off.
    var learnPhrases: Bool { didSet { defaults.set(learnPhrases, forKey: Keys.learnPhrases) } }
    /// Grey text at the caret where it lines up, or always the floating bubble.
    var suggestionStyle: SuggestionStyle { didSet { defaults.set(suggestionStyle.rawValue, forKey: Keys.suggestionStyle) } }
    var pausedUntil: Date? { didSet { defaults.set(pausedUntil, forKey: Keys.pausedUntil) } }

    // MARK: Languages

    /// German suggestions use ss instead of ß. On by default when the Mac's region is Switzerland.
    var swissSpelling: Bool { didSet { defaults.set(swissSpelling, forKey: Keys.swissSpelling) } }
    /// The language the rewrite panel last translated into; its chip comes first next time. nil until the first translation.
    var translateLanguage: WritingLanguage? {
        didSet { defaults.set(translateLanguage?.rawValue, forKey: Keys.translateLanguage) }
    }

    // MARK: Onboarding & Dock

    /// The onboarding version shown to new users. Bump it when the welcome tour changes enough that everyone
    /// should see it again once.
    nonisolated static let currentOnboardingVersion = 2

    /// The onboarding version the user last finished; 0 when they never finished one. Users of the first
    /// onboarding only have the old `hasCompletedOnboarding` flag, so they read 0 here and see the new tour once.
    private(set) var onboardingVersion: Int { didSet { defaults.set(onboardingVersion, forKey: Keys.onboardingVersion) } }

    /// True once the current onboarding has been finished. Setting it to true records the current version;
    /// setting it to false asks for the tour again on the next launch.
    var hasCompletedOnboarding: Bool {
        get { onboardingVersion >= Self.currentOnboardingVersion }
        set {
            onboardingVersion = newValue ? Self.currentOnboardingVersion : 0
            // Finished: nothing to come back to. Asked for again: the tour starts from the top.
            tourProgress = nil
            // Kept for older builds, which only read this flag.
            defaults.set(newValue, forKey: Keys.hasCompletedOnboarding)
        }
    }

    /// Where the unfinished welcome tour was, so a relaunch (macOS's "Quit & Reopen" after a permission, or a
    /// restart from the permissions step) opens it at the same step. nil when there is nothing to come back to;
    /// progress saved by another tour version reads as nil.
    var tourProgress: TourProgress? {
        didSet {
            if let tourProgress { store(tourProgress, Keys.tourProgress) } else { defaults.removeObject(forKey: Keys.tourProgress) }
        }
    }

    /// Show the Dock icon and the app menu (a regular app). Off keeps Tabbit in the menu bar, except while one of
    /// its windows is open (see `DockPresence`).
    var showInDock: Bool { didSet { defaults.set(showInDock, forKey: Keys.showInDock) } }

    /// "Tabbit" has been added to the macOS spelling dictionary (`BrandWord`), so it is not tried again.
    var hasLearnedBrandWord: Bool { didSet { defaults.set(hasLearnedBrandWord, forKey: Keys.hasLearnedBrandWord) } }

    /// Soft sounds in the welcome tour (a step forward, a permission turning on, a win in practice, the finale).
    var playSounds: Bool { didSet { defaults.set(playSounds, forKey: Keys.playSounds) } }

    /// Remembers a Settings page (its raw value) to reopen after a restart started from it, e.g. "Restart Tabbit"
    /// on Settings › Permissions. nil forgets it. The tour needs none of this: it saves its own step.
    func rememberSettingsPageForRelaunch(_ page: String?) {
        if let page { defaults.set(page, forKey: Keys.relaunchSettingsPage) } else {
            defaults.removeObject(forKey: Keys.relaunchSettingsPage)
        }
    }

    /// The page remembered for this launch, read once: later launches open Settings as usual.
    func takeSettingsPageForRelaunch() -> String? {
        let page = defaults.string(forKey: Keys.relaunchSettingsPage)
        if page != nil { defaults.removeObject(forKey: Keys.relaunchSettingsPage) }
        return page
    }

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

    /// Suggest the details from Settings › About me in forms and as the user writes. On by default.
    var aboutMeEnabled: Bool { didSet { defaults.set(aboutMeEnabled, forKey: Keys.aboutMeEnabled) } }

    /// A detail as stored ("" when not set). Normalized and capped (`AboutMe.normalized`), only in this Mac's
    /// UserDefaults. Never put into a prompt, a log line or the check-up report.
    func aboutMe(_ detail: AboutMeDetail) -> String {
        storedAboutMe[detail.rawValue] ?? ""
    }

    /// Stores the detail normalized; an empty result removes it.
    func setAboutMe(_ value: String, for detail: AboutMeDetail) {
        let normalized = AboutMe.normalized(value, as: detail)
        guard storedAboutMe[detail.rawValue] != (normalized.isEmpty ? nil : normalized) else { return }
        storedAboutMe[detail.rawValue] = normalized.isEmpty ? nil : normalized
    }

    /// One JSON dictionary keyed by `AboutMeDetail.rawValue`: unknown keys never fail decoding, and a later build
    /// can add details. The name is not in it (`userName` keeps its own key).
    private var storedAboutMe: [String: String] { didSet { store(storedAboutMe, Keys.aboutMe) } }

    // MARK: Models

    var provider: ProviderKind { didSet { defaults.set(provider.rawValue, forKey: Keys.provider) } }
    var selectedModelID: String { didSet { defaults.set(selectedModelID, forKey: Keys.selectedModelID) } }

    /// The Ollama server as the user typed it; empty means the default (`LocalServerAddress.defaultAddress`).
    var ollamaAddress: String { didSet { defaults.set(ollamaAddress, forKey: Keys.ollamaAddress) } }
    /// The LM Studio server as the user typed it; empty means the default.
    var lmStudioAddress: String { didSet { defaults.set(lmStudioAddress, forKey: Keys.lmStudioAddress) } }
    /// The model picked from Ollama's list, e.g. "llama3.2:3b". Empty until one is picked.
    var ollamaModel: String { didSet { defaults.set(ollamaModel, forKey: Keys.ollamaModel) } }
    /// The model picked from LM Studio's list. Empty until one is picked.
    var lmStudioModel: String { didSet { defaults.set(lmStudioModel, forKey: Keys.lmStudioModel) } }

    /// The address typed for a local server provider ("" for the default, and for providers that have none).
    func serverAddress(for provider: ProviderKind) -> String {
        switch provider {
        case .ollama: return ollamaAddress
        case .lmStudio: return lmStudioAddress
        case .llama, .mlx, .apple: return ""
        }
    }

    func setServerAddress(_ address: String, for provider: ProviderKind) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider {
        case .ollama: ollamaAddress = address
        case .lmStudio: lmStudioAddress = address
        case .llama, .mlx, .apple: break
        }
    }

    /// The model picked for a local server provider ("" when none is, and for other providers).
    func serverModel(for provider: ProviderKind) -> String {
        switch provider {
        case .ollama: return ollamaModel
        case .lmStudio: return lmStudioModel
        case .llama, .mlx, .apple: return ""
        }
    }

    func setServerModel(_ model: String, for provider: ProviderKind) {
        switch provider {
        case .ollama: ollamaModel = model
        case .lmStudio: lmStudioModel = model
        case .llama, .mlx, .apple: break
        }
    }

    /// The model the selected provider uses: the server's model name for Ollama and LM Studio, the catalog ID otherwise.
    var activeModelID: String {
        provider.isLocalServer ? serverModel(for: provider) : selectedModelID
    }

    // MARK: Writing style

    var writingStyleDefault: WritingStyle { didSet { defaults.set(writingStyleDefault.rawValue, forKey: Keys.writingStyleDefault) } }
    /// Styles the user set per app (an explicit Automatic too). Built-in defaults are not stored.
    var writingStyleApps: [AppWritingStyle] { didSet { store(writingStyleApps, Keys.writingStyleApps) } }

    // MARK: Keyboard

    var acceptWordKey: KeyCombo { didSet { store(acceptWordKey, Keys.acceptWordKey) } }
    var acceptAllKey: KeyCombo { didSet { store(acceptAllKey, Keys.acceptAllKey) } }
    /// Takes back the last accept. Only acts while there is something to undo; otherwise the key passes through.
    var undoKey: KeyCombo { didSet { store(undoKey, Keys.undoKey) } }
    /// → takes the rest of the sentence and ⌥→ one word while a suggestion shows at the end of a line. On by default.
    var acceptWithArrowKeys: Bool { didSet { defaults.set(acceptWithArrowKeys, forKey: Keys.acceptWithArrowKeys) } }

    // MARK: Blocklist & vocabulary

    var blockedApps: [BlockedApp] { didSet { store(blockedApps, Keys.blockedApps) } }
    /// Lower-cased hosts, e.g. "mail.google.com". A host also blocks its subdomains.
    var blockedSites: [String] { didSet { store(blockedSites, Keys.blockedSites) } }
    var learnedWords: [String] { didSet { store(learnedWords, Keys.learnedWords) } }
    /// Phrases learned from the user's own sentences or added in Settings, oldest first. With `learnedWords`,
    /// `userName` and the About me details, the only text Tabbit ever stores.
    var learnedPhrases: [String] { didSet { store(learnedPhrases, Keys.learnedPhrases) } }

    // MARK: Text shortcuts

    /// Triggers and what they expand to, entered by the user. Stored only here. The list is never put in the model's
    /// prompt and never learned from (expanded text in a field is field text like any other).
    var textShortcuts: [TextShortcut] { didSet { store(textShortcuts, Keys.textShortcuts) } }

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

    /// Restores the default keys and the arrow accepts. Only those: the user's name, the About me details and other
    /// settings stay.
    func resetKeyboard() {
        acceptWordKey = .tab
        acceptAllKey = .grave
        undoKey = .escape
        acceptWithArrowKeys = true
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
        static let learnPhrases = "learnPhrases"
        static let suggestionStyle = "suggestionStyle"
        static let swissSpelling = "swissSpelling"
        static let translateLanguage = "translateLanguage"
        static let pausedUntil = "pausedUntil"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let onboardingVersion = "onboardingVersion"
        static let showInDock = "showInDock"
        static let hasLearnedBrandWord = "hasLearnedBrandWord"
        static let playSounds = "playSounds"
        static let tourProgress = "tourProgress"
        static let relaunchSettingsPage = "relaunchSettingsPage"
        static let userName = "userName"
        static let aboutMeEnabled = "aboutMeEnabled"
        static let aboutMe = "aboutMe"
        static let provider = "provider"
        static let selectedModelID = "selectedModelID"
        static let ollamaAddress = "ollamaAddress"
        static let lmStudioAddress = "lmStudioAddress"
        static let ollamaModel = "ollamaModel"
        static let lmStudioModel = "lmStudioModel"
        static let writingStyleDefault = "writingStyleDefault"
        static let writingStyleApps = "writingStyleApps"
        static let acceptWordKey = "acceptWordKey"
        static let acceptAllKey = "acceptAllKey"
        static let undoKey = "undoKey"
        static let acceptWithArrowKeys = "acceptWithArrowKeys"
        static let blockedApps = "blockedApps"
        static let blockedSites = "blockedSites"
        static let learnedWords = "learnedWords"
        static let learnedPhrases = "learnedPhrases"
        static let textShortcuts = "textShortcuts"
    }
}

/// How far the user got in the welcome tour: the step on screen and the furthest step reached (raw step numbers,
/// so this layer does not depend on the onboarding UI), for the tour version they were taking.
struct TourProgress: Codable, Equatable {
    var version: Int
    var step: Int
    var furthest: Int

    init(version: Int = Preferences.currentOnboardingVersion, step: Int, furthest: Int) {
        self.version = version
        self.step = step
        self.furthest = furthest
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
