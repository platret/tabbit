import Foundation

/// The UTF-16 ranges Tabbit reads around the caret, so a long document is never read whole.
/// Accessibility ranges count UTF-16 code units, like `NSString`.
struct TextWindow: Equatable {
    static let defaultMaxBefore = 4000
    static let defaultMaxAfter = 1000
    /// In a text too long to be read whole, the first character read moves in steps of this many, so up to one step
    /// more than `defaultMaxBefore` is read. Moving with every key would also move the start of what the model reads,
    /// and it would read all of it again at every word. The same step as `PromptBuilder.windowStride`.
    static let beforeStride = 256
    /// Selections are read for rewriting; anything larger is not worth a round trip.
    static let defaultMaxSelected = 20_000

    let length: Int
    let before: Range<Int>
    let selection: Range<Int>
    let after: Range<Int>
    /// The part of the selection that is actually read (the selection itself may be longer).
    let readableSelection: Range<Int>

    /// Where text would be inserted: the start of the selection.
    var caret: Int { selection.lowerBound }
    var isTruncatedBefore: Bool { before.lowerBound > 0 }
    var isTruncatedAfter: Bool { after.upperBound < length }

    init(
        length: Int,
        selection: Range<Int>,
        maxBefore: Int = defaultMaxBefore,
        maxAfter: Int = defaultMaxAfter,
        maxSelected: Int = defaultMaxSelected
    ) {
        let length = max(0, length)
        let start = min(max(0, selection.lowerBound), length)
        let end = min(max(start, selection.upperBound), length)
        self.length = length
        self.selection = start..<end
        before = max(0, start - maxBefore) / Self.beforeStride * Self.beforeStride..<start
        after = end..<min(length, end + maxAfter)
        readableSelection = start..<min(end, start + maxSelected)
    }

    /// Slices `text` by a UTF-16 range without leaving half of a surrogate pair at either edge.
    static func slice(_ text: NSString, _ range: Range<Int>) -> String {
        var lower = min(max(0, range.lowerBound), text.length)
        var upper = min(max(lower, range.upperBound), text.length)
        if lower > 0, lower < upper, UTF16.isTrailSurrogate(text.character(at: lower)) { lower += 1 }
        if upper < text.length, upper > lower, UTF16.isLeadSurrogate(text.character(at: upper - 1)) { upper -= 1 }
        return text.substring(with: NSRange(location: lower, length: upper - lower))
    }

    /// Repairs a string that was read by range from another app: drops a split surrogate at a cut edge.
    static func trimmingSplitSurrogates(_ text: String, cutAtStart: Bool, cutAtEnd: Bool) -> String {
        let ns = text as NSString
        guard ns.length > 0 else { return text }
        var lower = 0
        var upper = ns.length
        if cutAtStart, UTF16.isTrailSurrogate(ns.character(at: 0)) { lower = 1 }
        if cutAtEnd, upper > lower, UTF16.isLeadSurrogate(ns.character(at: upper - 1)) { upper -= 1 }
        guard lower != 0 || upper != ns.length else { return text }
        return ns.substring(with: NSRange(location: lower, length: upper - lower))
    }
}
