import Foundation

/// An app a Shortcuts action can switch Tabbit on or off for.
struct IntentAppCandidate: Equatable, Hashable {
    var bundleID: String
    var name: String
}

/// The outcome of looking up what the user typed or picked in Shortcuts.
enum IntentAppMatch: Equatable {
    case found(IntentAppCandidate)
    /// Several apps fit equally well; their names, sorted.
    case ambiguous([String])
    case notFound
}

/// Finds an app by name or bundle ID. Pure, so the rules are easy to test.
///
/// Order: exact bundle ID, exact name (ignoring case, accents and a trailing ".app"), the only name that
/// starts with the query, the only name that contains it, and finally any well-formed bundle ID even when
/// that app is not running (so an app can be blocked before it is opened).
enum IntentAppMatcher {
    static func match(_ query: String, in candidates: [IntentAppCandidate]) -> IntentAppMatch {
        let query = normalizedQuery(query)
        guard !query.isEmpty else { return .notFound }
        let candidates = unique(candidates)

        if let app = candidates.first(where: { $0.bundleID.caseInsensitiveCompare(query) == .orderedSame }) {
            return .found(app)
        }
        if let app = candidates.first(where: { equalNames($0.name, query) }) {
            return .found(app)
        }
        for test in [hasNamePrefix, containsName] {
            let hits = candidates.filter { test($0.name, query) }
            if hits.count == 1, let app = hits.first { return .found(app) }
            if hits.count > 1 { return .ambiguous(hits.map(\.name).sorted()) }
        }
        if looksLikeBundleID(query) {
            return .found(IntentAppCandidate(bundleID: query, name: query))
        }
        return .notFound
    }

    /// "com.apple.mail", "net.kovidgoyal.kitty": at least two dot-separated parts of letters, digits, "-" and "_".
    static func looksLikeBundleID(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { $0.isASCII && allowed.contains($0) }
        }
    }

    // MARK: - Helpers

    private static func normalizedQuery(_ query: String) -> String {
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasSuffix(".app") { text = String(text.dropLast(4)).trimmingCharacters(in: .whitespaces) }
        return text
    }

    /// First entry per bundle ID wins, so callers can list running apps before remembered ones.
    private static func unique(_ candidates: [IntentAppCandidate]) -> [IntentAppCandidate] {
        var seen = Set<String>()
        return candidates.filter { !$0.bundleID.isEmpty && seen.insert($0.bundleID.lowercased()).inserted }
    }

    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    private static func equalNames(_ name: String, _ query: String) -> Bool {
        name.compare(query, options: options) == .orderedSame
    }

    private static func hasNamePrefix(_ name: String, _ query: String) -> Bool {
        name.range(of: query, options: options.union(.anchored)) != nil
    }

    private static func containsName(_ name: String, _ query: String) -> Bool {
        name.range(of: query, options: options) != nil
    }
}
