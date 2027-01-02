import Foundation
import os

/// Asking the model, and checking and showing what it writes.
extension CompletionEngine {
    func streamCompletion(for field: FieldSnapshot, generation: Int) async {
        guard readyBackend() != nil else { return noteNoModel() }
        let contextStart = RequestStopwatch.now()
        let context = await contextIfEnabled(for: field)
        guard isCurrent(generation) else { return }
        // Asked again: a Shortcuts rewrite may have taken the model while the context came in.
        guard let backend = readyBackend() else { return noteNoModel() }
        stopwatch?.noteContext(since: contextStart)
        note(.waitingForModel)

        let request = completionRequest(for: field, context: context, backend: backend)
        var raw = ""
        var suggestionID: UUID?
        /// The start of a suggestion the user turned down here ("the" of "the cat"), waiting for the rest of the stream
        /// to show whether it is that one again or another ("the dog").
        var held: String?
        /// A chat model's reply that finishes the typed word but came with a space ("invo" + " ice.") loses it.
        var joinsTypedWord = false
        /// The first word is checked once, as it comes in: the words streamed after it never change it.
        var checkedFirstWord = false
        /// The text so far only finishes the typed word, by too little to show (`ValueFloor`).
        var isBelowFloor = false
        let asked = RequestStopwatch.now()
        do {
            for try await piece in takeHeadStart(for: request, from: backend) ?? backend.complete(request) {
                guard isCurrent(generation) else { return }
                stopwatch?.notePiece(since: asked)
                raw += piece
                guard let cleaned = CompletionCleaner.clean(raw, prefix: request.prefix, suffix: request.suffix) else {
                    continue
                }
                var text = cleaned.text
                // Only Apple Intelligence answers as a chat (`ReplyJoiner`); the other backends continue the text and
                // finish the typed word themselves.
                if !checkedFirstWord, backend.kind == .apple {
                    switch chatWordJoin(text, request: request) {
                    case .keep: break
                    case .join: joinsTypedWord = true
                    case .drop:
                        logger.debug("No suggestion: the reply splits the typed word")
                        note(.nothingToShow)
                        return
                    }
                }
                if joinsTypedWord { text = String(text.drop(while: \.isWhitespace)) }
                if !checkedFirstWord {
                    guard finishesARealWord(text, request: request) else {
                        logger.debug("No suggestion: it would not finish the typed word into a known one")
                        note(.nothingToShow)
                        return
                    }
                    checkedFirstWord = true
                }
                text = british(text, request: request, bundleID: field.appBundleID)
                if let suggestionID {
                    guard active?.id == suggestionID else { return }
                    extendActiveSuggestion(to: text)
                } else if ValueFloor.isWorthShowing(spelled(text), after: request.prefix) {
                    if !cleaned.isFinal, startsATurnedDownOne(text, in: field) {
                        held = text
                        continue
                    }
                    guard let shownID = showCompletion(text, requestedFor: field) else { return }
                    suggestionID = shownID
                } else {
                    // Not shown yet, so nothing flashes: it may still grow past the floor as the next word comes in.
                    isBelowFloor = true
                }
                if cleaned.isFinal { break }
            }
        } catch is CancellationError {
            return
        } catch {
            logger.error("Completion failed: \(error.localizedDescription)")
            if suggestionID == nil, isCurrent(generation) {
                note(.failed)
                if held == nil { return }
            }
        }
        guard isCurrent(generation) else { return }
        if suggestionID == nil, held == nil {
            note(.nothingToShow)
            if !isBelowFloor { scheduleBareChoices(for: field, request: request) }
        }
        if suggestionID == nil, held == nil, isBelowFloor {
            logger.debug("No suggestion: it only finishes the typed word, by too little")
        }
        // The stream ended on only the start of what was turned down ("the" of "the cat"): that is another suggestion.
        if suggestionID == nil, let held { suggestionID = showCompletion(held, requestedFor: field) }
        guard let suggestionID, active?.id == suggestionID else { return }
        recordShownIfNeeded()
        choiceRequest = request
        scheduleChoices()
    }

    private func noteNoModel() {
        logger.debug("No suggestion: no model is ready")
        note(.modelNotReady)
    }

