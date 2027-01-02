import Foundation
import os

/// The numbered next words.
extension CompletionEngine {
    // MARK: Word choices

    /// Lists other next words once the user pauses at a suggestion from the model.
    func scheduleChoices() {
        choicesTask?.cancel()
        guard preferences.showWordChoices, choiceRequest != nil else { return }
        choicesTask = Task { [weak self] in await self?.runChoices() }
    }

    private func runChoices() async {
        guard await pause(timing.choicePause), let current = active, !current.isFieldStale, var request = choiceRequest,
              let backend = backend(), backend.isReady else { return }
        request.prefix = current.field.textBeforeCaret
        request.suffix = current.field.textAfterCaret
        var words: [String] = []
        do {
            for try await word in backend.wordChoices(request, minChance: 0) { words.append(word) }
        } catch {
            if !(error is CancellationError) { logger.error("Word choices failed: \(error.localizedDescription)") }
            return
        }
        guard !Task.isCancelled, active?.id == current.id else { return }
        let list = wordChoices(from: words, startingWith: String(WordChunker.nextChunk(of: current.progress.remaining)), request: request,
                               bundleID: current.field.appBundleID)
        guard list.count > 1, presenter.showChoices(list.map(\.label)) else { return }
        choices = list
        choicesShownAt = Date()
    }

    /// The chance that one of the listed words is right, for a list without a suggestion. With the plain Gemma 4 E2B the
    /// typed word was on 62 % of the lists at 0.5, and a list came up in 60 % of the places without a suggestion
    /// (0.4: 60 % and 81 %).
    private static let bareChoicesChance: Float = 0.5

    /// The model was not sure enough of one word to suggest it. When a few words cover most of what may come ("Wir treffen
    /// uns am"), a pause lists them. Not at a sentence start or mid-line, where they are guesses.
    func scheduleBareChoices(for field: FieldSnapshot, request: CompletionRequest) {
        useRejections(of: field)
        let position = CaretPosition.classify(prefix: request.prefix, suffix: request.suffix)
        guard preferences.showWordChoices, !declinesBareChoices, !position.midLine, position.kind != .sentenceStart else { return }
        choicesTask?.cancel()
        choicesTask = Task { [weak self] in await self?.runBareChoices(for: field, request: request) }
    }

    private func runBareChoices(for field: FieldSnapshot, request: CompletionRequest) async {
        guard await pause(timing.bareChoicePause), active == nil, let backend = backend(), backend.isReady else { return }
        var words: [String] = []
        do {
            for try await word in backend.wordChoices(request, minChance: Self.bareChoicesChance) { words.append(word) }
        } catch {
            if !(error is CancellationError) { logger.error("Word choices failed: \(error.localizedDescription)") }
            return
        }
        let list = wordChoices(from: words, startingWith: nil, request: request, bundleID: field.appBundleID)
        guard list.count > 1, !Task.isCancelled, active == nil, let current = readField(), current.pid == field.pid,
              CFEqual(current.element, field.element), TextRules.sameEnding(current.textBeforeCaret, field.textBeforeCaret),
              presenter.showChoices(list.map(\.label), for: current) else { return }
        choices = list
        choicesShownAt = Date()
        bareChoicesField = current
        watchField(current)
    }

    /// The suggestion's own next word if there is one, then the model's other words, without ones the user turned down here.
    private func wordChoices(from words: [String], startingWith first: String?, request: CompletionRequest,
                             bundleID: String) -> [WordChoice] {
        func choice(_ text: String) -> WordChoice {
            let start = text.first?.isWhitespace == true ? "" : Self.typedWord(before: request.prefix)
            return WordChoice(text: text, label: (start + text).trimmingCharacters(in: .whitespaces))
        }
        // A number that is suggested or half typed ("at 1", "10:") is likely typed: its digit must not take a row.
        if first?.first(where: { !$0.isWhitespace })?.isNumber == true
            || request.prefix.reversed().prefix(while: { !$0.isWhitespace }).contains(where: \.isNumber) { return [] }
        // "e-mail" and "email" are one word.
        func key(_ choice: WordChoice) -> String { SuggestionGuard.normalized(choice.label).filter(\.isLetter) }
        var list = first.map { [choice($0)] } ?? []
        for word in words where list.count < WordChoiceSearch.maxWords {
            guard let text = CompletionCleaner.clean(spelled(word), prefix: request.prefix, suffix: request.suffix)?.text,
                  finishesARealWord(text, request: request),
                  rejections.verdict(on: text, after: request.prefix) != .turnedDown else { continue }
            let next = choice(british(text, request: request, bundleID: bundleID))
            if !list.contains(where: { key($0) == key(next) }) {
                list.append(next)
            }
        }
        return list
    }

    /// Every key that changes what shows comes through here, so the field is never looked at while the user types.
    func dropChoices() {
        fieldWatch.stop()
        choicesTask?.cancel()
        choicesTask = nil
        guard !choices.isEmpty else { return }
        choices = []
        bareChoicesField = nil
        presenter.showChoices([])
    }

    /// The first choice is the suggestion's next word, so the rest of it stays. Another word takes the suggestion's
    /// place and is accepted whole, through the same path (undo, statistics, learning, the next request).
    func acceptChoice(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        if let field = bareChoicesField {
            active = ActiveSuggestion(
                id: UUID(), kind: .completion, progress: SuggestionProgress(text: choices[index].text), field: field,
                prefixTail: String(field.textBeforeCaret.suffix(TextRules.comparisonLength)),
                prefixIsWholeText: field.textBeforeCaret.count <= TextRules.comparisonLength, typoWord: nil, isShownRecorded: false
            )
            return accept(.word)
        }
        guard let current = active else { return }
        if index > 0 {
            let consumed = String(current.progress.consumed)
            var progress = SuggestionProgress(text: consumed + choices[index].text)
            _ = progress.consumeTyped(consumed)
            active = ActiveSuggestion(
                id: UUID(), kind: .completion, progress: progress, field: current.field, prefixTail: current.prefixTail,
                prefixIsWholeText: current.prefixIsWholeText, typoWord: nil, isShownRecorded: true
            )
        }
        accept(.word)
    }
}
