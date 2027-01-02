import AppIntents
import Foundation

// Shortcuts actions. Each runs inside the Tabbit process without bringing up a window
// (`openAppWhenRun = false`; Tabbit is a menu bar agent) and does its work through `IntentServices`.
// Titles and summaries are literals because App Intents extracts them at build time.

// MARK: - On and off

/// Turns suggestions off until they are resumed.
struct PauseTabbitIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Tabbit"
    static let description = IntentDescription("Turns Tabbit’s suggestions off until you resume them.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        IntentServices.shared.pause()
        return .result(dialog: "\(tr("\(Brand.name) is paused."))")
    }
}

/// Turns suggestions back on, also ending a timed pause.
struct ResumeTabbitIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Tabbit"
    static let description = IntentDescription("Turns Tabbit’s suggestions back on, also ending a timed pause.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        IntentServices.shared.resume()
        return .result(dialog: "\(tr("\(Brand.name) is on."))")
    }
}

/// Flips suggestions on or off, like the global toggle shortcut.
struct ToggleTabbitIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Tabbit"
    static let description = IntentDescription(
        "Turns Tabbit’s suggestions off when they are on, and back on when they are off or paused. Returns whether they are on."
    )
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let isOn = IntentServices.shared.toggle()
        return .result(value: isOn, dialog: "\(isOn ? tr("\(Brand.name) is on.") : tr("\(Brand.name) is paused."))")
    }
}

/// Pauses suggestions for a number of minutes; they come back on their own.
struct PauseTabbitForIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Tabbit for a While"
    static let description = IntentDescription(
        "Pauses Tabbit’s suggestions for a number of minutes (up to a day). They come back on their own."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Minutes", default: 15, inclusiveRange: (1, 1440))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Pause Tabbit for \(\.$minutes) minutes")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Date> & ProvidesDialog {
        let services = IntentServices.shared
        let until = services.pause(minutes: minutes)
        return .result(value: until, dialog: "\(services.pausedMessage(until: until))")
    }
}

// MARK: - Per app

/// Offers the open apps that Tabbit still suggests in.
struct AppsToDisableOptions: DynamicOptionsProvider {
    @MainActor
    func results() async throws -> [String] { IntentServices.shared.appsToDisable() }
}

/// Offers the apps on Tabbit's blocklist.
struct AppsToEnableOptions: DynamicOptionsProvider {
    @MainActor
    func results() async throws -> [String] { IntentServices.shared.appsToEnable() }
}

/// Puts an app on the blocklist.
struct DisableTabbitForAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Disable Tabbit for an App"
    static let description = IntentDescription(
        "Stops Tabbit’s suggestions in one app. Pick an open app, or type its name or bundle ID (like com.apple.mail)."
    )
    static let openAppWhenRun = false

    @Parameter(title: "App", description: "An app name or bundle ID.", optionsProvider: AppsToDisableOptions())
    var app: String

    static var parameterSummary: some ParameterSummary {
        Summary("Disable Tabbit in \(\.$app)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = try IntentServices.shared.setSuggestions(enabled: false, forApp: app)
        return .result(dialog: "\(tr("\(Brand.name) won’t suggest in \(target.name)."))")
    }
}

/// Takes an app off the blocklist.
struct EnableTabbitForAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Enable Tabbit for an App"
    static let description = IntentDescription(
        "Lets Tabbit suggest in an app again by taking it off the blocklist."
    )
    static let openAppWhenRun = false

    @Parameter(title: "App", description: "An app name or bundle ID.", optionsProvider: AppsToEnableOptions())
    var app: String

    static var parameterSummary: some ParameterSummary {
        Summary("Enable Tabbit in \(\.$app)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = try IntentServices.shared.setSuggestions(enabled: true, forApp: app)
        return .result(dialog: "\(tr("\(Brand.name) suggests in \(target.name) again."))")
    }
}

// MARK: - Rewrite

/// Rewrites text with the local model, in a tone or following an instruction.
struct RewriteTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Rewrite Text with Tabbit"
    static let description = IntentDescription(
        "Rewrites text in another tone with Tabbit’s local model, optionally following your own instruction. Nothing leaves your Mac."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    @Parameter(title: "Tone", default: .professional)
    var tone: IntentRewriteTone

    @Parameter(
        title: "Instruction",
        description: "Optional. Applied on top of the tone, or on its own with Custom instruction.",
        inputOptions: String.IntentInputOptions(multiline: false)
    )
    var instruction: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Rewrite \(\.$text) as \(\.$tone)") {
            \.$instruction
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let request = try tone.instruction(custom: instruction)
        let result = try await IntentServices.shared.rewrite(text, instruction: request)
        return .result(value: result, dialog: "\(result)")
    }
}

/// Translates text with the local model.
struct TranslateTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate Text with Tabbit"
    static let description = IntentDescription(
        "Translates text into English, German, French, Italian or Spanish with Tabbit’s local model. Nothing leaves your Mac."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    @Parameter(title: "Language", default: .english)
    var language: IntentWritingLanguage

    static var parameterSummary: some ParameterSummary {
        Summary("Translate \(\.$text) into \(\.$language)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let result = try await IntentServices.shared.rewrite(
            text, instruction: RewriteInstruction(translation: language.writingLanguage, custom: nil))
        return .result(value: result, dialog: "\(result)")
    }
}

// MARK: - Stats

/// Today's numbers as a Shortcuts value: each property can be used on its own, and as text it reads as a sentence.
struct TabbitDayStatsEntity: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tabbit Stats"

    @Property(title: "Words Accepted")
    var wordsAccepted: Int

    @Property(title: "Suggestions Shown")
    var suggestionsShown: Int

    @Property(title: "Suggestions Accepted")
    var suggestionsAccepted: Int

    @Property(title: "Acceptance Rate (%)")
    var acceptanceRate: Double

    @Property(title: "Minutes Saved")
    var minutesSaved: Double

    @Property(title: "Summary")
    var summary: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(summary)")
    }

    init() {
        wordsAccepted = 0
        suggestionsShown = 0
        suggestionsAccepted = 0
        acceptanceRate = 0
        minutesSaved = 0
        summary = ""
    }

    init(_ report: IntentStatsReport) {
        self.init()
        wordsAccepted = report.wordsAccepted
        suggestionsShown = report.suggestionsShown
        suggestionsAccepted = report.suggestionsAccepted
        acceptanceRate = report.acceptancePercent
        minutesSaved = report.minutesSaved
        summary = report.summary
    }
}

/// Words accepted, acceptance rate and time saved today.
struct GetTodayStatsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Today’s Tabbit Stats"
    static let description = IntentDescription(
        "Returns today’s words accepted, acceptance rate and time saved, plus a one-sentence summary."
    )
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<TabbitDayStatsEntity> & ProvidesDialog {
        let report = IntentServices.shared.todayStats()
        return .result(value: TabbitDayStatsEntity(report), dialog: "\(report.summary)")
    }
}

// MARK: - Settings

/// Opens the settings window, optionally on a page.
struct OpenTabbitSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tabbit Settings"
    static let description = IntentDescription("Opens Tabbit’s settings window, optionally on a specific page.")
    // No need to launch into the foreground: the settings window brings Tabbit and itself to the front.
    static let openAppWhenRun = false

    @Parameter(title: "Page")
    var page: IntentSettingsPage?

    static var parameterSummary: some ParameterSummary {
        Summary("Open Tabbit Settings on \(\.$page)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentServices.shared.openSettings(page: page?.page)
        return .result()
    }
}
