import Foundation

extension Preferences {
    /// The style for a field in this app (and web page, in a browser). See `WritingStyleResolver`.
    func writingStyle(forBundleID bundleID: String, host: String?) -> WritingStyle {
        WritingStyleResolver.style(bundleID: bundleID, host: host, overrides: writingStyleApps,
                                   globalDefault: writingStyleDefault)
    }

    /// Sets the style for an app. Picking a built-in app's own default again forgets the choice, so the app
    /// simply follows its built-in style.
    func setWritingStyle(_ style: WritingStyle, for app: BlockedApp) {
        writingStyleApps = WritingStyleEditing.setting(style, for: app, in: writingStyleApps)
    }

    /// Puts an app on the Style list without picking a style for it, so nothing changes until the user does.
    func addWritingStyleApp(_ app: BlockedApp) {
        writingStyleApps = WritingStyleEditing.adding(app, to: writingStyleApps)
    }

    /// Forgets the user's style for an app: a built-in app goes back to its default, any other app leaves the list.
    func resetWritingStyle(bundleID: String) {
        writingStyleApps.removeAll { $0.bundleID == bundleID }
    }

    /// Reads the stored per-app styles one by one. An entry with a style this version does not know (written by a
    /// newer Tabbit) is skipped and the others are kept; a repeated app keeps its first entry.
    nonisolated static func decodeWritingStyleApps(_ data: Data?) -> [AppWritingStyle] {
        guard let data, let entries = try? JSONDecoder().decode([LossyAppWritingStyle].self, from: data) else { return [] }
        var seen = Set<String>()
        return entries.compactMap(\.value).filter { seen.insert($0.bundleID).inserted }
    }
}

/// One stored entry that may fail to decode on its own without failing the whole list.
private struct LossyAppWritingStyle: Decodable {
    var value: AppWritingStyle?

    init(from decoder: Decoder) throws {
        value = try? AppWritingStyle(from: decoder)
    }
}
