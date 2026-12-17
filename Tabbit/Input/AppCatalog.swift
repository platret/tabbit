import Foundation

/// How an app renders its text fields, which decides how Tabbit reads and writes them.
enum AppFamily: Equatable {
    case native
    /// Chrome and its relatives. Accessibility must be switched on and AX edits are applied asynchronously.
    case chromiumBrowser
    /// Electron apps (Slack, VS Code, Discord…) and other apps with Chromium built in: Microsoft Teams (Edge
    /// WebView2) and apps on the Chromium Embedded Framework. Same engine, switched on with `AXManualAccessibility`.
    /// Found by the framework in the bundle, or by Electron's marks in Info.plist when the framework is renamed
    /// or kept elsewhere (Discord ships no "Electron Framework" folder).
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
        "net.imput.helium",
    ]

    /// The file type Chromium browsers declare for their extensions (.crx). An app that declares it and is not
    /// Electron is a Chromium browser, even one not listed above.
    static let chromiumBrowserTypeIdentifier = "org.chromium.extension"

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

    /// Mail apps. Here and on `webMailHosts`, the line after a sign-off gets the writer's name (`SignOffName`).
    static let mailApps: Set<String> = [
        "com.apple.mail", "com.microsoft.Outlook", "org.mozilla.thunderbird", "com.readdle.SparkDesktop",
        "com.readdle.smartemail-Mac", "it.bloop.airmail2", "com.mimestream.Mimestream", "com.freron.MailMate",
        "ch.protonmail.desktop",
    ]

    /// Web mail in any browser, by host; a host also covers its subdomains. Every web mail site with a built-in
    /// writing style (`WritingStyleDefaults.sites`) is one. Not iCloud Mail: www.icloud.com serves all of iCloud.
    static let webMailHosts: Set<String> = [
        "mail.google.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com", "outlook.cloud.microsoft",
        "mail.yahoo.com", "mail.aol.com", "mail.proton.me", "app.fastmail.com", "mail.zoho.com", "mail.zoho.eu",
        "mail.infomaniak.com", "app.hey.com", "app.tuta.com",
    ]

    /// A mail app, or a web mail page (`host`: the page's host when the field is in a browser).
    static func isMail(bundleID: String, host: String?) -> Bool {
        if mailApps.contains(bundleID) { return true }
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return webMailHosts.contains(host) || webMailHosts.contains { host.hasSuffix("." + $0) }
    }

    /// The family of an installed app, from its bundle: the frameworks it ships and its Info.plist.
    /// `RunningAppRegistry` caches the answer per process.
    static func family(bundleID: String, bundleURL: URL?, fileManager: FileManager = .default) -> AppFamily {
        guard let bundleURL else { return family(bundleID: bundleID, frameworkNames: [], infoPlist: nil) }
        let frameworks = bundleURL.appendingPathComponent("Contents/Frameworks")
        let found = embeddedChromiumFrameworks.filter {
            fileManager.fileExists(atPath: frameworks.appendingPathComponent($0).path)
        }
        let infoPlist = NSDictionary(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        return family(bundleID: bundleID, frameworkNames: Set(found), infoPlist: infoPlist)
    }

    /// The family from what is known about a bundle, most certain first:
    /// 1. a known Chromium browser by bundle ID;
    /// 2. a Chromium engine among its frameworks (Electron, Edge WebView2, Chromium Embedded Framework);
    /// 3. Electron's marks in Info.plist: `ElectronAsarIntegrity`, or Electron's `AtomApplication` principal class;
    /// 4. the Chromium extension file type in Info.plist: a Chromium browser;
    /// 5. otherwise native.
    static func family(bundleID: String, frameworkNames: Set<String>, infoPlist: [String: Any]?) -> AppFamily {
        if chromiumBrowsers.contains(bundleID) { return .chromiumBrowser }
        if embeddedChromiumFrameworks.contains(where: frameworkNames.contains) { return .electron }
        guard let infoPlist else { return .native }
        if infoPlist[electronAsarIntegrityKey] != nil
            || infoPlist["NSPrincipalClass"] as? String == electronPrincipalClass {
            return .electron
        }
        if declaresType(chromiumBrowserTypeIdentifier, in: infoPlist) { return .chromiumBrowser }
        return .native
    }

    /// Info.plist key Electron adds to check its app archive; only Electron apps have it.
    static let electronAsarIntegrityKey = "ElectronAsarIntegrity"
    /// Electron's application class (from its old name, Atom Shell).
    static let electronPrincipalClass = "AtomApplication"

    private static func declaresType(_ identifier: String, in infoPlist: [String: Any]) -> Bool {
        ["UTExportedTypeDeclarations", "UTImportedTypeDeclarations"].contains { key in
            (infoPlist[key] as? [[String: Any]] ?? []).contains { $0["UTTypeIdentifier"] as? String == identifier }
        }
    }

    /// Host of a web page URL, lower-cased. Only http(s) pages have a host worth blocking.
    static func host(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty
        else { return nil }
        return host
    }
}
