import ApplicationServices
import os

/// Details from Settings › About me.
extension CompletionEngine {
    // MARK: About me

    /// What the focused field asks for. `.unknown` while About me is switched off (and then nothing else is read).
    func aboutMePurpose(of field: FieldSnapshot, facts: AboutMeFacts) -> FieldPurpose {
        aboutMePurpose(of: field.element, hints: field.hints,
                       allowsBareName: FieldKindClassifier.allowsBareName(browserHost: field.browserHost), facts: facts)
    }

    /// The field's visible label is read (once per field, the reader keeps it) whenever there may be something to
    /// offer, and classified together with the other hints: a placeholder may only say "Name" or an id "email" where
    /// the label says "Recipient's name". Not read when the hints already rule the field out or nothing could be shown.
    func aboutMePurpose(of element: AXUIElement, hints: FieldHints, allowsBareName: Bool,
                                facts: AboutMeFacts) -> FieldPurpose {
        guard preferences.aboutMeEnabled else { return .unknown }
        let purpose = FieldKindClassifier.classify(hints, allowsBareName: allowsBareName)
        switch purpose {
        case .notMine:
            return purpose
        case .asks(let kind) where facts.value(for: kind) == nil:
            // Nothing to offer, and the model stays out of the field either way.
            return purpose
        case .unknown where !facts.hasAny || hints.isTextArea:
            return purpose
        default:
            break
        }
        guard let label = focus.fieldLabel(of: element) else { return purpose }
        var labelled = hints
        labelled.label = label
        return FieldKindClassifier.classify(labelled, allowsBareName: allowsBareName)
    }

    /// The detail a form field asks for: all of it in an empty field, the rest when the field holds its start.
    /// Through the same path as a model's suggestion, so the accept keys, undo and statistics treat it the same.
    func showAboutMeField(_ kind: FieldKind, facts: AboutMeFacts, in field: FieldSnapshot) {
        // A field whose text the app does not give may well hold some: it is not known to be empty.
        guard field.isTextReadable, !isAboutMeDeclined(kind, in: field), let value = facts.value(for: kind),
              let rest = AboutMeFill.rest(of: value, before: field.textBeforeCaret, after: field.textAfterCaret),
              let cleaned = CompletionCleaner.clean(rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(1, WordChunker.wordCount(rest))) else { return }
        let offer = AboutMeOffer(formField: kind, shownInEmptyFieldAt: field.textBeforeCaret.isEmpty ? Date() : nil)
        guard showCompletion(cleaned.text, requestedFor: field, aboutMe: offer) != nil else { return }
        // Nothing streams after this, so it counts as shown right away.
        recordShownIfNeeded()
    }

    /// In free text: the detail after a cue ("my email is"), or the rest of the email, website or phone number being
    /// typed. False when nothing fits.
    func showAboutMeText(in field: FieldSnapshot, facts: AboutMeFacts) -> Bool {
        guard facts.hasAny else { return false }
        let spellChecker = typoDetector.spellChecker
        guard let match = AboutMeMatcher.match(prefix: field.textBeforeCaret, facts: facts,
                                               isKnownWord: { spellChecker.isKnownWord($0, language: nil) }),
              let cleaned = CompletionCleaner.clean(match.rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(1, WordChunker.wordCount(match.rest))),
              showCompletion(cleaned.text, requestedFor: field, aboutMe: AboutMeOffer(formField: nil, shownInEmptyFieldAt: nil)) != nil
        else { return false }
        recordShownIfNeeded()
        return true
    }

    /// In mail, on the line after a sign-off ("Best regards,", "Liebe Grüsse"): the writer's name, or the rest of it
    /// once its start is typed. Not again in a field where the user turned it down. False when nothing fits.
    func showSignOffName(in field: FieldSnapshot, facts: AboutMeFacts) -> Bool {
        guard AppCatalog.isMail(bundleID: field.appBundleID, host: field.browserHost),
              let name = facts.value(for: .fullName), !isAboutMeDeclined(.fullName, in: field),
              let rest = SignOffName.rest(of: name, prefix: field.textBeforeCaret, suffix: field.textAfterCaret),
              let cleaned = CompletionCleaner.clean(rest, prefix: field.textBeforeCaret, suffix: field.textAfterCaret,
                                                    maxWords: max(1, WordChunker.wordCount(rest))),
              showCompletion(cleaned.text, requestedFor: field,
                             aboutMe: AboutMeOffer(formField: nil, shownInEmptyFieldAt: nil, isSignOff: true)) != nil
        else { return false }
        recordShownIfNeeded()
        return true
    }

    /// A left click may have put the caret in an empty form field: offer its detail without waiting for a key.
    /// Costs nothing (no Accessibility read at all) while About me is off or has nothing to offer, and one batched
    /// read (`FocusReading.glance()`) for a click into text or into a field that asks for nothing.
    func fieldMayHaveFocused() {
        guard preferences.isActive, AboutMeFacts(preferences: preferences).hasAny else { return }
        cancelPendingWork()
        expectedTail = nil
        expectsLineBreak = false
        let generation = generation
        requestTask = Task { [weak self] in await self?.runFocusRequest(generation: generation) }
    }

    /// The click's request: only an empty form field gets an offer. A click into text is for editing it. No word
    /// counts, no sentences, no model.
    private func runFocusRequest(generation: Int) async {
        guard await pause(timing.focusSettle), isCurrent(generation) else { return }
        if let app = focus.frontmostApp(), app.bundleID == Brand.bundleID || preferences.isBlocked(bundleID: app.bundleID) {
            return
        }
        let facts = AboutMeFacts(preferences: preferences)
        // A quick look first (no text, no caret): most clicks land in text, or in a field that asks for nothing. The
        // page is not known yet, so a lone "Name" passes here and is decided on the full read below.
        guard let glance = focus.glance(), !glance.isSecure, glance.characterCount.map({ $0 == 0 }) ?? true,
              case .asks(let glimpsed) = aboutMePurpose(of: glance.element, hints: glance.hints, allowsBareName: true,
                                                        facts: facts),
              facts.value(for: glimpsed) != nil else { return }
        guard let field = focus.snapshot(), RequestGate.eligibility(of: field, preferences: preferences) == nil,
              RequestGate.caretRejection(for: field) == nil,
              field.textBeforeCaret.isEmpty, field.textAfterCaret.isEmpty,
              case .asks(let kind) = aboutMePurpose(of: field, facts: facts) else { return }
        showAboutMeField(kind, facts: facts, in: field)
    }

    func declineAboutMe(_ kind: FieldKind, in field: FieldSnapshot) {
        guard !isAboutMeDeclined(kind, in: field) else { return }
        declinedAboutMe.append((field.element, kind))
        if declinedAboutMe.count > Self.maximumDeclinedAboutMe {
            declinedAboutMe.removeFirst(declinedAboutMe.count - Self.maximumDeclinedAboutMe)
        }
    }

    private func isAboutMeDeclined(_ kind: FieldKind, in field: FieldSnapshot) -> Bool {
        declinedAboutMe.contains { $0.kind == kind && CFEqual($0.element, field.element) }
    }
}
