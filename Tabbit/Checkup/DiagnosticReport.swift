import Foundation

/// Everything the "Not working here?" report says about one app, gathered by `DiagnosticCollector`.
/// Versions, settings and the checks and measurements of `FocusProbe`: no text from fields, no window titles, no web addresses
/// and no document names.
struct DiagnosticSnapshot: Equatable {
    var tabbitVersion: String
    var tabbitBuild: String
    /// As `ProcessInfo.operatingSystemVersionString` gives it, e.g. "Version 26.1 (Build 25B78)".
    var macOSVersion: String
    /// The Mac's model identifier (`hw.model`), e.g. "Mac14,2".
    var macModel: String
    /// "arm64".
    var architecture: String
    var appName: String
    var bundleID: String
    var appVersion: String?
    var family: AppFamily
    var probe: FocusProbe
    var appBlocked: Bool
    /// Suggestions are switched on and not paused.
    var suggestionsOn: Bool
    /// Switched on but paused for a while.
    var suggestionsPaused = false
    /// How the last request for a suggestion in this app ended. nil when there was none since Tabbit started, or it was
    /// on a blocked site.
    var lastTry: SuggestionTry? = nil
    /// How long the last requests in this app took: only times and counts. nil when there were none, or the app is blocked.
    var timings: RequestTimings? = nil
    var provider: ProviderKind
    var modelID: String
    /// "ready", "loading", "idle" or "failed". Never the error message (it can name files).
    var modelState: String
    /// Ollama and LM Studio only: whether their server answered on this Mac. nil for the built-in providers, or
    /// when it has not been checked yet. Never the server's address, its answers or any prompt.
    var serverReachable: Bool? = nil
    var accessibilityGranted: Bool
    var inputMonitoringGranted: Bool
    /// Tabbit's own last crash, when there was one in the last days.
    var lastCrash: CrashReport? = nil
}

/// Turns a `DiagnosticSnapshot` into the report the user sees, copies or sends: fixed "Key: value" lines.
/// Pure, so tests can prove nothing typed gets in.
enum DiagnosticReport {
    /// Every line's key, in order.
    static let keys = [
        "Tabbit", "macOS", "Mac", "App", "Bundle ID", "App version", "Tabbit family",
        "Focused element", "Role", "Subrole", "Editable", "Selected range", "Text readable", "Caret in text", "Caret",
        "Text selected", "Caret lookups", "Web accessibility",
        "Secure field", "In a web page", "App blocked", "Site blocked",
        "Suggestions", "Last try", "Speed", "Speed by step", "Provider", "Model", "Model state", "Server", "Accessibility", "Input Monitoring",
        "Last crash", "Crash place",
    ]

    /// Longest app name, version or model ID kept in a line.
    static let maxValueLength = 80

    static func text(for snapshot: DiagnosticSnapshot) -> String {
        let probe = snapshot.probe
        let suggestions = snapshot.suggestionsOn ? "on" : snapshot.suggestionsPaused ? "paused" : "off"
        let lines: [(String, String)] = [
            ("Tabbit", "\(clean(snapshot.tabbitVersion)) (\(clean(snapshot.tabbitBuild)))"),
            ("macOS", clean(snapshot.macOSVersion)),
            ("Mac", "\(clean(snapshot.macModel)) (\(clean(snapshot.architecture)))"),
            ("App", clean(snapshot.appName)),
            ("Bundle ID", clean(snapshot.bundleID)),
            ("App version", snapshot.appVersion.map(clean) ?? "unknown"),
            ("Tabbit family", familyName(snapshot.family)),
            ("Focused element", probe.elementFound ? "found" : "not found"),
            ("Role", probe.role ?? "none"),
            ("Subrole", probe.subrole ?? "none"),
            ("Editable", yesNo(probe.isEditable)),
            ("Selected range", yesNo(probe.hasSelectedRange)),
            ("Text readable", textReadable(probe)),
            ("Caret in text", caretInText(probe)),
            ("Caret", probe.caretSource.map { "found (\($0.rawValue))" } ?? "not found"),
            ("Text selected", probe.hasSelection.map(yesNo) ?? "not checked"),
            ("Caret lookups", probe.caretTrace?.summary ?? "not tried"),
            ("Web accessibility", probe.webAccessibility ?? "not checked"),
            ("Secure field", yesNo(probe.isSecure)),
            ("In a web page", yesNo(probe.isInWebPage)),
            ("App blocked", yesNo(snapshot.appBlocked)),
            ("Site blocked", yesNo(probe.siteBlocked)),
            ("Suggestions", suggestions),
            ("Last try", snapshot.lastTry?.summary ?? "none in this app"),
            ("Speed", snapshot.timings?.speedLine ?? "not measured yet"),
            ("Speed by step", snapshot.timings?.stepsLine ?? "not measured yet"),
            ("Provider", snapshot.provider.rawValue),
            ("Model", modelLine(snapshot)),
            ("Model state", clean(snapshot.modelState)),
            ("Server", serverLine(snapshot)),
            ("Accessibility", snapshot.accessibilityGranted ? "granted" : "not granted"),
            ("Input Monitoring", snapshot.inputMonitoringGranted ? "granted" : "not granted"),
            ("Last crash", snapshot.lastCrash.map { clean($0.summary) } ?? "none in the last \(CrashReport.maxAgeDays) days"),
            ("Crash place", snapshot.lastCrash.map(\.place) ?? "none"),
        ]
        return lines.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    }