    func completionRequest(for field: FieldSnapshot, context: String?, backend: CompletionBackend) -> CompletionRequest {
        var request = CompletionRequest(
            prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
            context: backend.readsTextBelowCaret ? ContextAssembler.adding(textBelowCaret: field.textAfterCaret, to: context) : context,
            vocabulary: vocabulary.words, phrases: phrases.phrases, maxWords: maxSuggestionWords, appName: field.appName,
            writerName: preferences.userName, writingStyle: preferences.writingStyle(forBundleID: field.appBundleID, host: field.browserHost)
        )
        request.language = languageDetector.language(for: field)
        request.swissSpelling = preferences.swissSpelling
        request.instructions = preferences.writingInstructions(forBundleID: field.appBundleID)
        // Only for the content rules: the details never go into a prompt.
        request.ownFacts = AboutMeFacts(preferences: preferences).guardExemptions
        return request
    }

    /// When the caret is inside a word, the suggestion has to finish it into a word the spell checker, the vocabulary,
    /// the typed text or the context knows ("zur" + "b" is not one). While the language is unknown, any of the user's
    /// spelling languages will do. Not checked for Swiss German, where dialect words ("Znacht") are not in any
    /// dictionary (nor, with Swiss spelling on, while the language is unknown: it may be dialect).
    func finishesARealWord(_ suggestion: String, request: CompletionRequest) -> Bool {
        guard !writesSwissGerman(request) else { return true }
        let partial = Self.typedWord(before: request.prefix)
        let ending = String(suggestion.prefix(while: PromptBuilder.isWordCharacter))
        guard partial.contains(where: \.isLetter), !ending.isEmpty else { return true }
        return isKnownWord(partial + ending, request: request, typedPartial: partial)
    }

    private func writesSwissGerman(_ request: CompletionRequest) -> Bool {
        request.swissSpelling && (request.language == .german || request.language == nil)
    }

    /// The letters and digits right before the caret.
    static func typedWord(before prefix: String) -> String {
        String(prefix.reversed().prefix(while: PromptBuilder.isWordCharacter).reversed())
    }

    /// Known to the spell checker (in the detected language, or any of the user's spelling languages), capitalised or
    /// not ("Kubernetes"), or in the vocabulary, the typed text before `typedPartial`, or the context.
    func isKnownWord(_ raw: String, request: CompletionRequest, typedPartial: String) -> Bool {
        let word = raw.trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
        guard !word.isEmpty else { return false }
        if BrandWord.isBrandName(word) { return true }
        let spellChecker = typoDetector.spellChecker
        let languages: [String?]
        if let language = request.language {
            languages = [TypoDetector.spellingLanguage(for: language, preferred: spellChecker.preferredLanguages)
                ?? language.spellCheckerLanguage]
        } else {
            languages = spellChecker.preferredLanguages.isEmpty ? [nil] : spellChecker.preferredLanguages
        }
        let capitalised = word.prefix(1).uppercased() + word.dropFirst()
        for language in languages {
            if spellChecker.isKnownWord(word, language: language) { return true }
            if capitalised != word, spellChecker.isKnownWord(capitalised, language: language) { return true }
        }
        let lower = word.lowercased()
        if request.vocabulary.contains(where: { $0.lowercased() == lower }) { return true }
        // The user's own street, city or company ("Bahnhofstr" + "asse").
        if request.ownFacts.contains(where: { SuggestionGuard.words($0).contains(lower) }) { return true }
        let elsewhere = (request.prefix.dropLast(typedPartial.count) + "\n" + (request.context ?? "")).lowercased()
        return elsewhere.split { !PromptBuilder.isWordCharacter($0) }.contains { $0 == lower }
    }

    private enum WordJoin { case keep, join, drop }

    /// A chat model cannot tell a half-typed word from a finished one, so its reply may finish "invo" as " ice.".
    /// With the caret inside a word and a reply that starts a new word: when the typed letters and the reply's first
    /// letters make a known word ("birth" + "day"), they are joined; otherwise, when the typed word is no known word
    /// on its own ("deci" + " sion"), nothing is shown. Short function words ("for" + "getting") are never joined.
    private func chatWordJoin(_ suggestion: String, request: CompletionRequest) -> WordJoin {
        guard suggestion.first?.isWhitespace == true else { return .keep }
        let partial = Self.typedWord(before: request.prefix)
        guard partial.contains(where: \.isLetter) else { return .keep }
        let next = suggestion.drop(while: \.isWhitespace).prefix(while: PromptBuilder.isWordCharacter)
        guard next.contains(where: \.isLetter) else { return .keep }
        let isFunctionWord = SuggestionPolicy.shortFunctionWords.contains(partial.lowercased())
        let partialIsAWord = isKnownWord(partial, request: request, typedPartial: partial)
        // "num" + " Is correct" is no "numIs": a capital starts a new word.
        if !isFunctionWord, next.first?.isLowercase == true,
           isKnownWord(partial + next, request: request, typedPartial: partial) {
            // "may" + " be" could be "maybe" or "may be", "birth" + " day" "birthday" or "birth day": when both halves
            // are words on their own, either reading may be wrong, so nothing is shown rather than a guess.
            if partialIsAWord, isKnownWord(String(next), request: request, typedPartial: partial) { return .drop }
            return .join
        }
        if partialIsAWord { return .keep }
        // Dialect words are in no dictionary, and a capitalised word mid-sentence is most likely a name.
        if writesSwissGerman(request) || Self.isCapitalisedMidSentence(partial, prefix: request.prefix) { return .keep }
        return .drop
    }

