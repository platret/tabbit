import Foundation

/// Turns a `CompletionRequest` into the plain text a local model continues.
///
/// The layout is chosen for KV-cache reuse: a context header that rarely changes comes first, the typed text
/// comes last. Consecutive keystrokes therefore produce prompts that share almost all of their tokens, and the
/// backend only has to decode the few new ones.
struct PromptBuilder {
    /// Roughly how much typed text the model sees.
    var maxPrefixCharacters = 1500
    /// The visible window moves in steps of this many characters, so it stays put while the user types.
    var windowStride = 256
    var maxContextCharacters = 1200
    var maxSuffixCharacters = 160
    var maxVocabularyTerms = 40
    /// The newest phrases named in the header. Few, because each is a whole sentence.
    var maxPhrases = 8
    /// A trailing partial word longer than this is left alone instead of being healed.
    var maxHealingCharacters = 24

    struct CompletionPrompt: Equatable {
        var header: String
        /// The visible part of the typed text, without `healing`.
        var body: String
        /// Text cut from the end of the typed text. The model's output has to start with exactly these
        /// characters (token healing); they are removed again before the suggestion is shown.
        var healing: String

        /// What the model reads. Generation starts right after it.
        var text: String { header + body }
        /// The visible typed text, for chat models that read it whole.
        var typedText: String { body + healing }
    }

    func completionPrompt(for request: CompletionRequest) -> CompletionPrompt {
        let window = Self.visibleWindow(of: request.prefix, maxCharacters: maxPrefixCharacters, stride: windowStride)
        let (body, healing) = Self.splitHealingTail(window, maxCharacters: maxHealingCharacters)
        return CompletionPrompt(header: header(for: request), body: String(body), healing: String(healing))
    }

    /// The stable part of the prompt: where the user is writing and what the model should know.
    func header(for request: CompletionRequest) -> String {
        var lines: [String] = []
        let app = request.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        // The name is said once, as the subject. A base model continues text rather than following rules, so
        // a second "use it only for sign-offs" line would just put the name in front of it more often (and
        // "Hi " would drift towards "Hi Maya,"). It comes before the app, so it stays cached across apps.
        let name = Self.writerName(request.writerName)
        let writer = name.isEmpty ? "A person" : name
        lines.append(app.isEmpty ? "\(writer) is writing the text below." : "\(writer) is writing the text below in \(app).")

        if let context = request.context.map(Self.collapsingWhitespace), !context.isEmpty {
            lines.append("Context: " + Self.truncated(context, to: maxContextCharacters))
        }

        let terms = Self.uniqueTerms(request.vocabulary).prefix(maxVocabularyTerms)
        if !terms.isEmpty {
            lines.append("Names and terms the writer uses: " + terms.joined(separator: ", ") + ".")
        }

        // Stored order, newest last: the list only changes when a phrase is learned or removed, so the header
        // (and the KV cache behind it) stays the same while the user types.
        let phrases = Self.uniqueTerms(request.phrases.map(Self.promptSafePhrase)).suffix(maxPhrases)
        if !phrases.isEmpty {
            lines.append("Phrases the writer often uses: " + phrases.map { "\"\($0)\"" }.joined(separator: "; ") + ".")
        }

        // The tone the user picked for this app; the same on every keystroke, so the cached header stays put.
        if let tone = request.writingStyle.promptLine { lines.append(tone) }

        // The language being written and its spelling: fixed per field once detected, so the cached header stays put.
        if let line = request.language?.promptLine { lines.append(line) }
        if request.swissSpelling, request.language == .german { lines.append(WritingLanguage.swissSpellingLine) }

        let suffix = Self.sameLineSuffix(request.suffix, maxCharacters: maxSuffixCharacters)
        if !suffix.isEmpty {
            lines.append("The current line continues after the cursor with: \"\(suffix)\"")
        }

        return lines.joined(separator: "\n") + "\n\nText:\n"
    }

