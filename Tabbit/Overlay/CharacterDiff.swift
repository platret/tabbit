import Foundation

/// One run of characters in a diff between a typed word and its correction.
struct DiffSegment: Equatable {
    enum Kind: Equatable {
        case unchanged
        case removed
        case added
    }

    var kind: Kind
    var text: String
}

/// Character-level diff based on the longest common subsequence.
/// Works on grapheme clusters, so accented letters and emoji count as one character.
enum CharacterDiff {
    /// Inputs longer than this (in characters, multiplied) fall back to "remove all, add all"
    /// to keep the quadratic table small. Typo fixes are single words, so this never triggers in practice.
    static let maxTableSize = 250_000

    /// Segments that turn `old` into `new`. Adjacent runs of the same kind are merged, and inside every
    /// changed stretch the removed letters come before the added ones, which reads naturally ("teh" → "t~~e~~h**e**").
    static func segments(from old: String, to new: String) -> [DiffSegment] {
        let a = Array(old)
        let b = Array(new)
        guard (a.count + 1) * (b.count + 1) <= maxTableSize else {
            return normalized([DiffSegment(kind: .removed, text: old), DiffSegment(kind: .added, text: new)])
        }

        // suffixLCS[i][j] = length of the LCS of a[i...] and b[j...].
        var suffixLCS = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                suffixLCS[i][j] = a[i] == b[j]
                    ? suffixLCS[i + 1][j + 1] + 1
                    : max(suffixLCS[i + 1][j], suffixLCS[i][j + 1])
            }
        }

        var raw: [DiffSegment] = []
        var i = 0
        var j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] {
                raw.append(DiffSegment(kind: .unchanged, text: String(a[i])))
                i += 1
                j += 1
            } else if j < b.count, i == a.count || suffixLCS[i][j + 1] > suffixLCS[i + 1][j] {
                raw.append(DiffSegment(kind: .added, text: String(b[j])))
                j += 1
            } else {
                raw.append(DiffSegment(kind: .removed, text: String(a[i])))
                i += 1
            }
        }
        return normalized(raw)
    }

    /// Merges neighbours of the same kind and orders each changed stretch as removals, then additions.
    private static func normalized(_ segments: [DiffSegment]) -> [DiffSegment] {
        var result: [DiffSegment] = []
        var removed = ""
        var added = ""

        func append(_ kind: DiffSegment.Kind, _ text: String) {
            guard !text.isEmpty else { return }
            if let last = result.last, last.kind == kind {
                result[result.count - 1].text += text
            } else {
                result.append(DiffSegment(kind: kind, text: text))
            }
        }

        func flushChanges() {
            append(.removed, removed)
            append(.added, added)
            removed = ""
            added = ""
        }

        for segment in segments {
            switch segment.kind {
            case .unchanged:
                flushChanges()
                append(.unchanged, segment.text)
            case .removed:
                removed += segment.text
            case .added:
                added += segment.text
            }
        }
        flushChanges()
        return result
    }
}
