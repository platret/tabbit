import AppKit

/// Checks an app's focused field for the report: `AXFocusReader` in the app, a stand-in in tests.
@MainActor
protocol FocusProbing {
    /// See `AXFocusReader.probe(pid:isBlockedHost:appBlocked:)`.
    func probe(pid: pid_t, isBlockedHost: (String) -> Bool, appBlocked: Bool) -> FocusProbe
}

extension AXFocusReader: FocusProbing {}

/// Gathers a `DiagnosticSnapshot` for the app the user was just in: Tabbit's and the Mac's versions, the app's
/// version and family, Tabbit's settings for it, and a read-only check of its focused field (`FocusProbe`).
@MainActor
enum DiagnosticCollector {
    /// The shared instances are used for every argument left out.
    static func collect(
        for app: MenuBarContext.FrontmostApp,
        preferences: Preferences? = nil,
        focus: FocusProbing,
        registry: RunningAppRegistry? = nil,
        inference: InferenceService? = nil,
        permissions: PermissionsCenter? = nil,
        lastTry: SuggestionTry? = nil,
        timings: RequestTimings? = nil,
        lastCrash: CrashReport? = CrashReport.latest()
    ) -> DiagnosticSnapshot {
        let preferences = preferences ?? .shared
        let registry = registry ?? .shared
        let inference = inference ?? .shared
        let permissions = permissions ?? .shared
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
        let bundleURL = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        let family = running.flatMap { registry.info(for: $0.processIdentifier)?.family }
            ?? AppCatalog.family(bundleID: app.bundleID, bundleURL: bundleURL)
        // A blocked app's field is not read, just as Tabbit never reads it while you type.
        let appBlocked = preferences.isBlocked(bundleID: app.bundleID)
        let probe = running.map {
            focus.probe(pid: $0.processIdentifier, isBlockedHost: preferences.isBlocked(host:), appBlocked: appBlocked)
        } ?? FocusProbe()
        permissions.refresh()
        return DiagnosticSnapshot(
            tabbitVersion: Brand.version,
            tabbitBuild: Brand.build,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            macModel: macModel() ?? "unknown",
            architecture: architecture,
            appName: app.name,
            bundleID: app.bundleID,
            appVersion: bundleURL.flatMap(appVersion(at:)),
            family: family,
            probe: probe,
            appBlocked: appBlocked,
            suggestionsOn: preferences.isActive,
            suggestionsPaused: preferences.suggestionsEnabled && preferences.isPaused,
            lastTry: lastTry,
            timings: timings,
            provider: preferences.provider,
            modelID: preferences.activeModelID,
            modelState: modelState(inference.status),
            serverReachable: preferences.provider.isLocalServer ? inference.serverReachable : nil,
            accessibilityGranted: permissions.accessibility,
            inputMonitoringGranted: permissions.inputMonitoring,
            lastCrash: lastCrash)
    }

    /// The backend's state in one word. A failure's message is left out: it can name files on this Mac.
    nonisolated static func modelState(_ status: InferenceService.Status) -> String {
        switch status {
        case .idle: return "idle"
        case .loading: return "loading"
        case .ready: return "ready"
        case .failed: return "failed"
        }
    }

    /// The app's own version, from its Info.plist.
    nonisolated static func appVersion(at bundleURL: URL) -> String? {
        guard let info = NSDictionary(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return (info["CFBundleShortVersionString"] ?? info["CFBundleVersion"]) as? String
    }

    /// The model identifier, e.g. "Mac14,2".
    nonisolated static func macModel() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }

    nonisolated static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}
