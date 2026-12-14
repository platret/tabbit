import Foundation

/// Pure helpers behind the Blocklist page and the menu bar toggles.
enum BlocklistEditing {
    /// Turns what the user typed ("https://Mail.Google.com/inbox", "www.example.com") into a host ("mail.google.com",
    /// "example.com"). Returns nil when it is not a plausible host.
    static func normalizedHost(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, !text.contains(" ") else { return nil }

        if !text.contains("://") { text = "https://" + text }
        guard var host = URLComponents(string: text)?.host, !host.isEmpty else { return nil }

        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host == "localhost" || labels.count >= 2 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let isValid = labels.allSatisfy { label in
            !label.isEmpty && label.unicodeScalars.allSatisfy(allowed.contains)
                && !label.hasPrefix("-") && !label.hasSuffix("-")
        }
        return isValid ? host : nil
    }

    /// Adds a host unless it, or a parent domain that already covers it, is in the list.
    static func adding(host: String, to sites: [String]) -> [String] {
        let coveredAlready = sites.contains { host == $0 || host.hasSuffix("." + $0) }
        return coveredAlready ? sites : sites + [host]
    }

    /// Removes the host and every entry that blocks it through a parent domain, so the site really is unblocked.
    static func removingBlocks(covering host: String, from sites: [String]) -> [String] {
        sites.filter { !(host == $0 || host.hasSuffix("." + $0)) }
    }

    static func adding(_ app: BlockedApp, to apps: [BlockedApp]) -> [BlockedApp] {
        apps.contains { $0.bundleID == app.bundleID } ? apps : apps + [app]
    }

    static func removing(bundleID: String, from apps: [BlockedApp]) -> [BlockedApp] {
        apps.filter { $0.bundleID != bundleID }
    }
}
