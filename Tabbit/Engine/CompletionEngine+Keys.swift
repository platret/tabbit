import AppKit
import os

/// What each key press does. Runs inside the event tap, so nothing here may be slow.
extension CompletionEngine {
    // MARK: Keys (inside the event tap)

    func handle(_ key: KeyStroke) -> KeyDecision {
        // Any key is typing, also one that brings no request (typing through a suggestion): context waits for a pause.
        contextCache?.noteTyping()
        if key.isRepeat, key.keyCode == choiceKeyCode { return .swallow }
        choiceKeyCode = nil
        // Holding a letter opens the accents of macOS, which are picked with a number.
        let mayPickAccent = isLetterHeld
        isLetterHeld = key.isRepeat && key.characters?.allSatisfy(\.isLetter) == true
        let isUndoKey = KeyClassifier.matches(key, preferences.undoKey)
        let intent = KeyClassifier.intent(of: key, acceptWord: preferences.acceptWordKey, acceptAll: preferences.acceptAllKey,
                                          arrowAccepts: preferences.acceptWithArrowKeys && !isUndoKey)
        let undoRequested = isUndoKey && undoHistory.canUndo(at: Date())
        var showing = shownSuggestion
        // Tabbing through a form: a Tab right after an offer appeared in an empty field still moves on.
        if intent == .acceptWord, key.keyCode == KeyClassifier.tabKeyCode,
           let shownAt = active?.aboutMe?.shownInEmptyFieldAt, Date().timeIntervalSince(shownAt) < timing.focusTabGrace {
            showing = nil
        }
        let numbersType = mayPickAccent || Date().timeIntervalSince(choicesShownAt) < timing.choiceNumberGrace
        let plainChoice = numbersType ? nil : KeyClassifier.plainChoiceIndex(of: key)
        var plan = KeyPolicy.plan(for: intent, showing: showing, undoRequested: undoRequested, plainChoice: plainChoice)
        if bareChoicesField != nil {
            let index: Int? = switch intent {
            case .choice(let index): index
            case .text: plainChoice
            default: nil
            }
            if let index, choices.indices.contains(index), presenter.areChoicesVisible { plan = .acceptChoice(index) }
            if intent == .escape { declinesBareChoices = true }
        }
        expectsLineBreak = plan == .restart && intent == .other && KeyClassifier.endsLine(key)
        followRun(key, intent: intent, plan: plan)
        trackTyping(key, intent: intent, plan: plan)
        trackSentences(key, intent: intent, plan: plan)
        settleTypeOver(after: intent)

        switch plan {
        case .acceptNextWord, .acceptSentence, .acceptAll, .acceptChoice, .undo:
            break
        case .advance, .dismiss, .restart:
            // Anything else the user does makes the last accept final.
            forgetUndo()
        }

        switch plan {
        case .acceptNextWord:
            accept(.word)
        case .acceptSentence:
            accept(.sentence)
        case .acceptAll:
            accept(.all)
        case .acceptChoice(let index):
            choiceKeyCode = key.keyCode
            acceptChoice(index)
        case .advance(let typed):
            advance(by: typed)
        case .dismiss:
            if intent == .escape, showing != nil, let active {
                // Esc on a form field's About me offer or on the sign-off name: that field is left alone for the rest
                // of the session.
                if let kind = active.aboutMe?.declinedKind { declineAboutMe(kind, in: active.field) }
                if let word = active.typoWord {
                    declinedTypos.insert(word.lowercased())
                    vocabulary.unsuppress(word)
                }
                // Esc on a completion: it does not come back here.
                if !active.replacesTypedText {
                    turnDown(String(active.progress.remaining), after: active.prefixTail + active.progress.consumed,
                             prefixIsWholeText: active.prefixIsWholeText, in: active.field)
                }
            }
            dismissSuggestion()
            // No request follows to show the field is still eligible, and the next one may read another field
            // (⌘L, ⌃Tab, a message sent with ⌘Return): what was typed so far is not counted.
            dropPendingText()
        case .restart:
            if intent.typedText != nil, showing != nil, let active, !active.replacesTypedText {
                pendingTypeOver = TypeOver(field: active.field, text: String(active.progress.remaining),
                                           prefix: active.prefixTail + active.progress.consumed,
                                           prefixIsWholeText: active.prefixIsWholeText)
            }
            dismissSuggestion()
            expectedTail = intent.typedText
            scheduleRequest(movingFocus: key.keyCode == KeyClassifier.tabKeyCode)
        case .undo:
            undoLastAccept()
        }
        return plan.decision
    }

