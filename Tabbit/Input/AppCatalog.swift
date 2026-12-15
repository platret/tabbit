import Foundation

/// How an app renders its text fields, which decides how Tabbit reads and writes them.
enum AppFamily: Equatable {
    case native
    /// Chrome and its relatives. Accessibility must be switched on and AX edits are applied asynchronously.
    case chromiumBrowser
    /// Electron apps (Slack, VS Code, Discord…) and other apps with Chromium built in: Microsoft Teams (Edge
    /// WebView2) and apps on the Chromium Embedded Framework. Same engine, switched on with `AXManualAccessibility`.
    case electron
}

/// Known browsers and editors, by bundle ID.
enum AppCatalog {
    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium",
        "company.thebrowser.Browser", "company.thebrowser.dia",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary",
        "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "com.operasoftware.Opera", "com.operasoftware.OperaGX",
        "com.vivaldi.Vivaldi",
    ]

    static let otherBrowsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.kagi.kagimacOS",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "app.zen-browser.zen",
    ]

    /// Apps that draw their text on their own canvas, where grey text at the caret cannot line up with the
    /// app's text. Suggestions there always float in the bubble under the line.
    /// Word, Excel and PowerPoint are left out until their caret reports are seen to be unreliable.
    static let floatingSuggestionApps: Set<String> = [
        "com.microsoft.onenote.mac",
    ]

    static func prefersFloatingSuggestions(_ bundleID: String) -> Bool {
        floatingSuggestionApps.contains(bundleID)
    }

    /// Apps where a small field's own frame may stand in for a caret nobody reports. Elsewhere a field without
    /// caret geometry keeps "no caret": no suggestion, and Tab stays the app's (launcher search bars, chat
    /// boxes in custom-drawn apps and code fields use it to move on).
    static func allowsFieldFrameAnchor(_ bundleID: String) -> Bool {
        prefersFloatingSuggestions(bundleID)
    }

    /// JetBrains IDEs (and Android Studio, built on them) merge the empty range at the caret with the previous
    /// character, sometimes one on another line, so only single characters give a usable caret there.
    static func mergesEmptyRangeBounds(_ bundleID: String) -> Bool {
        bundleID.hasPrefix("com.jetbrains.") || bundleID == "com.google.android.studio"
    }

    /// Frameworks that mean an app draws its text fields with Chromium: Electron, Microsoft's Edge WebView2 (the new
    /// Teams) and the Chromium Embedded Framework. Their fields answer like Chrome's (AX edits applied later, caret
    /// through text markers), so they need the same handling as Electron.
    static let embeddedChromiumFrameworks = [
        "Electron Framework.framework",
        "MSWebView2.framework",
        "Chromium Embedded Framework.framework",
    ]

    static func isBrowser(_ bundleID: String) -> Bool {
        chromiumBrowsers.contains(bundleID) || otherBrowsers.contains(bundleID)
    }

    static func family(bundleID: String, bundleURL: URL?, fileManager: FileManager = .default) -> AppFamily {
        if chromiumBrowsers.contains(bundleID) { return .chromiumBrowser }
        if let bundleURL {
            let frameworks = bundleURL.appendingPathComponent("Contents/Frameworks")
            for engine in embeddedChromiumFrameworks
            where fileManager.fileExists(atPath: frameworks.appendingPathComponent(engine).path) {
                return .electron
            }
        }
        return .native
    }

    /// Host of a web page URL, lower-cased. Only http(s) pages have a host worth blocking.
    static func host(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty
        else { return nil }
        return host
    }
}
