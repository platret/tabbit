import Foundation

/// Text the user can see around the focused field, split at the field.
/// `above` is usually what they are answering (the email, the tweet), so it is kept first when space runs out.
struct VisibleText: Equatable, Sendable {
    var above: [String]
    var below: [String]

    init(above: [String] = [], below: [String] = []) {
        self.above = above
        self.below = below
    }

    var isEmpty: Bool { above.isEmpty && below.isEmpty }

    var lines: [String] { above + below }

    /// Length of `lines` joined by newlines.
    var characterCount: Int { TextTrim.joinedCount(lines) }

    /// nil when there is nothing to show.
    var nonEmpty: VisibleText? { isEmpty ? nil : self }

    /// Shortens the text to at most `limit` characters (lines joined by newlines), keeping what is nearest the field:
    /// the end of `above` and the start of `below`. `below` gets at most a quarter of the room.
    func fitted(to limit: Int) -> VisibleText {
        guard limit > 0 else { return VisibleText() }
        guard characterCount > limit else { return self }

        let belowRoom = min(TextTrim.joinedCount(below), limit / 4)
        let separator = below.isEmpty ? 0 : 1
        let keptAbove = TextTrim.keepingEnd(of: above, limit: limit - belowRoom - separator)
        let usedAbove = TextTrim.joinedCount(keptAbove)
        let keptBelow = TextTrim.keepingStart(of: below, limit: limit - usedAbove - (keptAbove.isEmpty ? 0 : 1))
        return VisibleText(above: keptAbove, below: keptBelow)
    }
}

/// Cleans text read from the screen or the accessibility tree.
enum TextCleanup {
    /// Characters that carry no text: zero-width spaces and joiners, the object replacement character web views use
    /// for embedded images, and the byte order mark.
    private static let invisibleScalars: Set<Unicode.Scalar> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}", "\u{FFFC}"]

    /// Collapses all whitespace (including newlines) into single spaces and trims the ends.
    /// Returns nil when no letter or digit is left, e.g. for "·" or "|" separators.
    static func normalized(_ raw: String) -> String? {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: raw.unicodeScalars.filter { !invisibleScalars.contains($0) })
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return collapsed
    }
}

/// Character-budget trimming that keeps whole lines where it can and cuts partial lines at word boundaries.
enum TextTrim {
    /// A partial line shorter than this is dropped instead of kept as a fragment.
    static let shortestFragment = 12

    static func joinedCount(_ lines: [String]) -> Int {
        lines.isEmpty ? 0 : lines.reduce(0) { $0 + $1.count } + lines.count - 1
    }

    /// The last lines that fit in `limit` characters; the first kept line may be cut from the start.
    static func keepingEnd(of lines: [String], limit: Int) -> [String] {
        var kept: [String] = []
        var used = 0
        for line in lines.reversed() {
            let separator = kept.isEmpty ? 0 : 1
            if used + separator + line.count <= limit {
                kept.append(line)
                used += separator + line.count
                continue
            }
            let room = limit - used - separator
            if room >= shortestFragment { kept.append(keepingEnd(of: line, limit: room)) }
            break
        }
        return kept.reversed()
    }

    /// The first lines that fit in `limit` characters; the last kept line may be cut at the end.
    static func keepingStart(of lines: [String], limit: Int) -> [String] {
        var kept: [String] = []
        var used = 0
        for line in lines {
            let separator = kept.isEmpty ? 0 : 1
            if used + separator + line.count <= limit {
                kept.append(line)
                used += separator + line.count
                continue
            }
            let room = limit - used - separator
            if room >= shortestFragment { kept.append(keepingStart(of: line, limit: room)) }
            break
        }
        return kept
    }

    /// The end of `text` in at most `limit` characters, starting with "…" and at a word boundary when one is near.
    static func keepingEnd(of text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        guard limit > 1 else { return "" }
        var tail = Substring(text.suffix(limit - 1))
        if let space = tail.firstIndex(of: " "), tail.distance(from: tail.startIndex, to: space) < tail.count / 3 {
            tail = tail[tail.index(after: space)...]
        }
        return "…" + tail
    }

    /// The start of `text` in at most `limit` characters, ending with "…" and at a word boundary when one is near.
    static func keepingStart(of text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        guard limit > 1 else { return "" }
        var head = Substring(text.prefix(limit - 1))
        if let space = head.lastIndex(of: " "), head.distance(from: space, to: head.endIndex) < head.count / 3 {
            head = head[..<space]
        }
        return head + "…"
    }
}
