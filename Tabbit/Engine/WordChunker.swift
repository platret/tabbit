import Foundation

/// Splits suggestion text into the pieces one press of the accept-word key inserts.
enum WordChunker {
    /// Leading whitespace + the next word + punctuation attached to it, e.g. `" Alex."` from `" Alex. Nice"`.
    /// Words are whitespace-separated, except in scripts written without spaces (Chinese, Japanese, Thai…),
    /// where the system word breaker decides.
    static func nextChunk<S: StringProtocol>(of text: S) -> S.SubSequence {
        var start = text.startIndex
        while start < text.endIndex, text[start].isWhitespace {
            start = text.index(after: start)
        }
        guard start < text.endIndex else { return text[...] }

        let runEnd = text[start...].firstIndex(where: \.isWhitespace) ?? text.endIndex
        let end = firstWordEndInUnspacedScript(text, start..<runEnd) ?? runEnd
        return text[text.startIndex..<end]
    }

    /// Number of chunks `nextChunk` would split the text into (whitespace-only text has none).
    static func wordCount<S: StringProtocol>(_ text: S) -> Int {
        var rest = text[...]
        var count = 0
        while true {
            let chunk = nextChunk(of: rest)
            guard chunk.contains(where: { !$0.isWhitespace }) else { return count }
            count += 1
            rest = rest[chunk.endIndex...]
        }
    }

    private static func firstWordEndInUnspacedScript<S: StringProtocol>(_ text: S, _ run: Range<S.Index>) -> S.Index? {
        guard text[run].contains(where: isUnspacedScript) else { return nil }
        let string = String(text[run])
        var firstWordEnd: String.Index?
        string.enumerateSubstrings(in: string.startIndex..<string.endIndex, options: [.byWords, .substringNotRequired]) { _, range, _, stop in
            firstWordEnd = range.upperBound
            stop = true
        }
        guard var end = firstWordEnd else { return nil }
        // Keep punctuation such as 、。」 with the word before it.
        while end < string.endIndex, !string[end].isLetter, !string[end].isNumber {
            end = string.index(after: end)
        }
        let offset = string.distance(from: string.startIndex, to: end)
        return text.index(run.lowerBound, offsetBy: offset)
    }

    /// Scripts that do not separate words with spaces.
    static func isUnspacedScript(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        switch value {
        case 0x0E00...0x0EFF, // Thai, Lao
             0x1000...0x109F, // Myanmar
             0x1780...0x17FF, // Khmer
             0x3000...0x30FF, // CJK punctuation, Hiragana, Katakana
             0x31F0...0x31FF, // Katakana extensions
             0x3400...0x4DBF, // CJK extension A
             0x4E00...0x9FFF, // CJK unified ideographs
             0xF900...0xFAFF, // CJK compatibility ideographs
             0xFF00...0xFFEF, // Half- and full-width forms
             0x20000...0x2FA1F: // CJK extensions B–F and supplements
            return true
        default:
            return false
        }
    }
}
