import Foundation

/// Decides how much of a streamed model continuation becomes the suggestion.
///
/// Feed it text as it arrives. It returns the part that is safe to show and says when to stop:
/// at the word limit, at a newline, after a sentence ends, or where the text after the caret would be
/// repeated. Text that might still turn out to be cut (a trailing space, a final `.` that could be a
/// decimal point, the start of the suffix) is held back until the next piece decides it.
struct ContinuationFilter {
    struct Output: Equatable {
        var text: String
        var isFinished: Bool
    }

    private let maxWords: Int
    /// The first words of the text after the caret. Generating them means the suggestion is complete.
    private let suffixAnchor: [Character]
    private var received: [Character] = []
    private var emittedCount = 0
    private(set) var isFinished = false

    init(maxWords: Int, suffix: String = "") {
        self.maxWords = max(1, maxWords)
        let firstLine = suffix.prefix { !$0.isNewline }
        let words = firstLine.split(whereSeparator: \.isWhitespace).prefix(2)
        let anchor = words.joined(separator: " ").prefix(24)
        suffixAnchor = Array(anchor.trimmingCharacters(in: .punctuationCharacters))
    }

    /// Everything shown so far.
    var emittedText: String { String(received[..<emittedCount]) }

    mutating func feed(_ text: String) -> Output {
        guard !isFinished else { return Output(text: "", isFinished: true) }
        received.append(contentsOf: text)
        return advance(atEnd: false)
    }

    /// The model stopped on its own (end of generation or token limit): release what was held back.
    mutating func finish() -> Output {
        guard !isFinished else { return Output(text: "", isFinished: true) }
        return advance(atEnd: true)
    }

    private mutating func advance(atEnd: Bool) -> Output {
        let (end, stop) = scan(atEnd: atEnd)
        let finished = stop || atEnd
        let text = String(received[emittedCount..<max(end, emittedCount)])
        emittedCount = max(end, emittedCount)
        isFinished = finished
        return Output(text: text, isFinished: finished)
    }

    /// Returns how many characters may be shown and whether generation should stop there.
    private func scan(atEnd: Bool) -> (end: Int, stop: Bool) {
        let chars = received
        var words = 0
        var hasWrittenText = false
        var index = 0
        while index < chars.count {
            let character = chars[index]
            let startsWord = !character.isWhitespace && (index == 0 || chars[index - 1].isWhitespace)

            if character.isNewline {
                return (trimmedEnd(index), true)
            }
            if startsWord {
                if words == maxWords {
                    return (trimmedEnd(index), true)
                }
                switch suffixMatch(at: index) {
                case .full: return (trimmedEnd(index), true)
                case .partial where !atEnd: return (trimmedEnd(index), false)
                default: break
                }
                words += 1
            }
            if character.isLetter || character.isNumber { hasWrittenText = true }
            if Self.sentenceEnders.contains(character), hasWrittenText {
                if index + 1 == chars.count {
                    return atEnd ? (index + 1, true) : (index, false)
                }
                if chars[index + 1].isWhitespace {
                    return (index + 1, true)
                }
            }
            index += 1
        }
        // Hold back trailing whitespace: it is either followed by another word or dropped.
        return (trimmedEnd(chars.count), false)
    }

    private enum SuffixMatch { case none, partial, full }

    private func suffixMatch(at index: Int) -> SuffixMatch {
        guard !suffixAnchor.isEmpty else { return .none }
        let available = received.count - index
        let length = min(available, suffixAnchor.count)
        guard received[index..<(index + length)].elementsEqual(suffixAnchor[..<length]) else { return .none }
        return length == suffixAnchor.count ? .full : .partial
    }

    private func trimmedEnd(_ end: Int) -> Int {
        var end = end
        while end > 0, received[end - 1].isWhitespace { end -= 1 }
        return end
    }

    private static let sentenceEnders: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
}