    static func issueTitle(for snapshot: DiagnosticSnapshot) -> String {
        "Not working in \(clean(snapshot.appName))"
    }

    /// A new GitHub issue with the title and the report filled in, opened in the browser when the user asks.
    static func issueURL(for snapshot: DiagnosticSnapshot, maxLength: Int = 6000) -> URL {
        issueURL(title: issueTitle(for: snapshot), report: text(for: snapshot), maxLength: maxLength)
    }

    /// The issue URL for any title and report, kept under `maxLength` characters (browsers and GitHub refuse very
    /// long ones) by dropping the report's last lines and ending it with "…".
    static func issueURL(title: String, report: String, maxLength: Int = 6000) -> URL {
        let lines = report.components(separatedBy: "\n")
        func url(keeping count: Int) -> URL {
            var kept = lines.prefix(count).joined(separator: "\n")
            if count < lines.count { kept += kept.isEmpty ? "…" : "\n…" }
            return makeURL(title: title, body: issueBody(report: kept))
        }
        let whole = url(keeping: lines.count)
        if whole.absoluteString.count <= maxLength { return whole }
        // The most lines that fit: fewer lines always make a shorter URL.
        var low = 0, high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if url(keeping: middle).absoluteString.count <= maxLength { low = middle } else { high = middle - 1 }
        }
        return url(keeping: low)
    }

    /// The issue's text: two questions for the user, then the report in a code block.
    static func issueBody(report: String) -> String {
        """
        ### What happened?


        ### What did you expect?


        ### Check-up
        Made with "Not working here?" in \(Brand.name). It has no text from your fields.

        ```
        \(report)
        ```
        """
    }

    // MARK: Pieces

    static func familyName(_ family: AppFamily) -> String {
        switch family {
        case .native: return "native"
        case .electron: return "electron"
        case .chromiumBrowser: return "chromiumBrowser"
        }
    }

    private static func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }

    /// The catalog ID of a built-in model. An Ollama or LM Studio model's name is the user's own (it can name a
    /// private registry, a team or a project), so for those only whether one is picked.
    static func modelLine(_ snapshot: DiagnosticSnapshot) -> String {
        let id = clean(snapshot.modelID)
        if id.isEmpty { return "none" }
        return snapshot.provider.isLocalServer ? "picked (name not included)" : id
    }

    /// "not used" for the built-in models; for Ollama and LM Studio whether the server answered on this Mac.
    static func serverLine(_ snapshot: DiagnosticSnapshot) -> String {
        guard snapshot.provider.isLocalServer else { return "not used" }
        switch snapshot.serverReachable {
        case true?: return "reachable on this Mac"
        case false?: return "not reachable"
        case nil: return "not checked"
        }
    }

    private static func textReadable(_ probe: FocusProbe) -> String {
        if probe.textSkipped { return "not checked (blocked)" }
        guard probe.textReadable else { return "no" }
        guard let length = probe.textLength else { return "yes" }
        return "yes (\(length) \(length == 1 ? "character" : "characters"))"
    }

    private static func caretInText(_ probe: FocusProbe) -> String {
        guard probe.textReadable else { return "not known" }
        return probe.caretCorrection == 0 ? "as reported" : "corrected by \(probe.caretCorrection)"
    }

    /// One short line: no line breaks or backticks (they would break the report's layout), at most
    /// `maxValueLength` characters.
    private static func clean(_ value: String) -> String {
        let flat = value.map { $0.isNewline || $0 == "`" ? " " : String($0) }.joined()
            .trimmingCharacters(in: .whitespaces)
        return flat.count > maxValueLength ? String(flat.prefix(maxValueLength - 1)) + "…" : flat
    }

    /// Characters left as they are in the query; everything else is percent-encoded, "+" and "&" too, so GitHub
    /// reads them back exactly.
    private static let queryValueCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    private static func makeURL(title: String, body: String) -> URL {
        var components = URLComponents(url: Brand.repoURL.appendingPathComponent("issues/new"),
                                       resolvingAgainstBaseURL: false)!
        components.percentEncodedQueryItems = [("title", title), ("body", body)].map { name, value in
            URLQueryItem(name: name, value: value.addingPercentEncoding(withAllowedCharacters: queryValueCharacters))
        }
        return components.url!
    }
}
