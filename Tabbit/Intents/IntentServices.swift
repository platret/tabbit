import AppKit

/// What the Shortcuts actions do, behind one seam so the logic is testable without the Shortcuts app.
///
/// The intents run inside the running Tabbit process (a menu bar agent, launched in the background when needed).
/// They reach the app only through this adapter: `Preferences`, `StatsStore`, the inference backend, the
/// running apps and the settings window. It changes preferences the same way the menu and hotkeys do.
/// Rewritten text is returned to Shortcuts and never stored or logged.
@MainActor
final class IntentServices {
    /// The adapter the intents use, wired to the app's singletons.
    static let shared = IntentServices.live()

    /// Longest pause the "Pause for" action accepts: one day.
    static let maxPauseMinutes = 24 * 60

    let preferences: Preferences
    let stats: StatsStore
    private let backend: @MainActor () async throws -> CompletionBackend
    private let runningApps: @MainActor () -> [IntentAppCandidate]
    private let appName: @MainActor (_ bundleID: String) -> String?
    private let showSettings: @MainActor (SettingsPage?) -> Void
    private let didChangeSettings: @MainActor () -> Void
    private let now: () -> Date
    private var runningRewrites = 0

    /// A Shortcuts rewrite has the model. Suggestions wait meanwhile: a new request would cancel the rewrite.
    var isRewriting: Bool { runningRewrites > 0 }

    /// - Parameters:
    ///   - backend: a ready model, or throws `TabbitIntentError.noModel` / `.modelStillLoading`.
    ///   - runningApps: regular apps that are open right now.
    ///   - appName: display name of an installed app, for apps addressed by bundle ID.
    ///   - showSettings: opens the settings window, optionally on a page.
    ///   - didChangeSettings: called after a change, e.g. to hide the suggestion on screen.
    init(
        preferences: Preferences,
        stats: StatsStore,
        backend: @escaping @MainActor () async throws -> CompletionBackend,
        runningApps: @escaping @MainActor () -> [IntentAppCandidate],
        appName: @escaping @MainActor (String) -> String? = { _ in nil },
        showSettings: @escaping @MainActor (SettingsPage?) -> Void = { _ in },
        didChangeSettings: @escaping @MainActor () -> Void = {},
        now: @escaping () -> Date = Date.init
    ) {
        self.preferences = preferences
        self.stats = stats
        self.backend = backend
        self.runningApps = runningApps
        self.appName = appName
        self.showSettings = showSettings
        self.didChangeSettings = didChangeSettings
        self.now = now
    }

    static func live() -> IntentServices {
        IntentServices(
            preferences: .shared,
            stats: .shared,
            backend: { try await RewriteModel.shared.load() },
            runningApps: liveRunningApps,
            appName: liveAppName,
            showSettings: { SettingsWindowController.shared.show(page: $0) },
            didChangeSettings: { AppServices.shared.settingsChanged() }
        )
    }

    // MARK: - On and off

    /// True when suggestions run right now (enabled and not paused).
    var isActive: Bool { preferences.isActive }

    /// Turns suggestions off until resumed, like "Disable suggestions" in the menu.
    func pause() {
        preferences.suggestionsEnabled = false
        preferences.pausedUntil = nil
        didChangeSettings()
    }

    /// Turns suggestions back on and ends a timed pause.
    func resume() {
        preferences.suggestionsEnabled = true
        preferences.pausedUntil = nil
        didChangeSettings()
    }

    /// Same as the global toggle hotkey. Returns whether suggestions now run.
    @discardableResult
    func toggle() -> Bool {
        if preferences.isActive {
            preferences.suggestionsEnabled = false
        } else {
            preferences.suggestionsEnabled = true
            preferences.pausedUntil = nil
        }
        didChangeSettings()
        return preferences.isActive
    }

    /// Pauses for `minutes` (clamped to 1...`maxPauseMinutes`); suggestions come back on their own afterwards,
    /// even if they were switched off before. Returns when they resume.
    @discardableResult
    func pause(minutes: Int) -> Date {
        let minutes = min(max(minutes, 1), Self.maxPauseMinutes)
        let until = now().addingTimeInterval(TimeInterval(minutes) * 60)
        preferences.suggestionsEnabled = true
        preferences.pausedUntil = until
        didChangeSettings()
        return until
    }

    // MARK: - Per-app blocklist

    /// Where the app lookup searches: open apps first, then apps on the list in Settings › Blocklist.
    func appCandidates() -> [IntentAppCandidate] {
        let blocked = (preferences.onlyChosenApps ? preferences.chosenApps : preferences.blockedApps).map { IntentAppCandidate(bundleID: $0.bundleID, name: $0.name) }
        return runningApps().filter { $0.bundleID != Brand.bundleID } + blocked
    }

