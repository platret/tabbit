import Foundation

/// Every user-visible product name and link lives here, so renaming the app is a one-file change.
enum Brand {
    static let name = "Tabbit"
    static let tagline = "Autocomplete for your whole Mac. Local and free."
    static let bundleID = "app.tabbit.Tabbit"
    static let repoURL = URL(string: "https://github.com/platret/tabbit")!
    static let issuesURL = URL(string: "https://github.com/platret/tabbit/issues/new/choose")!
    static let websiteURL = URL(string: "https://tabbit.alexplatret.com")!
    static let websiteLabel = "tabbit.alexplatret.com"
    static let authorName = "Alex"
    static let authorURL = URL(string: "https://alexplatret.com")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}

enum WindowID {
    static let settings = "settings"
    static let onboarding = "onboarding"
}
