import Foundation

/// Formats context for the model as short labelled lines:
///
///     App: Safari
///     Window: Re: Friday launch
///     Page: mail.google.com
///     Visible text:
///     …the lines below the field, then the lines above it
enum ContextAssembler {
    static let characterLimit = 1800
    static let windowTitleLimit = 120
    /// How much text under the caret's line goes along (`adding(textBelowCaret:to:)`). On 32 texts with Gemma 4 E2B Base the
    /// first word was right in 69 % of the places with it instead of 58 % (600 characters: 67 %). `TextWindow` reads
    /// at most 1,000.
    static let belowCaretLimit = 1200
    static let visibleTextLabel = "Visible text:"

    /// Returns nil when there is nothing beyond the app name, which the request already carries.
    static func assemble(
        appName: String,
        windowTitle: String?,
        pageHost: String?,
        visibleText: VisibleText?,
        limit: Int = characterLimit
    ) -> String? {
        var header = ["App: \(appName)"]
        if let title = cleanWindowTitle(windowTitle, appName: appName) {
            header.append("Window: \(title)")
        }
        if let host = pageHost?.trimmingCharacters(in: .whitespaces), !host.isEmpty {
            header.append("Page: \(host)")
        }

        var lines = header
        let room = limit - TextTrim.joinedCount(header) - 1 - visibleTextLabel.count - 1
        if let text = visibleText?.fitted(to: room).nonEmpty {
            lines.append(visibleTextLabel)
            // The text above goes last: `PromptBuilder` cuts from the start, and what the user is answering is above.
            lines.append(contentsOf: text.below + text.above)
        }
        return lines.count > 1 ? lines.joined(separator: "\n") : nil
    }

    /// Adds the lines under the caret's line in the same field: the quoted mail under a reply, the rest of a document.
    /// The readers leave the field out, because what is above the caret reaches the model as the typed text.
    static func adding(textBelowCaret suffix: String, to context: String?, limit: Int = belowCaretLimit) -> String? {
        guard let lineEnd = suffix.firstIndex(where: \.isNewline) else { return context }
        var lines = context?.split(whereSeparator: \.isNewline).map(String.init) ?? []
        let known = Set(lines)
        // Only as much as can be kept is looked at: this runs on every keystroke, and a document can be long.
        let below = suffix[lineEnd...].prefix(limit * 2).split(whereSeparator: \.isNewline).compactMap { line in
            // A quoted mail in plain text starts every line with "> ".
            TextCleanup.normalized(String(line.drop { $0 == ">" || $0.isWhitespace }))
        }.filter { !known.contains($0) }
        let kept = TextTrim.keepingStart(of: below, limit: limit)
        guard !kept.isEmpty else { return context }
        if !lines.contains(visibleTextLabel) { lines.append(visibleTextLabel) }
        return (lines + kept).joined(separator: "\n")
    }

    /// Drops the "— Google Chrome" style suffix that repeats the app name, and titles that are just the app name.
    static func cleanWindowTitle(_ raw: String?, appName: String) -> String? {
        guard let raw, var title = TextCleanup.normalized(raw) else { return nil }
        for separator in [" - ", " — ", " – "] {
            let suffix = separator + appName
            if title.hasSuffix(suffix) {
                title.removeLast(suffix.count)
                break
            }
        }
        guard !title.isEmpty, title.caseInsensitiveCompare(appName) != .orderedSame else { return nil }
        return TextTrim.keepingStart(of: title, limit: windowTitleLimit)
    }
}
