import Foundation

/// What Tabbit can tell about the focused field of an app, for the "Not working here?" report: yes/no checks,
/// the field's Accessibility role names and a character count. It never holds text from the field, its window
/// or its page; `from(field:…)` takes what it needs from a snapshot and drops the rest.
struct FocusProbe: Equatable {
    /// The app reports a focused element at all.
    var elementFound = false
    /// Accessibility role and subrole, e.g. "AXTextArea". Only Apple-style "AX…" names are kept.
    var role: String?
    var subrole: String?
    var isEditable = false
    var hasSelectedRange = false
    var isSecure = false
    /// The field's text could be read (never in secure fields).
    var textReadable = false
    /// How many UTF-16 characters were read around the caret (big fields are only read near the caret).
    var textLength: Int?
    /// How the caret was found, or nil when it was not.
    var caretSource: CaretSource?
    /// The field is on a web page in a browser.
    var isInWebPage = false
    /// That page's site is on the user's blocklist.
    var siteBlocked = false
    /// The app or the page's site is blocked, so the field's text was left alone: not read, not counted.
    var textSkipped = false

    /// Longest role name kept; real ones are far shorter.
    static let maxRoleNameLength = 48

    /// Keeps an Accessibility role name only when it looks like one ("AX" then letters), so nothing an app
    /// chose to put there (a web page's own words, say) can reach the report.
    static func roleName(_ value: String?) -> String? {
        guard let value, value.count <= maxRoleNameLength, value.hasPrefix("AX"), value.count > 2,
              value.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("A"..."Z").contains($0) })
        else { return nil }
        return value
    }

    /// Whether the check-up may read the focused field's text. Never in a blocked app or on a blocked site:
    /// Tabbit stays out of those, the check-up too.
    static func readsText(host: String?, appBlocked: Bool, isBlockedHost: (String) -> Bool) -> Bool {
        !appBlocked && !(host.map(isBlockedHost) ?? false)
    }

    /// The probe for a focused element, built from the field Tabbit read there (nil when it read none) and what
    /// it noticed on the way. The field's text, window title and page host are used for counts and checks only.
    /// - Parameters:
    ///   - isSecure: the element is a secure field (also when no snapshot came back).
    ///   - textReadable: whether the text could be read; defaults to "a field came back and is not secure".
    ///   - host: the page's host when no field came back (a field's own `browserHost` wins).
    ///   - textSkipped: the text was left alone because the app or site is blocked; no count is given.
    static func from(
        field: FieldSnapshot?,
        role: String?,
        subrole: String?,
        isEditable: Bool,
        hasSelectedRange: Bool,
        isSecure: Bool = false,
        textReadable: Bool? = nil,
        host: String? = nil,
        textSkipped: Bool = false,
        isBlockedHost: (String) -> Bool
    ) -> FocusProbe {
        var probe = FocusProbe(elementFound: true, role: roleName(role), subrole: roleName(subrole),
                               isEditable: isEditable, hasSelectedRange: hasSelectedRange)
        probe.isSecure = isSecure || field?.isSecure == true
        probe.textSkipped = textSkipped && !probe.isSecure
        probe.textReadable = !probe.isSecure && !probe.textSkipped && (textReadable ?? (field != nil))
        if probe.textReadable, let field {
            probe.textLength = field.textBeforeCaret.utf16.count + field.selectedText.utf16.count
                + field.textAfterCaret.utf16.count
        }
        if let field, field.caretRect != nil { probe.caretSource = field.caretSource }
        let pageHost = field?.browserHost ?? host
        probe.isInWebPage = pageHost != nil
        probe.siteBlocked = pageHost.map(isBlockedHost) ?? false
        return probe
    }
}