    /// Finds the app for a name or bundle ID, or throws a message that says what went wrong.
    func resolveApp(_ query: String) throws -> IntentAppCandidate {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TabbitIntentError.missingApp }
        switch IntentAppMatcher.match(trimmed, in: appCandidates()) {
        case .found(var app):
            guard app.bundleID.caseInsensitiveCompare(Brand.bundleID) != .orderedSame else {
                throw TabbitIntentError.cannotTargetTabbit
            }
            if app.name == app.bundleID, let name = appName(app.bundleID) { app.name = name }
            return app
        case .ambiguous(let names):
            throw TabbitIntentError.ambiguousApp(query: trimmed, matches: names)
        case .notFound:
            throw TabbitIntentError.appNotFound(trimmed)
        }
    }

    /// Turns suggestions on (`enabled`) or off in an app. Returns the app it applied to.
    @discardableResult
    func setSuggestions(enabled: Bool, forApp query: String) throws -> IntentAppCandidate {
        let app = try resolveApp(query)
        preferences.setBlocked(!enabled, app: BlockedApp(bundleID: app.bundleID, name: app.name))
        didChangeSettings()
        return app
    }

    /// Names offered in the Shortcuts editor for "Disable Tabbit for an app": open apps that are not blocked.
    func appsToDisable() -> [String] {
        let names = runningApps()
            .filter { $0.bundleID != Brand.bundleID && !preferences.isBlocked(bundleID: $0.bundleID) }
            .map(\.name)
        return Self.sortedUnique(names)
    }

    /// Names offered for "Enable Tabbit for an app": the blocklist, or the open apps that are not chosen.
    func appsToEnable() -> [String] {
        guard preferences.onlyChosenApps else { return Self.sortedUnique(preferences.blockedApps.map(\.name)) }
        return Self.sortedUnique(runningApps().filter { preferences.isBlocked(bundleID: $0.bundleID) }.map(\.name))
    }

    // MARK: - Rewrite

    /// Rewrites or translates `text` with the same prompts, model and output cleaning as the ⌥` panel.
    func rewrite(_ text: String, instruction: RewriteInstruction) async throws -> String {
        let translating = instruction.translation != nil
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TabbitIntentError.emptyText(translating: translating)
        }
        guard text.count <= RewritePrompts.maxSelectionLength else {
            throw TabbitIntentError.textTooLong(limit: RewritePrompts.maxSelectionLength, translating: translating)
        }
        let backend = try await backend()
        runningRewrites += 1
        defer { runningRewrites -= 1 }
        let stream = backend.generate(
            system: RewritePrompts.system(for: instruction, writerName: preferences.userName,
                                          swissSpelling: preferences.swissSpelling),
            user: RewritePrompts.user(text: text, instruction: instruction),
            maxTokens: RewritePrompts.maxTokens(forOriginal: text, instruction: instruction)
        )
        var raw = ""
        for try await piece in stream {
            try Task.checkCancellation()
            raw += piece
        }
        var result = RewriteOutputCleaner.clean(raw, original: text, isFinal: true, translation: instruction.translation)
        result = instruction.respelled(result, original: text, swiss: preferences.swissSpelling,
                                      british: preferences.britishSpelling)
        guard !result.isEmpty else { throw TabbitIntentError.emptyResult(translating: translating) }
        return result
    }

    // MARK: - Stats and settings

    func todayStats() -> IntentStatsReport {
        stats.refreshToday()
        return IntentStatsReport(day: stats.today)
    }

    func openSettings(page: SettingsPage?) {
        showSettings(page)
    }

    // MARK: - Messages

    /// "Tabbit is paused until 14:30." The date is added when the pause ends on another day.
    func pausedMessage(until date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let sameDay = calendar.isDate(date, inSameDayAs: now())
        let when = date.formatted(Date.FormatStyle(date: sameDay ? .omitted : .abbreviated, time: .shortened,
                                                     locale: AppTexts.shared.language.locale ?? .autoupdatingCurrent))
        return tr("\(Brand.name) is paused until \(when).")
    }

    // MARK: - Live wiring

    private static func liveRunningApps() -> [IntentAppCandidate] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let bundleID = app.bundleIdentifier else { return nil }
            return IntentAppCandidate(bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
    }

    private static func liveAppName(bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private static func sortedUnique(_ names: [String]) -> [String] {
        Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
