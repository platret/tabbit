/// The suggestions the user turned down in one field, so the same continuation does not come back there.
///
/// Turned down means: Esc while it showed, undoing its accept, or typing something else over the same continuation
/// `typeOversToTurnDown` times and keeping what was typed. Typing over it once is no "no": it may be a slip, or the
/// start of another word.
///
/// A turned-down continuation is not shown again where it was, nor further along it once the user typed its start
/// ("…the" + " meeting" turned down: "…the " + "meeting" and "…the m" + "eeting" stay away too). Where it was is the
/// last `spotLength` characters before the caret (all of them in a shorter text), compared with curly and straight
/// quotes and letter case folded (`TextRules.folded`). Another suggestion at that spot still shows.
///
/// `CompletionEngine` keeps one for the field the user is in and starts over in another. In memory only: never stored,
/// never logged.
struct SuggestionRejections {
    static let spotLength = TextRules.comparisonLength
    static let typeOversToTurnDown = 2
    static let maximumEntries = 32
    /// Stands for the start of the text in a spot that holds all of it, so "Hi" does not match the end of "Oh Hi".
    private static let startOfText: Character = "\u{2}"

    private struct Entry: Equatable {
        /// The spot and then the suggestion, folded.
        var characters: [Character]
        /// Where the suggestion starts in `characters`.
        var spotCount: Int
        var typeOvers = 0
        var isTurnedDown = false
    }

    private var entries: [Entry] = []

    var isEmpty: Bool { entries.isEmpty }

    /// The user said no to `text` shown after `prefix`. `prefixIsWholeText`: `prefix` is all the text before the caret,
    /// not just its end.
    mutating func turnDown(_ text: String, after prefix: String, prefixIsWholeText: Bool) {
        guard var entry = Self.entry(text, after: prefix, prefixIsWholeText: prefixIsWholeText) else { return }
        if let index = entries.firstIndex(where: { $0.characters == entry.characters && $0.spotCount == entry.spotCount }) {
            entries[index].isTurnedDown = true
            return
        }
        entry.isTurnedDown = true
        append(entry)
    }

    /// The user typed something else over `text` shown after `prefix`, and kept it. Returns true when that turned the
    /// continuation down.
    @discardableResult
    mutating func typedOver(_ text: String, after prefix: String, prefixIsWholeText: Bool) -> Bool {
        guard var entry = Self.entry(text, after: prefix, prefixIsWholeText: prefixIsWholeText) else { return false }
        let longest = entries.map(\.characters.count).max() ?? 0
        let tail = Self.tail(of: prefix, length: longest, isWholeText: prefixIsWholeText)
        let suggestion = Self.folded(text)
        if let index = entries.lastIndex(where: { Self.isSameContinuation($0, tail: tail, suggestion: suggestion) }) {
            entries[index].typeOvers += 1
            if entries[index].typeOvers >= Self.typeOversToTurnDown { entries[index].isTurnedDown = true }
            return entries[index].isTurnedDown
        }
        entry.typeOvers = 1
        entry.isTurnedDown = entry.typeOvers >= Self.typeOversToTurnDown
        append(entry)
        return entry.isTurnedDown
    }

    /// True when `text` after `prefix` (all the text before the caret) goes on with a continuation the user turned down.
    func isTurnedDown(_ text: String, after prefix: String) -> Bool {
        let turnedDown = entries.filter(\.isTurnedDown)
        guard let longest = turnedDown.map(\.characters.count).max() else { return false }
        let suggestion = Self.folded(text)
        let tail = Self.tail(of: prefix, length: longest, isWholeText: true)
        return turnedDown.contains { Self.isSameContinuation($0, tail: tail, suggestion: suggestion) }
    }

    private mutating func append(_ entry: Entry) {
        entries.append(entry)
        if entries.count > Self.maximumEntries {
            entries.removeFirst(entries.count - Self.maximumEntries)
        }
    }

    private static func entry(_ text: String, after prefix: String, prefixIsWholeText: Bool) -> Entry? {
        let suggestion = folded(text)
        guard suggestion.contains(where: isWordCharacter) else { return nil }
        let spot = tail(of: prefix, length: spotLength, isWholeText: prefixIsWholeText)
        return Entry(characters: spot + suggestion, spotCount: spot.count)
    }

    /// The last `length` characters of `prefix`, folded, after `startOfText` when that is all of it.
    private static func tail(of prefix: String, length: Int, isWholeText: Bool) -> [Character] {
        let end = prefix.suffix(length)
        let characters = folded(end)
        return isWholeText && end.count == prefix.count ? [startOfText] + characters : characters
    }

    private static func folded<S: StringProtocol>(_ text: S) -> [Character] {
        text.map(TextRules.folded)
    }

    /// The text before the caret (`tail`) is the entry's spot followed by none, some or all but the last of its
    /// suggestion's characters, and `suggestion` agrees with the rest of it.
    private static func isSameContinuation(_ entry: Entry, tail: [Character], suggestion: [Character]) -> Bool {
        for typed in 0..<(entry.characters.count - entry.spotCount) {
            let reached = entry.spotCount + typed
            guard reached <= tail.count, tail.suffix(reached).elementsEqual(entry.characters.prefix(reached)) else {
                continue
            }
            if agree(entry.characters[reached...], suggestion[...]) { return true }
        }
        return false
    }

    /// One starts the other, up to the end of a word: "meeting" and "meeting tomorrow", "tomorrow" and "tomorrow.",
    /// but not "meet" and "meeting".
    private static func agree(_ a: ArraySlice<Character>, _ b: ArraySlice<Character>) -> Bool {
        let (shorter, longer) = a.count <= b.count ? (a, b) : (b, a)
        guard shorter.contains(where: isWordCharacter), longer.starts(with: shorter) else { return false }
        guard longer.count > shorter.count else { return true }
        return !isWordCharacter(longer[longer.startIndex + shorter.count])
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
