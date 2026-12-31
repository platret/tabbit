import SwiftUI

/// The menu shown from the menu bar icon.
struct MenuBarMenu: View {
    private let preferences = Preferences.shared
    private let stats = StatsStore.shared
    private let context = MenuBarContext.shared
    private let updater = Updater.shared

    var body: some View {
        let gap = SetupGap.current().first
        let status = ActivityStatus.make(suggestionsEnabled: preferences.suggestionsEnabled,
                                         pausedUntil: preferences.pausedUntil,
                                         wordsToday: stats.wordsAcceptedToday,
                                         gap: gap,
                                         now: context.now)

        Label {
            Text(status.headline)
        } icon: {
            Image(nsImage: Self.statusDot(on: status.state == .on))
        }
        .onAppear(perform: context.refresh)

        switch status.state {
        case .paused, .notReady: Text(status.summary)
        case .on, .off: Text(ActivityStatus.wordsTodayText(stats.wordsAcceptedToday))
        }
        if status.state == .notReady, let gap, let action = gap.actionTitle {
            if preferences.hasCompletedOnboarding {
                Button(action) { gap.fix() }
            } else {
                Button("Finish setting up…") { OnboardingWindowController.shared.focusOrShow() }
            }
        }
        // Ollama or LM Studio can't be reached: say so here, where people look when suggestions stop.
        if preferences.isActive, let problem = InferenceService.shared.serverProblem {
            Text(problem)
        }
        // Why the bunny in the menu bar has its ears down.
        if preferences.isActive, gap == nil, let note = InferenceService.shared.sleepNote {
            Text(note)
        }

        Divider()

        Button(preferences.suggestionsEnabled ? "Disable suggestions" : "Enable suggestions") {
            preferences.suggestionsEnabled.toggle()
        }
        if status.state == .paused {
            Button("Resume") { preferences.pausedUntil = nil }
        } else {
            Menu("Pause for") {
                ForEach(PauseOption.allCases) { option in
                    Button(option.title) { preferences.pausedUntil = option.resumeDate(from: Date()) }
                }
            }
            .disabled(!preferences.suggestionsEnabled)
        }

        if let app = context.frontmostApp {
            Divider()
            if let host = context.frontmostHost {
                let siteBlocked = preferences.isBlocked(host: host)
                Button(siteBlocked ? "Enable on \(host)" : "Disable on \(host)") {
                    preferences.blockedSites = siteBlocked
                        ? BlocklistEditing.removingBlocks(covering: host, from: preferences.blockedSites)
                        : BlocklistEditing.adding(host: host, to: preferences.blockedSites)
                }
            }
            let appBlocked = preferences.isBlocked(bundleID: app.bundleID)
            Button(appBlocked ? "Enable in \(app.name)" : "Disable in \(app.name)") {
                preferences.blockedApps = appBlocked
                    ? BlocklistEditing.removing(bundleID: app.bundleID, from: preferences.blockedApps)
                    : BlocklistEditing.adding(BlockedApp(bundleID: app.bundleID, name: app.name), to: preferences.blockedApps)
            }
            // The menu never activates Tabbit, so the check runs while the app is still in front.
            Button("Not working here?…") { DiagnosticReportWindowController.shared.show(for: app) }
        }

        Divider()

        if ModelUpgrade.offer(preferences: preferences, store: .shared) != nil {
            Button("Get better suggestions…") { SettingsWindowController.shared.show(page: .models) }
        }
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
        Button("Open Settings…") { SettingsWindowController.shared.show() }
            .keyboardShortcut(",")

        Divider()

        Button("Quit \(Brand.name)") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Menu items draw images as templates unless told otherwise, so the coloured dot is a non-template bitmap.
    private static func statusDot(on: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            (on ? NSColor.systemGreen : NSColor.secondaryLabelColor).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