    private var shownSuggestion: ShownSuggestion? {
        guard let active, presenter.isVisible else { return nil }
        return ShownSuggestion(remaining: active.progress.remaining, isTypo: active.replacesTypedText,
                               isAtLineEnd: !active.isFieldStale && active.field.isKnownToBeAtLineEnd,
                               choiceCount: presenter.areChoicesVisible ? choices.count : 0)
    }

    /// What an accept puts in joins the run where it is inserted.
    private func followRun(_ key: KeyStroke, intent: KeyIntent, plan: KeyPlan) {
        switch (intent, plan) {
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .acceptChoice), (.escape, .dismiss):
            break
        case (.text(let typed), .advance), (.text(let typed), .restart):
            typedRun.type(typed)
        case (.deleteBackward, .restart) where !KeyClassifier.deletesMoreThanOneCharacter(key):
            typedRun.deleteBackward()
        default:
            typedRun.reset()
        }
    }

    private func trackTyping(_ key: KeyStroke, intent: KeyIntent, plan: KeyPlan) {
        switch (intent, plan) {
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .acceptChoice), (_, .undo):
            wordTracker.reset()
        case (.text(let text), _):
            pendingTypedWords += wordTracker.type(text)
            if pendingTypedWords.count > Self.maximumPendingWords {
                pendingTypedWords.removeFirst(pendingTypedWords.count - Self.maximumPendingWords)
            }
        case (.deleteBackward, _) where KeyClassifier.deletesMoreThanOneCharacter(key):
            wordTracker.reset()
        case (.deleteBackward, _):
            wordTracker.deleteBackward()
        case (.escape, _):
            break
        default:
            wordTracker.reset()
        }
    }

    /// Follows the sentence being written. Accepts and undos are followed where they change the text
    /// (`accept`, `undoLastAccept`), so a sentence finished with Tabbit's help still counts.
    private func trackSentences(_ key: KeyStroke, intent: KeyIntent, plan: KeyPlan) {
        switch (intent, plan) {
        case (_, .acceptNextWord), (_, .acceptSentence), (_, .acceptAll), (_, .acceptChoice), (_, .undo):
            break
        case (.text(let text), _):
            queueSentences(sentenceTracker.type(text))
        case (.deleteBackward, _) where !KeyClassifier.deletesMoreThanOneCharacter(key):
            sentenceTracker.deleteBackward()
        case (.escape, _):
            break
        case _ where KeyClassifier.endsLine(key) && plan != .dismiss:
            if let line = sentenceTracker.finishLine() { queueSentences([line]) }
        default:
            // Arrows, paste, ⌥Delete and shortcuts (⌘Return too: no request follows to check the field it sent from):
            // the text around the caret is no longer what was typed.
            sentenceTracker.abandon()
        }
    }

    /// Follows a typo fix or an undo. When it reached back into a sentence that is still waiting to be learned
    /// from, that sentence is replaced by the one the edit leaves behind. An undo also passes the sentences the
    /// accept it takes back had queued (`takingBack`); they are dropped whether or not the tracker could follow.
    /// Returns the sentences the edit finished.
    @discardableResult
    func applySentenceEdit(removing count: Int, with text: String, takingBack queued: [String] = []) -> [String] {
        let edit = sentenceTracker.replaceEnd(removing: count, with: text)
        var takenBack = queued
        if let reopened = edit.reopened, !takenBack.contains(reopened) { takenBack.append(reopened) }
        for sentence in takenBack {
            if let index = pendingSentences.lastIndex(of: sentence) { pendingSentences.remove(at: index) }
        }
        queueSentences(edit.finished)
        return edit.finished
    }

    private func queueSentences(_ sentences: [String]) {
        guard !sentences.isEmpty else { return }
        pendingSentences += sentences
        if pendingSentences.count > Self.maximumPendingSentences {
            pendingSentences.removeFirst(pendingSentences.count - Self.maximumPendingSentences)
        }
    }

    private func advance(by typed: String) {
        dropChoices()
        guard active?.progress.consumeTyped(typed) == true, let active else { return }
        if active.progress.remaining.isEmpty {
            endSession()
            expectedTail = typed
            scheduleChainedRequest(after: active)
        } else if answersSlowly {
            // The text cannot follow the caret without a read for every key. It goes, rather than stay at the old place,
            // and a new request brings one back once the user stops.
            endSession()
            expectedTail = typed
            scheduleRequest()
        } else {
            self.active?.isFieldStale = true
            scheduleRefresh(checksTypos: true)
        }
    }

    /// How much of a completion one accept takes: a word (Tab, ⌥→), up to the sentence end (→) or all of it (`).
    enum AcceptAmount { case word, sentence, all }

    func accept(_ amount: AcceptAmount) {
        guard let current = active else { return }
        dropChoices()
        let field = current.field
        switch current.kind {
        case .typo(let fix):
            let word = current.typoWord
            var accepted = current
            accepted.queuedSentences = applySentenceEdit(removing: fix.original.count, with: fix.corrected)
            undoHistory.record(.typo(fix), snapshot: accepted, sessionID: current.id, at: Date())
            onAccepted?()
            cancelPendingWork()
            endSession(declined: false)
            DispatchQueue.main.async { [weak self] in
                self?.applyTypoFix(fix, word: word, in: field)
            }
        case .shortcut(let expansion):
            // The expansion is the user's own saved text, not something they wrote here: never learned from.
            sentenceTracker.abandon()
            undoHistory.record(.shortcut(expansion), snapshot: current, sessionID: current.id, at: Date())
            onAccepted?()
            cancelPendingWork()
            endSession(declined: false)
            DispatchQueue.main.async { [weak self] in
                self?.applyShortcut(expansion, in: field)
            }
        case .completion:
            var progress = current.progress
            var chunk: String
            switch amount {
            case .word: chunk = progress.takeNextChunk()
            case .all: chunk = progress.takeRest()
            // An About me detail is one fact: → never cuts it at an abbreviation's full stop ("Bahnhofstr. 12").
            case .sentence: chunk = current.aboutMe != nil ? progress.takeRest() : progress.takeThroughSentenceEnd()
            }
            guard !chunk.isEmpty else { return }
            if progress.remaining.isEmpty, TextRules.needsSpace(between: chunk, and: field.textAfterCaret) {
                progress.appendTakenSpace()
                chunk += " "
            }
            var accepted = current
            accepted.progress = progress
            if current.aboutMe != nil {
                // The user's own saved detail, like a text shortcut: the sentence around it is never learned.
                sentenceTracker.abandon()
            } else {
                accepted.queuedSentences = sentenceTracker.type(chunk)
            }
            undoHistory.record(.completion(chunk), snapshot: accepted, sessionID: current.id, at: Date())
            queueSentences(accepted.queuedSentences)
            onAccepted?()
            active?.progress = progress
            DispatchQueue.main.async { [weak self] in
                self?.insertAccepted(chunk, into: field, suggestionID: current.id)
            }
        }
    }

    func caretMayHaveMoved() {
        focus.forgetCaretEstimate()
        dismissSuggestion()
        pendingTypeOver = nil
        typedRun.reset()
        lastReadTime = 0
        slowReads = 0
        wordTracker.reset()
        pendingTypedWords.removeAll()
        sentenceTracker.reset()
        pendingSentences.removeAll()
        expectedTail = nil
        expectsLineBreak = false
        languageDetector.forget()
        // Another app came to the front: what was turned down in the field left behind is forgotten.
        if let known = rejectionsField, focus.frontmostApp()?.bundleID != known.bundleID { forgetTurnedDown() }
    }

    // MARK: Accepting

    private func insertAccepted(_ chunk: String, into field: FieldSnapshot, suggestionID: UUID) {
        guard inserter.insert(chunk, into: field) else {
            logger.error("Could not insert the accepted text")
            typedRun.reset()
            sentenceTracker.abandon()
            forgetUndo()
            if active?.id == suggestionID { endSession() }
            return
        }
        stats.recordAccepted(words: WordChunker.wordCount(chunk), keystrokesSaved: max(0, chunk.count - 1), app: field.appName)

        typedRun.type(chunk)
        guard let active, active.id == suggestionID else { return }
        if active.progress.remaining.isEmpty {
            endSession()
            expectedTail = chunk
            scheduleChainedRequest(after: active)
        } else {
            scheduleRefresh()
        }
    }

    private func applyTypoFix(_ fix: TypoFix, word: String?, in field: FieldSnapshot) {
        guard inserter.deleteBackward(fix.original.count, in: field),
              inserter.insert(fix.corrected, into: field) else {
            logger.error("Could not apply a typo fix")
            sentenceTracker.abandon()
            forgetUndo()
            return
        }
        stats.recordTypoAccepted(app: field.appName)
        if let word { vocabulary.suppress(word) }
        typedRun.reset()
        typedRun.type(fix.corrected)
        expectedTail = fix.corrected
        scheduleRequest()
    }
}
