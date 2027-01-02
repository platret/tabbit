import Foundation

/// How suggestions should sound in an app: one fixed line in the prompt header, or none for Automatic.
/// Stored by raw value, so the cases keep their names.
enum WritingStyle: String, CaseIterable, Identifiable, Codable {
    /// No hint: the model follows the text that is already there.
    case automatic
    case casual
    case professional
    case short

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return tr("Automatic")
        case .casual: return tr("Casual")
        case .professional: return tr("Professional")
        case .short: return tr("Short")
        }
    }

    var subtitle: String {
        switch self {
        case .automatic: return tr("No hint, \(Brand.name) follows your text.")
        case .casual: return tr("Relaxed, like a message to a friend.")
        case .professional: return tr("Clear and polite, like a work email.")
        case .short: return tr("Brief and to the point.")
        }
    }

    /// The tone line for the prompt header, or nil for Automatic. Fixed text, so the header (and the KV cache
    /// behind it) stays the same on every keystroke in the same app.
    var promptLine: String? {
        switch self {
        case .automatic: return nil
        case .casual: return "Tone: casual and relaxed, like a message to a friend."
        case .professional: return "Tone: clear and professional, like a work email."
        case .short: return "Tone: brief and to the point."
        }
    }
}

/// An app on the user's Style list. An explicit Automatic counts too: it turns a built-in default off.
struct AppWritingStyle: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    /// The style the user picked, or nil for an app they added but have not picked a style for yet: it follows
    /// the built-in sites and the default style like any app not on the list.
    var style: WritingStyle?

    var id: String { bundleID }

    init(bundleID: String, name: String, style: WritingStyle?) {
        self.bundleID = bundleID
        self.name = name
        self.style = style
    }

    private enum CodingKeys: String, CodingKey { case bundleID, name, style }

    /// The style key must be there (null for "not picked yet"), so an entry that lost it is skipped, not
    /// silently turned into an added app.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try container.decode(String.self, forKey: .bundleID)
        name = try container.decode(String.self, forKey: .name)
        style = try container.decode(WritingStyle?.self, forKey: .style)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bundleID, forKey: .bundleID)
        try container.encode(name, forKey: .name)
        try container.encode(style, forKey: .style)
    }
}

/// A website on the user's Style list, in any browser. The host also covers its subdomains.
struct SiteWritingStyle: Codable, Hashable, Identifiable {
    /// Lower-cased, without "www." (`BlocklistEditing.normalizedHost`), e.g. "linkedin.com".
    var host: String
    var style: WritingStyle

    var id: String { host }
}

/// The styles Tabbit picks before the user changes anything. None of these are stored; the user's own choices
/// in `Preferences.writingStyleApps` win over them.
enum WritingStyleDefaults {
    static let apps: [String: WritingStyle] = [
        "com.apple.MobileSMS": .casual,
        "net.whatsapp.WhatsApp": .casual,
        "desktop.WhatsApp": .casual,
        "com.hnc.Discord": .casual,
        "ru.keepcoder.Telegram": .casual,
        "org.telegram.desktop": .casual,
        "org.whispersystems.signal-desktop": .casual,
        "com.apple.mail": .professional,
        "com.microsoft.Outlook": .professional,
        "com.tinyspeck.slackmacgap": .short,
        "com.microsoft.teams2": .short,
        "com.microsoft.teams": .short,
    ]

    /// Names for the Style page, for built-in apps the user has not added themselves. Each one is different, so
    /// an old and a new version of the same app can be told apart when both are installed.
    static let appNames: [String: String] = [
        "com.apple.MobileSMS": "Messages",
        "net.whatsapp.WhatsApp": "WhatsApp",
        "desktop.WhatsApp": "WhatsApp (old)",
        "com.hnc.Discord": "Discord",
        "ru.keepcoder.Telegram": "Telegram",
        "org.telegram.desktop": "Telegram Desktop",
        "org.whispersystems.signal-desktop": "Signal",
        "com.apple.mail": "Mail",
        "com.microsoft.Outlook": "Microsoft Outlook",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams (classic)",
    ]

    /// Web mail in any browser. A host also covers its subdomains.
    static let sites: [String: WritingStyle] = [
        "mail.google.com": .professional,
        "outlook.live.com": .professional,
        "outlook.office.com": .professional,
        "outlook.office365.com": .professional,
    ]
}

/// Picks the style for the field the user is typing in.
enum WritingStyleResolver {
    /// The user's choice for the website beats their choice for the app (an explicit Automatic counts in both), which
    /// beats a built-in site, which beats a built-in app, which beats the user's default style. An app added with no
    /// style picked yet has no say.
    static func style(bundleID: String, host: String?, sites: [SiteWritingStyle] = [], overrides: [AppWritingStyle],
                      globalDefault: WritingStyle) -> WritingStyle {
        if let site = userStyle(for: host, in: sites) { return site }
        if let override = overrides.first(where: { $0.bundleID == bundleID }), let style = override.style {
            return style
        }
        if let site = siteStyle(for: host) { return site }
        if let app = WritingStyleDefaults.apps[bundleID] { return app }
        return globalDefault
    }

    /// The user's style for a web page's host. The closest entry wins: "docs.example.com" over "example.com".
    static func userStyle(for host: String?, in sites: [SiteWritingStyle]) -> WritingStyle? {
        guard let host = host?.lowercased(), !host.isEmpty else { return nil }
        return sites.filter { host == $0.host || host.hasSuffix("." + $0.host) }
            .max { $0.host.count < $1.host.count }?.style
    }

    /// The built-in style for a web page's host: an exact match or a subdomain of a listed host.
    static func siteStyle(for host: String?) -> WritingStyle? {
        guard let host = host?.lowercased(), !host.isEmpty else { return nil }
        if let exact = WritingStyleDefaults.sites[host] { return exact }
        return WritingStyleDefaults.sites.first { host.hasSuffix("." + $0.key) }?.value
    }
}
