import Foundation

/// Pure helpers behind the learned words and phrases on the General page, kept out of the views so they can be
/// tested. The adding itself (which list, duplicates, the length limit) is `PhraseStore.add`; this decides what
/// the page says about it.
enum LearnedTextEditing {
    /// The line under the "Add a word or phrase" field.
    struct Feedback: Equatable {
        var text: String
        var isError: Bool
    }

    /// The draft is worth sending: at least one letter or digit, so "..." or "- -" never turns Add on.
    static func canAdd(_ draft: String) -> Bool {
        draft.contains { $0.isLetter || $0.isNumber }
    }

    /// The draft is over the limit once its spaces are tidied, so the page can say so before Add is pressed.
    /// Counted the way `PhraseStore.add` counts, so the warning and the outcome never disagree.
    static func isTooLong(_ draft: String) -> Bool {
        PhraseRules.collapsingWhitespace(draft).count > PhraseRules.maximumLength
    }

    static var tooLongMessage: String { tr("Keep it to \(PhraseRules.maximumLength) characters or fewer.") }

    /// What to tell the user after `PhraseStore.add`. Says where the text went, because one word and several
    /// words end up in different lists. Nothing for empty text: the Add button is off then anyway.
    static func feedback(for outcome: PhraseStore.AddOutcome) -> Feedback? {
        switch outcome {
        case .addedWord(let word):
            return Feedback(text: tr("Added “\(word)” to your words."), isError: false)
        case .addedPhrase(let phrase):
            return Feedback(text: tr("Added “\(phrase)” to your phrases."), isError: false)
        case .alreadyAdded:
            return Feedback(text: tr("That one is already on your list."), isError: false)
        case .tooLong:
            return Feedback(text: tooLongMessage, isError: true)
        case .empty:
            return nil
        }
    }

    /// Newest first, so a phrase just added or learned is at the top of a list that can hold 200.
    static func newestFirst(_ phrases: [String]) -> [String] {
        phrases.reversed()
    }

    /// "1 word", "12 words", "1 phrase", "3 phrases".
    static func count(_ count: Int, _ singular: String, _ plural: String) -> String {
        StatsFormat.count(count, singular, plural)
    }
}
