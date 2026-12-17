import Foundation

/// Formats context for the model as short labelled lines:
///
///     App: Safari
///     Window: Re: Friday launch
///     Page: mail.google.com
///     Visible text:
///     …the lines nearest the field
enum ContextAssembler {
    static let characterLimit = 1800
    static let windowTitleLimit = 120
    static let visibleTextLabel = "Visible text:"
    static let windowLabel = "Window: "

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
            header.append(windowLabel + title)
        }
        if let host = pageHost?.trimmingCharacters(in: .whitespaces), !host.isEmpty {
            header.append("Page: \(host)")
        }

        var lines = header
        let room = limit - TextTrim.joinedCount(header) - 1 - visibleTextLabel.count - 1
        if let text = visibleText?.fitted(to: room).nonEmpty {
            lines.append(visibleTextLabel)
            lines.append(contentsOf: text.lines)
        }
        return lines.count > 1 ? lines.joined(separator: "\n") : nil
    }

    /// The words in an assembled context that people wrote: the window title and the visible text, without the labels
    /// and the app and page names, which say nothing about the language (`LanguageDetector.hint`).
    static func writtenText(of context: String) -> String {
        let lines = context.split(whereSeparator: \.isNewline)
        let visibleStart = lines.firstIndex { $0 == visibleTextLabel } ?? lines.endIndex
        var written = Array(lines[visibleStart...].dropFirst())
        if let title = lines[..<visibleStart].first(where: { $0.hasPrefix(windowLabel) }) {
            written.insert(title.dropFirst(windowLabel.count), at: 0)
        }
        return written.joined(separator: "\n")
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