    private static func isCapitalisedMidSentence(_ word: String, prefix: String) -> Bool {
        guard word.first?.isUppercase == true else { return false }
        let before = prefix.dropLast(word.count).reversed().drop { CaretPosition.isHorizontalSpace($0) }
        guard let mark = before.first, !mark.isNewline else { return false }
        return !CaretPosition.sentenceEnders.contains(mark)
    }

    func contextIfEnabled(for field: FieldSnapshot) async -> String? {
        var context: String?
        if preferences.readsScreen || preferences.useWebPageContext {
            context = await contextCache?.context(for: field)
        }
        // Keep copied text out of the field cache so changing the clipboard or switching it off takes effect immediately.
        guard !Task.isCancelled, let clipboard = preferences.clipboardContext,
              RequestGate.eligibility(of: field, preferences: preferences) == nil,
              let excerpt = await clipboard.excerpt(), preferences.clipboardContext === clipboard
        else { return context }
        return [excerpt, context].compactMap { $0 }.joined(separator: "\n")
    }

    /// Shows the first useful text, unless the field changed while the model was thinking.
    /// About me details are shown exactly as stored (never respelled), and a form field's only in that same field.
    func showCompletion(_ text: String, requestedFor field: FieldSnapshot, phrase: String? = nil,
                                aboutMe: AboutMeOffer? = nil) -> UUID? {
        let text = aboutMe == nil ? spelled(text) : text
        guard let current = readField(), current.pid == field.pid, current.caretRect != nil,
              TextRules.sameEnding(current.textBeforeCaret, field.textBeforeCaret),
              aboutMe?.formField == nil || CFEqual(current.element, field.element) else {
            logger.debug("Dropped a suggestion for text that has changed")
            note(.fieldChanged)
            return nil
        }
        useRejections(of: current)
        if rejections.verdict(on: text, after: current.textBeforeCaret) == .turnedDown {
            logger.debug("No suggestion: the user turned it down here")
            note(.turnedDown)
            return nil
        }
        endSession()
        let suggestion = Suggestion(kind: .completion, text: text)
        active = ActiveSuggestion(
            id: suggestion.id, kind: .completion, progress: SuggestionProgress(text: text), field: current,
            prefixTail: String(current.textBeforeCaret.suffix(TextRules.comparisonLength)),
            prefixIsWholeText: current.textBeforeCaret.count <= TextRules.comparisonLength,
            typoWord: nil, phrase: phrase, isShownRecorded: false, aboutMe: aboutMe
        )
        presenter.show(suggestion, for: current)
        watchField(current)
        stopwatch?.noteShown()
        note(.shown)
        return suggestion.id
    }

    /// True while `text` is only the start of a suggestion the user turned down in `field` at the caret: it waits for
    /// more of the stream before anything shows.
    private func startsATurnedDownOne(_ text: String, in field: FieldSnapshot) -> Bool {
        useRejections(of: field)
        return rejections.verdict(on: spelled(text), after: field.textBeforeCaret) == .startOfOne
    }

    private func extendActiveSuggestion(to text: String) {
        let text = spelled(text)
        guard var current = active else { return }
        let before = current.progress.remaining
        guard current.progress.extend(to: text) else { return }
        active = current
        let remaining = current.progress.remaining
        if remaining != before, !remaining.isEmpty {
            presenter.update(remainingText: String(remaining), for: current.field)
        }
    }

    /// Swiss spelling: no ß in any suggestion (ß is only German, so short German text the detector cannot call yet is covered too).
    func spelled(_ text: String) -> String { preferences.swissSpelling ? SwissSpelling.applied(to: text) : text }

    /// British spelling, only for what the model writes in English: a learned phrase is the user's own spelling.
    func british(_ text: String, request: CompletionRequest, bundleID: String) -> String {
        guard preferences.britishSpelling, !BritishSpelling.isCodeEditor(bundleID: bundleID),
              BritishSpelling.mayBeEnglish(request.language, prefix: request.prefix) else { return text }
        return BritishSpelling.applied(to: text, after: request.prefix, keeping: request.vocabulary)
    }
}
