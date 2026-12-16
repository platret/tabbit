import AppIntents

/// The ready-made shortcuts Tabbit offers in Shortcuts, Spotlight and Siri, with no setup.
/// Every phrase names the app (`.applicationName`). App Intents allows at most ten of these; all ten are used, so a
/// new one has to replace one.
struct TabbitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleTabbitIntent(),
            phrases: [
                "Toggle \(.applicationName)",
                "Turn \(.applicationName) on or off",
                "Switch \(.applicationName) on or off",
            ],
            shortTitle: "Toggle",
            systemImageName: "power"
        )
        AppShortcut(
            intent: PauseTabbitIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Turn off \(.applicationName)",
                "Stop \(.applicationName) suggestions",
            ],
            shortTitle: "Pause",
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: ResumeTabbitIntent(),
            phrases: [
                "Resume \(.applicationName)",
                "Turn on \(.applicationName)",
                "Unpause \(.applicationName)",
            ],
            shortTitle: "Resume",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: PauseTabbitForIntent(),
            phrases: [
                "Pause \(.applicationName) for a while",
                "Give \(.applicationName) a break",
                "Snooze \(.applicationName)",
            ],
            shortTitle: "Pause for a While",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: DisableTabbitForAppIntent(),
            phrases: [
                "Disable \(.applicationName) for an app",
                "Block an app in \(.applicationName)",
            ],
            shortTitle: "Disable for App",
            systemImageName: "nosign"
        )
        AppShortcut(
            intent: EnableTabbitForAppIntent(),
            phrases: [
                "Enable \(.applicationName) for an app",
                "Unblock an app in \(.applicationName)",
            ],
            shortTitle: "Enable for App",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: RewriteTextIntent(),
            phrases: [
                "Rewrite text with \(.applicationName)",
                "Rewrite with \(.applicationName)",
                "Rewrite text as \(\.$tone) with \(.applicationName)",
            ],
            shortTitle: "Rewrite Text",
            systemImageName: "wand.and.stars"
        )
        AppShortcut(
            intent: TranslateTextIntent(),
            phrases: [
                "Translate text with \(.applicationName)",
                "Translate with \(.applicationName)",
                "Translate text into \(\.$language) with \(.applicationName)",
            ],
            shortTitle: "Translate Text",
            systemImageName: "globe"
        )
        AppShortcut(
            intent: GetTodayStatsIntent(),
            phrases: [
                "Get today’s \(.applicationName) stats",
                "How much did \(.applicationName) write today",
                "Show my \(.applicationName) stats",
            ],
            shortTitle: "Today’s Stats",
            systemImageName: "chart.bar"
        )
        AppShortcut(
            intent: OpenTabbitSettingsIntent(),
            phrases: [
                "Open \(.applicationName) settings",
                "Show \(.applicationName) settings",
            ],
            shortTitle: "Open Settings",
            systemImageName: "gearshape"
        )
    }
}
