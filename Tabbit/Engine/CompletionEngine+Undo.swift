import AppKit
import os

/// Taking back what was accepted.
extension CompletionEngine {
    // MARK: Undo

    /// Takes back the newest accept: deletes what it inserted (or puts the misspelled word back). A completion is not
    /// shown again, and stays turned down at that spot: the user said no, and a Tab right after should do what Tab
    /// does. A typo fix or a text shortcut shows again, so the accept key can still take it.
    /// Runs inside the event tap: only bookkeeping here, the field is touched afterwards.
    func undoLastAccept() {
        guard let entry = undoHistory.takeLast(at: Date()) else { return }
        onUndo?()
        cancelPendingWork()

        // The live suggestion if it is still the one the accept came from (keeps text streamed since).
        var suggestion = active.flatMap { $0.id == entry.sessionID ? $0 : nil } ?? entry.snapshot
        endSession(declined: false)
        if entry.edit.isShortcut {
            // The expansion was never followed as a sentence; the trigger coming back is not one either.
            sentenceTracker.abandon()
        } else {
            applySentenceEdit(removing: entry.edit.inserted.count, with: entry.edit.restored,
                              takingBack: entry.snapshot.queuedSentences)
        }
        let tails = Self.undoTails(for: entry.edit, suggestion: suggestion)
        if case .completion(let chunk) = entry.edit {
            if suggestion.progress.giveBack(chunk) {
                // Undo means no: what the accept took is not offered here again.
                turnDown(String(suggestion.progress.remaining), after: suggestion.prefixTail + suggestion.progress.consumed,
                         prefixIsWholeText: suggestion.prefixIsWholeText, in: suggestion.field)
            } else {
                logger.error("The undone text is not part of the suggestion")
            }
        }

        let generation = undoGeneration
        let previous = undoTask
        undoTask = Task { [weak self] in
            await previous?.value
            await self?.performUndo(entry.edit, restoring: suggestion, tails: tails, generation: generation)
        }
    }

    /// What the field ends with before and after undoing `edit`, given the suggestion right after the accept.
    private static func undoTails(for edit: AcceptedEdit, suggestion: ActiveSuggestion) -> (before: String, after: String) {
        switch edit {
        case .completion:
            let before = suggestion.prefixTail + suggestion.progress.consumed
            return (before, String(before.dropLast(edit.inserted.count)))
        case .typo(let fix):
            let after = suggestion.prefixTail
            return (String(after.dropLast(fix.original.count)) + fix.corrected, after)
        case .shortcut(let expansion):
            // Expansions can be long: compare only the end of the field, like every other check.
            let after = suggestion.prefixTail
            let before = String(after.dropLast(expansion.trigger.count)) + expansion.text
            return (String(before.suffix(TextRules.comparisonLength)), String(after.suffix(TextRules.comparisonLength)))
        }
    }

    private func performUndo(_ edit: AcceptedEdit, restoring suggestion: ActiveSuggestion,
                             tails: (before: String, after: String), generation: Int) async {
        let pid = suggestion.field.pid
        guard let field = await undoSnapshot(pid: pid, endingWith: tails.before, generation: generation) else {
            logger.debug("Undo skipped: the field no longer ends with the accepted text")
            if generation == undoGeneration { forgetUndo() }
            return
        }
        guard inserter.deleteBackward(edit.inserted.count, in: field),
              edit.restored.isEmpty || inserter.insert(edit.restored, into: field) else {
            logger.error("Could not undo an accept")
            if generation == undoGeneration { forgetUndo() }
            return
        }
        recordUndone(edit, suggestion: suggestion, app: field.appName)
        // A form field's detail or the sign-off name taken back: the field stays as the user left it, and is left alone
        // from now on.
        if let kind = suggestion.aboutMe?.declinedKind {
            declineAboutMe(kind, in: field)
            return
        }
        // A completion taken back stays gone (`undoLastAccept` turned it down).
        guard suggestion.replacesTypedText else { return }

        let staleTail = tails.before == tails.after ? nil : tails.before
        guard let updated = await undoSnapshot(pid: pid, endingWith: tails.after, unlike: staleTail, generation: generation),
              generation == undoGeneration else {
            logger.debug("Undo done, but the field did not catch up to show the suggestion again")
            return
        }
        var restored = suggestion
        restored.field = updated
        restored.isFieldStale = false
        restored.isShownRecorded = true
        let text = restored.progress.text
        guard !text.isEmpty else { return }
        active = restored
        presenter.show(Suggestion(id: restored.id, kind: restored.kind, text: text), for: updated)
        watchField(updated)
    }

    /// Reads the field until it ends with `tail` (and, when given, no longer with `staleTail`).
    /// Nil when it never does, the app changed, the field is secure or the undo was forgotten meanwhile.
    private func undoSnapshot(pid: pid_t, endingWith tail: String, unlike staleTail: String? = nil,
                              generation: Int) async -> FieldSnapshot? {
        for attempt in 0...timing.resyncAttempts {
            guard generation == undoGeneration, !Task.isCancelled else { return nil }
            if let field = focus.snapshot(), field.pid == pid, !field.isSecure,
               TextRules.text(field.textBeforeCaret, endsWith: tail),
               staleTail.map({ !TextRules.text(field.textBeforeCaret, endsWith: $0) }) ?? true {
                return field
            }
            if attempt < timing.resyncAttempts {
                guard await pause(timing.resync) else { return nil }
            }
        }
        return nil
    }

    private func recordUndone(_ edit: AcceptedEdit, suggestion: ActiveSuggestion, app: String) {
        let undoStats = stats as? StatsUndoRecording
        switch edit {
        case .completion:
            undoStats?.recordAcceptUndone(words: edit.wordCount, keystrokesSaved: edit.keystrokesSaved, app: app)
            // The phrase came up where the user did not want it: stop offering it for the rest of the session.
            if let phrase = suggestion.phrase { phrases.suppress(phrase) }
        case .typo:
            undoStats?.recordTypoUndone(app: app)
            // The user meant the word as typed: it may be a name worth learning after all.
            if let word = suggestion.typoWord { vocabulary.unsuppress(word) }
        case .shortcut:
            undoStats?.recordAcceptUndone(words: edit.wordCount, keystrokesSaved: edit.keystrokesSaved, app: app)
        }
    }

    /// Makes the last accept final: the undo key goes back to its normal meaning.
    func forgetUndo() {
        undoHistory.clear()
        undoGeneration &+= 1
    }
}
