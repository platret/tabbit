import Foundation

/// Pure helpers behind the Style page, kept out of the views so they can be tested.
enum WritingStyleEditing {
    /// One app on the Style page.
    struct StyleRow: Equatable, Identifiable {
        var bundleID: String
        var name: String
        /// The style in use for the app outside web pages (its built-in style, or the default style, when the user
        /// has not picked one).
        var style: WritingStyle
        /// The style Tabbit picks for the app on its own, or nil for an app the user added.
        var builtInStyle: WritingStyle?
        /// The user picked a style for this app (not just added it).
        var isOverridden: Bool

        var id: String { bundleID }
        var isBuiltIn: Bool { builtInStyle != nil }

        /// The trailing button: back to the built-in style, out of the list, or nothing.
        var action: Action {
            if !isBuiltIn { return .remove }
            if isOverridden, let builtInStyle { return .reset(to: builtInStyle) }
            return .none
        }
    }

    enum Action: Equatable {
        case none
        case reset(to: WritingStyle)
        case remove
    }

    /// Built-in apps that are installed, plus every app the user added or set a style for, sorted by name.
    /// An app added with no style picked shows `globalDefault` (or its built-in style) and follows it.
    static func rows(overrides: [AppWritingStyle], installed: Set<String>,
                     globalDefault: WritingStyle = .automatic) -> [StyleRow] {
        var rows: [StyleRow] = []
        var seen = Set<String>()
        for override in overrides where seen.insert(override.bundleID).inserted {
            let builtIn = WritingStyleDefaults.apps[override.bundleID]
            rows.append(StyleRow(bundleID: override.bundleID,
                                 name: WritingStyleDefaults.appNames[override.bundleID] ?? override.name,
                                 style: override.style ?? builtIn ?? globalDefault,
                                 builtInStyle: builtIn,
                                 isOverridden: override.style != nil))
        }
        for (bundleID, style) in WritingStyleDefaults.apps where installed.contains(bundleID) && seen.insert(bundleID).inserted {
            rows.append(StyleRow(bundleID: bundleID, name: WritingStyleDefaults.appNames[bundleID] ?? bundleID,
                                 style: style, builtInStyle: style, isOverridden: false))
        }
        return rows.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.bundleID < $1.bundleID : order == .orderedAscending
        }
    }

    /// The list after the user adds `app` with no style picked: unchanged when it is already there.
    static func adding(_ app: BlockedApp, to overrides: [AppWritingStyle]) -> [AppWritingStyle] {
        guard !overrides.contains(where: { $0.bundleID == app.bundleID }) else { return overrides }
        return overrides + [AppWritingStyle(bundleID: app.bundleID, name: app.name, style: nil)]
    }

    /// The list after the user picks `style` for `app`. A built-in app set back to its own style is dropped
    /// from the list, so it follows the built-in style again and shows no Reset.
    static func setting(_ style: WritingStyle, for app: BlockedApp, in overrides: [AppWritingStyle]) -> [AppWritingStyle] {
        var result = overrides
        if WritingStyleDefaults.apps[app.bundleID] == style {
            result.removeAll { $0.bundleID == app.bundleID }
        } else if let index = result.firstIndex(where: { $0.bundleID == app.bundleID }) {
            result[index].style = style
        } else {
            result.append(AppWritingStyle(bundleID: app.bundleID, name: app.name, style: style))
        }
        return result
    }
}
