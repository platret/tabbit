import Foundation

/// What the user wrote about how they write, for one app, on top of the note for all apps.
struct AppInstructions: Codable, Hashable, Identifiable {
    var bundleID: String
    var text: String

    var id: String { bundleID }
}

/// The user's own notes for the model ("I'm an apprentice, I write short and direct"), entered in Settings › Style.
/// They go into the prompt header, so they steer a suggestion like context does; no model is sure to obey them. An example
/// text works better than a rule: a base model goes on in the way it has read, and "never dear" puts "dear" in front of it.
enum WritingInstructions {
    /// Longer notes push the text itself out of a small model's focus.
    static let maxLength = 300

    /// Without template marks and without a line that looks like the header's "Text:", so a note can neither break the
    /// header apart nor open a chat turn. Line breaks stay, as an example mail needs them.
    static func promptSafe(_ raw: String) -> String {
        let lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
            line.filter { !"<>|\"“”`".contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.filter { $0.lowercased() != "text:" }
        let kept = lines.enumerated().filter { $0.offset == 0 || !$0.element.isEmpty || !lines[$0.offset - 1].isEmpty }
        return String(kept.map(\.element).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The notes that apply in an app: the one for all apps first, the app's own after it. A note of several lines may end
    /// in an example's name ("Cheers,⏎Maya"), so only one of a single line gets its full stop.
    static func combined(everywhere: String, app: String?) -> String {
        let notes = [everywhere, app ?? ""].map(promptSafe).filter { !$0.isEmpty }
        let hasLines = notes.contains { $0.contains("\n") }
        return notes.map { note in
            note.contains("\n") || CaretPosition.sentenceEnders.contains(note.last!) ? note : note + "."
        }.joined(separator: hasLines ? "\n" : " ")
    }

    /// The line for the prompt header, or nil without a note. The same on every keystroke in an app, so the cached
    /// header stays put. Line breaks only for the models they were measured with (`PromptBuilder.keepsNoteLines`).
    static func promptLine(_ instructions: String, keepsLines: Bool) -> String? {
        guard !instructions.isEmpty else { return nil }
        let note = keepsLines ? instructions : instructions.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "About the writer and how they write: \(note)"
    }
}

extension Preferences {
    func writingInstructions(forBundleID bundleID: String) -> String {
        WritingInstructions.combined(everywhere: writingInstructions, app: appInstructions(bundleID: bundleID))
    }

    /// The app's own note as typed ("" when there is none).
    func appInstructions(bundleID: String) -> String {
        writingInstructionsApps.first { $0.bundleID == bundleID }?.text ?? ""
    }

    /// An empty note removes the entry.
    func setAppInstructions(_ text: String, bundleID: String) {
        guard text != appInstructions(bundleID: bundleID) else { return }
        let index = writingInstructionsApps.firstIndex { $0.bundleID == bundleID }
        if text.isEmpty {
            writingInstructionsApps.removeAll { $0.bundleID == bundleID }
        } else if let index {
            writingInstructionsApps[index].text = text
        } else {
            writingInstructionsApps.append(AppInstructions(bundleID: bundleID, text: text))
        }
    }
}
