import Foundation

/// Suggestions that need no model: learned phrases, emoji, sums, typo fixes and text shortcuts.
extension CompletionEngine {
    /// The rest of the learned phrase the user is typing, through the same path as a model's suggestion (so the
    /// accept keys, undo and statistics treat it the same). False when no phrase fits.
    func showPhrase(for field: FieldSnapshot) -> Bool {
        guard let match = phrases.continuation(forPrefix: field.textBeforeCaret),
              let cleaned = CompletionCleaner.clean(match.rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(maxSuggestionWords, Self.minimumPhraseWords)),
              showCompletion(cleaned.text, requestedFor: field, phrase: match.phrase) != nil else { return false }
        // Nothing streams after this, so it counts as shown right away.
        recordShownIfNeeded()
        return true
    }

    /// An emoji after a finished sentence, through the same path as a model's suggestion. False when none fits.
    func showEmoji(for field: FieldSnapshot) -> Bool {
        guard preferences.suggestEmoji,
              let emoji = EmojiSuggester.suggestion(
                  prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                  style: preferences.writingStyle(forBundleID: field.appBundleID, host: field.browserHost)),
              showCompletion(emoji, requestedFor: field) != nil else { return false }
        recordShownIfNeeded()
        return true
    }

    /// The answer to a calculation that ends in "=", through the same path as a model's suggestion. False when there is none.
    func showQuickMath(for field: FieldSnapshot) -> Bool {
        guard preferences.quickMath, RequestGate.caretRejection(for: field) == nil,
              let answer = QuickMath.suggestion(prefix: field.textBeforeCaret, suffix: field.textAfterCaret) else { return false }
        // Turned down right after the "=": a space does not bring it back.
        useRejections(of: field)
        guard field.textBeforeCaret.last != " "
                || rejections.verdict(on: answer, after: String(field.textBeforeCaret.dropLast())) != .turnedDown,
              showCompletion(answer, requestedFor: field) != nil else { return false }
        recordShownIfNeeded()
        return true
    }

    var maxSuggestionWords: Int { preferences.effectiveSuggestionLength }
    /// A learned phrase is the writer's own text, not a guess: it may run longer than a model suggestion.
    static let minimumPhraseWords = 6

    func typo(in field: FieldSnapshot) -> TypoMatch? {
        guard preferences.fixTypos else { return nil }
        let language = languageDetector.language(for: field)
        return typoDetector.fix(prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                vocabulary: vocabulary.words + phrases.terms, declined: declinedTypos,
                                language: language, isLanguageSure: languageDetector.isSure,
                                swissSpelling: preferences.swissSpelling,
                                britishSpelling: preferences.britishSpelling && !BritishSpelling.isCodeEditor(bundleID: field.appBundleID)
                                    && BritishSpelling.mayBeEnglish(language, prefix: field.textBeforeCaret))
    }

    func showTypo(_ match: TypoMatch, in field: FieldSnapshot) {
        let suggestion = Suggestion(kind: .typo(match.fix), text: match.fix.corrected)
        active = ActiveSuggestion(
            id: suggestion.id, kind: suggestion.kind, progress: SuggestionProgress(text: match.fix.corrected), field: field,
            prefixTail: String(field.textBeforeCaret.suffix(TextRules.comparisonLength)),
            typoWord: match.word, isShownRecorded: true
        )
        presenter.show(suggestion, for: field)
        watchField(field)
        stopwatch?.noteShown()
        note(.shown)
        stats.recordTypoOffered(app: field.appName)
        vocabulary.noteLikelyTypo(match.word)
    }

    // MARK: Text shortcuts

    /// Offers the expansion of the shortcut whose trigger the user just typed, through the same path as a typo fix
    /// (the accept keys swap the trigger for the whole text, the undo key brings the trigger back). Runs after the
    /// eligibility checks, so never in secure fields or blocked apps and sites. False when no trigger was typed.
    func showShortcut(for field: FieldSnapshot) -> Bool {
        let shortcuts = preferences.textShortcuts
        guard !shortcuts.isEmpty,
              let shortcut = TextShortcutMatcher.match(prefix: field.textBeforeCaret, shortcuts: shortcuts) else { return false }
        let expansion = ShortcutExpansion(trigger: String(field.textBeforeCaret.suffix(shortcut.trigger.count)),
                                          text: TextShortcutExpander.expand(shortcut.expansion))
        guard !expansion.text.isEmpty else { return false }
        let suggestion = Suggestion(kind: .shortcut(expansion), text: expansion.text)
        active = ActiveSuggestion(
            id: suggestion.id, kind: suggestion.kind, progress: SuggestionProgress(text: expansion.text), field: field,
            prefixTail: String(field.textBeforeCaret.suffix(TextRules.comparisonLength)),
            typoWord: nil, isShownRecorded: true
        )
        presenter.show(suggestion, for: field)
        watchField(field)
        stopwatch?.noteShown()
        note(.shown)
        stats.recordSuggestionShown(words: WordChunker.wordCount(expansion.text), app: field.appName)
        return true
    }

    /// Deletes the typed trigger and inserts the expansion. Text with line breaks is pasted (see
    /// `InsertionMethodMemory`), so a Return in it never sends a chat message.
    /// The model is not asked right after: an expansion (an address, bank details) is often the end of what the
    /// user writes, so the next suggestion waits for the next key they type.
    func applyShortcut(_ expansion: ShortcutExpansion, in field: FieldSnapshot) {
        guard inserter.deleteBackward(expansion.trigger.count, in: field) else {
            logger.error("Could not expand a text shortcut")
            forgetUndo()
            return
        }
        guard inserter.insert(expansion.text, into: field) else {
            logger.error("Could not expand a text shortcut; putting the trigger back")
            inserter.insert(expansion.trigger, into: field)
            forgetUndo()
            return
        }
        let edit = AcceptedEdit.shortcut(expansion)
        stats.recordAccepted(words: edit.wordCount, keystrokesSaved: edit.keystrokesSaved, app: field.appName)
        expectedTail = nil
    }
}
