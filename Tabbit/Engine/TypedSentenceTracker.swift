import Foundation

/// Follows keystrokes (and the text the user accepts) to notice when they finish a sentence or a line.
/// Feeds phrase learning. Holds at most the sentence being written and the one just finished, in memory.
///
/// Keystrokes rather than the field's text: reading the field would also pick up pasted and older text, and
/// would see the same sentence again on every request.
struct TypedSentenceTracker {
    /// Longer than any phrase worth learning; a sentence that grows past this is dropped.
    static let maximumLength = 120

    /// What a `replaceEnd(removing:with:)` did to the sentences already handed out.
    struct Edit: Equatable {
        /// A sentence handed out earlier that the edit reached back into, e.g. "Talk to you tomorow." when the
        /// fix for "tomorow. " lands right after its full stop. The caller should take it back if it can.
        var reopened: String?
        /// Sentences the replacement text finished (the corrected one, in that example).
        var finished: [String] = []
    }

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "\u{2026}"]
    /// Marks that may close a sentence after its full stop: `He said "yes." ` still ends there.
    private static let closingMarks: Set<Character> = ["\"", "'", ")", "]", "\u{201D}", "\u{2019}", "\u{00BB}"]

    private var current = ""
    /// The start of the sentence in progress is unknown (the caret moved, the text got too long, the user deleted
    /// back into an earlier sentence): ignore everything up to the next sentence end.
    private var isDiscarding = false
    /// The sentence finished last, as typed, plus the whitespace that finished it. Kept until the next sentence
    /// ends or the text is lost, so a typo fix or an undo that reaches back across the full stop can reopen it
    /// instead of losing track of the rest of the line.
    private var lastFinished: (raw: String, sentence: String)?

    /// Returns the sentences that `text` finished: a `.`, `!`, `?` or `…` followed by whitespace, or a line break.
    mutating func type(_ text: String) -> [String] {
        var finished: [String] = []
        for character in text {
            if character.isNewline || (character.isWhitespace && endsSentence) {
                if let sentence = finish(by: character) { finished.append(sentence) }
            } else {
                current.append(character)
                if current.count > Self.maximumLength {
                    isDiscarding = true
                    lastFinished = nil
                    // The last character is enough to notice where the sentence ends.
                    current = String(current.suffix(1))
                }
            }
        }
        return finished
    }

    /// Return or Enter: the line is done, whether or not it ends with a full stop.
    mutating func finishLine() -> String? {
        finish(by: "\n")
    }

    mutating func deleteBackward() {
        if current.isEmpty {
            // Back into a sentence that was already handed out: what follows is an edit, not a new sentence.
            isDiscarding = true
            lastFinished = nil
        } else {
            current.removeLast()
        }
    }

    /// Text in the field changed under the last `count` characters, e.g. a typo fix swapped "teh " for "the "
    /// or an undo took an accepted word back out. The change may reach back into the sentence finished last
    /// (a fix for "tomorow. " typed right after its full stop); that sentence is then reopened and reported.
    mutating func replaceEnd(removing count: Int, with text: String) -> Edit {
        guard !isDiscarding else {
            abandon()
            return Edit()
        }
        if current.count >= count {
            current.removeLast(count)
            return Edit(finished: type(text))
        }
        guard let previous = lastFinished, previous.raw.count + current.count >= count else {
            abandon()
            return Edit()
        }
        current = String((previous.raw + current).dropLast(count))
        lastFinished = nil
        return Edit(reopened: previous.sentence, finished: type(text))
    }

    /// Starts over at a fresh sentence, e.g. after the user clicked into another field.
    mutating func reset() {
        current = ""
        isDiscarding = false
        lastFinished = nil
    }

    /// The text being written is no longer known (arrow keys, a shortcut such as paste, a failed insert):
    /// drop it, and everything up to the next sentence end.
    mutating func abandon() {
        current = ""
        isDiscarding = true
        lastFinished = nil
    }

    private var endsSentence: Bool {
        guard let last = current.last(where: { !Self.closingMarks.contains($0) }) else { return false }
        return Self.sentenceEnds.contains(last)
    }

    /// Ends the sentence in progress; `separator` is the whitespace or line break that ended it.
    private mutating func finish(by separator: Character) -> String? {
        defer {
            current = ""
            isDiscarding = false
        }
        let sentence = current.trimmingCharacters(in: .whitespaces)
        guard !isDiscarding, !sentence.isEmpty else {
            lastFinished = nil
            return nil
        }
        lastFinished = (current + String(separator), sentence)
        return sentence
    }
}