    // MARK: - Pieces (internal for tests)

    /// The last part of `text`, about `maxCharacters` long. The start only moves in `stride` steps and is
    /// snapped to a word boundary, so typing more characters at the end keeps the window start fixed.
    static func visibleWindow(of text: String, maxCharacters: Int, stride: Int) -> Substring {
        let count = text.count
        guard count > maxCharacters else { return text[...] }
        let excess = count - maxCharacters
        let offset = (excess / max(stride, 1)) * max(stride, 1)
        var start = text.index(text.startIndex, offsetBy: offset)
        let searchEnd = text.index(start, offsetBy: 40, limitedBy: text.endIndex) ?? text.endIndex
        if offset > 0, let space = text[start..<searchEnd].firstIndex(where: \.isWhitespace) {
            start = text.index(after: space)
        }
        return text[start...]
    }

    /// Splits off what token healing should regenerate:
    /// - trailing spaces (`"I will "` → `"I will"` + `" "`), because a prompt that ends in a lone space
    ///   tokenizes unlike anything the model saw in training;
    /// - a trailing word, with the space before it (`"move the mee"` → `"move the"` + `" mee"`), so the model
    ///   can finish the word with its natural tokens.
    static func splitHealingTail(_ text: Substring, maxCharacters: Int) -> (body: Substring, healing: Substring) {
        let horizontalSpace: (Character) -> Bool = { $0 == " " || $0 == "\t" }

        if let last = text.last, horizontalSpace(last) {
            let start = text.lastIndex(where: { !horizontalSpace($0) }).map(text.index(after:)) ?? text.startIndex
            return (text[..<start], text[start...])
        }

        guard let last = text.last, isWordCharacter(last) else { return (text, "") }
        var start = text.endIndex
        while start > text.startIndex, isWordCharacter(text[text.index(before: start)]) {
            start = text.index(before: start)
        }
        guard text.distance(from: start, to: text.endIndex) <= maxCharacters else { return (text, "") }
        if start > text.startIndex, horizontalSpace(text[text.index(before: start)]) {
            start = text.index(before: start)
        }
        return (text[..<start], text[start...])
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "'" || character == "’"
    }

    /// The writer's name as it may appear in a prompt: one line, no quotes or template markers, at most
    /// `UserName.maxLength` characters. Empty when there is none. It only changes when the setting changes,
    /// so the header (and the KV cache behind it) stays put while the user types.
    static func writerName(_ raw: String) -> String {
        UserName.promptSafe(raw)
    }

    /// The rule that tells an instruction-following chat model whose text it is, or nil without a name. Only the
    /// chat instructions use it; the plain completion header names the writer once and nothing more.
    static func writerNameLine(_ safeName: String) -> String? {
        guard !safeName.isEmpty else { return nil }
        return "The writer's name is \(safeName). Use it only where the writer would write it themselves (a sign-off, an introduction); it is never the name of the person they are writing to."
    }

    // MARK: - Helpers

    private static func sameLineSuffix(_ suffix: String, maxCharacters: Int) -> String {
        let line = suffix.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        return truncated(line, to: maxCharacters)
    }

    /// One line, no straight double quotes (they would end the quoting early), at most a phrase's length.
    static func promptSafePhrase(_ phrase: String) -> String {
        let line = collapsingWhitespace(phrase).replacingOccurrences(of: "\"", with: "'")
        return String(line.prefix(PhraseRules.maximumLength))
    }

    private static func uniqueTerms(_ terms: [String]) -> [String] {
        var seen = Set<String>()
        return terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Cuts at a word boundary and marks the cut with an ellipsis.
    private static func truncated(_ text: String, to maxCharacters: Int) -> String {
        guard text.count > maxCharacters else { return text }
        let hardCut = text.prefix(maxCharacters)
        let cut = hardCut.lastIndex(where: \.isWhitespace).map { hardCut[..<$0] } ?? hardCut
        return cut + "…"
    }
}
