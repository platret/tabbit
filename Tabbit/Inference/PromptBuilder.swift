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
    /// Screen context is kept short: a small model copies what it reads, and every line it does not need is one
    /// more thing to drift towards. The lines nearest the field are kept. On long mails, chats and forum pages 1,200
    /// characters gave more right words than 600, and 1,800 no more than that (quality evaluation, `scr-` replays).
    var maxContextCharacters = 1200
    var maxContextLines = 24
    var maxSuffixCharacters = 160
    /// The newest learned terms always named; terms that appear in the context are named as well, up to
    /// `maxVocabularyTerms` in all.
    var newestVocabularyTerms = 24
    var maxVocabularyTerms = 32
    /// A trailing partial word longer than this is left alone instead of being healed.
    var maxHealingCharacters = 24
    /// German text with Swiss spelling gets `germanHeader`. Only on for the model it was measured with
    /// (`forDownloadedModel`).
    var labelsSwissGerman = false
    /// The user's note keeps its line breaks, so an example mail in it looks like one. Measured with Gemma 4 E2B Base on 20
    /// notes: with an example, what the note asks for was the next word in 81 % of the places instead of 50 % (62 % instead
    /// of 32 % on 8 notes written for a last check). Ordinary English and German texts were no worse for it, now that phrases
    /// copied from the note are held back (`SuggestionPolicy`). With one example note per language, wrong first words went up
    /// by 10 % in Italian and 5 % in Spanish against a rule, and not in French. A rule on its own does little.
    var keepsNoteLines = false

    /// The models that see 3,700 characters of typed text instead of 1,500, so names and words from earlier in a long
    /// document are still known. With Gemma 4 E2B Base the first word was right 2.4 points more often in long English
    /// documents and 6 points in German ones, and typing stayed as fast. `TextWindow` reads at least 4,000. Only the
    /// models this was measured with.
    static let modelsReadingFurtherBack: Set<String> = ["gemma-4-e2b-base", "gemma-4-e2b"]

    /// The labels saved keys with Gemma 4 E2B. A small test with Gemma 4 E4B showed no clear gain, and no other model was
    /// tried, so all of them keep the sentences.
    static func forDownloadedModel(id: String) -> PromptBuilder {
        var builder = PromptBuilder(labelsSwissGerman: id == "gemma-4-e2b")
        if modelsReadingFurtherBack.contains(id) { builder.maxPrefixCharacters = 3700 }
        builder.keepsNoteLines = id == "gemma-4-e2b-base"
        return builder
    }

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
        let window = visibleWindow(of: request.prefix)
        let (body, healing) = Self.splitHealingTail(window, maxCharacters: maxHealingCharacters)
        return CompletionPrompt(header: header(for: request, typedWindow: window), body: String(body), healing: String(healing))
    }

    /// The stable part of the prompt: where the user is writing and what the model should know.
    func header(for request: CompletionRequest) -> String {
        header(for: request, typedWindow: visibleWindow(of: request.prefix))
    }

    private func header(for request: CompletionRequest, typedWindow: Substring) -> String {
        if labelsSwissGerman, request.swissSpelling, request.language == .german {
            return germanHeader(for: request, typedWindow: typedWindow)
        }
        var lines: [String] = []
        let app = request.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        // The name is said once, as the subject. A base model continues text rather than following rules, so
        // a second "use it only for sign-offs" line would just put the name in front of it more often (and
        // "Hi " would drift towards "Hi Maya,"). It comes before the app, so it stays cached across apps.
        let name = Self.writerName(request.writerName)
        let writer = name.isEmpty ? "A person" : name
        lines.append(app.isEmpty ? "\(writer) is writing the text below." : "\(writer) is writing the text below in \(app).")

        let context = contextLines(request.context, appName: app, typed: typedWindow)
        if !context.isEmpty {
            lines.append("Context: " + context.joined(separator: "\n"))
        }

        let terms = vocabulary(request.vocabulary, context: request.context)
        if !terms.isEmpty {
            lines.append("Names and terms the writer uses: " + terms.joined(separator: ", ") + ".")
        }

        // Learned phrases are not named here: the model would steer every text towards them. An exact phrase
        // match is offered without the model (`PhraseMatcher`).

        // What the user wrote about how they write comes before the tone: both stay the same in an app.
        if let line = WritingInstructions.promptLine(request.instructions, keepsLines: keepsNoteLines) { lines.append(line) }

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

    /// With Gemma 4 E2B, German text with Swiss spelling gets short labels instead of English sentences, with the app and the language right
    /// before the text. On 30 German texts that saved about 3 more keys per 100 characters, without clearly more wrong
    /// suggestions. Most of it (about 2) comes from leaving out `WritingLanguage.swissSpellingLine`: the model need not be
    /// told, because the engine writes every ß as ss before a suggestion shows (`SwissSpelling`). Without Swiss spelling the
    /// labels gained nothing on German texts, nor on English ones, so all other text keeps the sentences.
    /// Measured in the app's engine with a suggestion length of 6 words.
    private func germanHeader(for request: CompletionRequest, typedWindow: Substring) -> String {
        let app = request.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = contextLines(request.context, appName: app, typed: typedWindow)
        let terms = vocabulary(request.vocabulary, context: request.context)
        if !terms.isEmpty { lines.append("Names: " + terms.joined(separator: ", ")) }
        if let line = WritingInstructions.promptLine(request.instructions, keepsLines: keepsNoteLines) { lines.append(line) }
        if let tone = request.writingStyle.promptLine { lines.append(tone) }
        let suffix = Self.sameLineSuffix(request.suffix, maxCharacters: maxSuffixCharacters)
        if !suffix.isEmpty { lines.append("After the cursor: \"\(suffix)\"") }
        if !app.isEmpty { lines.append("App: \(app)") }
        // Only where the writer's own name goes. As a label that is always there it led to greetings of the writer
        // ("Hi Maya,"), and the rest of the text was no better for it.
        let name = Self.writerName(request.writerName)
        if !name.isEmpty, Self.isAfterSignOff(typedWindow) || Self.isAfterIntroduction(typedWindow) { lines.append("Writer: \(name)") }
        lines.append("Language: German (Switzerland)")
        return lines.joined(separator: "\n") + "\nText:\n"
    }

    // MARK: - Pieces (internal for tests)

    /// The context as lines: the "App:" line goes (the first header line names the app), line breaks stay, lines
    /// that repeat the writer's own text go (a mail draft is on screen too, and the model would copy it), and the
    /// lines furthest from the field go first until it fits. Only changes when the context does, or when the typed
    /// text comes to repeat another line, so the header stays put while the user types.
    func contextLines(_ context: String?, appName: String, typed: Substring) -> [String] {
        guard let context else { return [] }
        let typedGrams = Self.wordGrams(String(typed), length: 6)
        var lines = context.split(whereSeparator: \.isNewline).map { Self.collapsingWhitespace(String($0)) }.filter { !$0.isEmpty }
        if !appName.isEmpty { lines.removeAll { $0 == "App: \(appName)" } }
        if !typedGrams.isEmpty {
            lines.removeAll { !Self.wordGrams($0, length: 6).isDisjoint(with: typedGrams) }
        }
        if lines.last == ContextAssembler.visibleTextLabel { lines.removeLast() }
        // The labelled lines at the top (window, page) stay; visible text is dropped from its far end.
        let labelled = lines.prefix { !$0.hasPrefix(ContextAssembler.visibleTextLabel) }.count
        func size() -> Int { lines.reduce(0) { $0 + $1.count } + max(0, lines.count - 1) }
        while lines.count > labelled + 1, size() > maxContextCharacters || lines.count > maxContextLines {
            lines.remove(at: labelled + 1)
        }
        if lines.count == labelled + 1, lines.last == ContextAssembler.visibleTextLabel { lines.removeLast() }
        // One line too long on its own (a page title, or context from elsewhere): cut it at a word.
        while size() > maxContextCharacters, let last = lines.last {
            let room = maxContextCharacters - (size() - last.count)
            if room < 20 { lines.removeLast() } else { lines[lines.count - 1] = Self.truncated(last, to: room - 1) }
        }
        return lines
    }

    /// The newest `newestVocabularyTerms` terms plus any that appear in the context, in stored order (oldest
    /// first), at most `maxVocabularyTerms`.
    func vocabulary(_ terms: [String], context: String?) -> [String] {
        let unique = Self.uniqueTerms(terms)
        let newest = Set(unique.suffix(newestVocabularyTerms).map { $0.lowercased() })
        let contextWords = Set(Self.wordGrams(context ?? "", length: 1))
        let chosen = unique.filter { term in
            let words = Self.wordGrams(term, length: 1)
            return newest.contains(term.lowercased()) || (!words.isEmpty && words.allSatisfy(contextWords.contains))
        }
        return Array(chosen.suffix(maxVocabularyTerms))
    }

    /// Lower-cased runs of `length` words (letters and digits only), joined by spaces.
    static func wordGrams(_ text: String, length: Int) -> Set<String> {
        let words = text.lowercased().split { !isWordCharacter($0) }.map(String.init)
        guard words.count >= length else { return [] }
        return Set((0...(words.count - length)).map { words[$0..<($0 + length)].joined(separator: " ") })
    }

    /// What the model sees of the typed text. Text mostly in other scripts (Chinese, Japanese, Russian) takes more tokens
    /// for each character, so the longer window could push the header out of the model's memory. It gets the usual one.
    private func visibleWindow(of text: String) -> Substring {
        let usual = PromptBuilder().maxPrefixCharacters
        let isMostlyLatin = text.utf8.count * 2 <= text.unicodeScalars.count * 3
        return Self.visibleWindow(of: text, maxCharacters: isMostlyLatin ? maxPrefixCharacters : min(usual, maxPrefixCharacters),
                                  stride: windowStride)
    }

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

    /// The caret is after a sign-off with a comma, or in the word after it ("Liebe Grüsse, Ma").
    static func isAfterSignOff(_ typed: Substring) -> Bool {
        guard let end = typed.lastIndex(where: { !isWordCharacter($0) }),
              let word = typed[...end].suffix(80).split(whereSeparator: \.isWhitespace).last, word.hasSuffix(",") else { return false }
        return SuggestionGuard.signOffs.contains(SuggestionGuard.normalized(String(word)))
    }

    /// The caret is where a German writer gives their name ("Mein Name ist ", "Ich bin Ma"). Without the writer's name the
    /// model makes one up there. After "ich bin" and "hier ist" only once a capital is typed: mostly no name follows.
    static func isAfterIntroduction(_ typed: Substring) -> Bool {
        let tail = typed.suffix(80)
        guard let end = tail.lastIndex(where: { !isWordCharacter($0) }) else { return false }
        let lead = tail[...end].split(whereSeparator: \.isWhitespace).suffix(2).map { $0.lowercased() }
        switch lead {
        case ["ich", "heisse"], ["ich", "heiße"], ["name", "ist"], ["vorname", "ist"]: return true
        case ["ich", "bin"], ["hier", "ist"]: return tail[tail.index(after: end)...].first?.isUppercase == true
        default: return false
        }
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
    static func truncated(_ text: String, to maxCharacters: Int) -> String {
        guard text.count > maxCharacters else { return text }
        let hardCut = text.prefix(maxCharacters)
        let cut = hardCut.lastIndex(where: \.isWhitespace).map { hardCut[..<$0] } ?? hardCut
        return cut + "…"
    }
}
