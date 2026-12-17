/// The suggestions the user turned down in one field, so the same continuation does not come back there.
///
/// Turned down means: Esc while it showed, undoing its accept, or typing something else over the same continuation
/// `typeOversToTurnDown` times and keeping what was typed. Typing over it once is no "no": it may be a slip, or the
/// start of another word.
///
/// A turned-down continuation is not shown again where it was, nor anything there that starts with all of it up to a
/// word end ("the cat" turned down: "the cat sat" stays away; "the cats", "the dog" and "the" alone still show). Where
/// it was is the last `spotLength` characters before the caret (all of them in a shorter text), compared with curly
/// and straight quotes and letter case folded (`TextRules.folded`). The spaces and punctuation it starts with may be
/// typed first (" the cat" turned down after "I saw": "the cat" after "I saw " too); once the user types a letter or
/// digit of it, they are writing it themselves, and what follows is a new question.
///
/// `CompletionEngine` keeps one for the field the user is in, and forgets it in another field or app, or when Tabbit
/// pauses or stops. In memory only: never stored, never logged.
struct SuggestionRejections {
    static let spotLength = TextRules.comparisonLength
    static let typeOversToTurnDown = 2
    /// How many turned-down continuations are kept. Type-overs still counting have their own room
    /// (`maximumTypeOvers`), so the frequent one-off type-overs never push out a real "no".
    static let maximumEntries = 32
    static let maximumTypeOvers = 32
    /// Stands for the start of the text in a spot that holds all of it, so "Hi" does not match the end of "Oh Hi".
    private static let startOfText: Character = "\u{2}"

    /// What a suggestion at the caret is to the ones turned down there.
    enum Verdict: Equatable {
        /// Not one the user turned down: it shows.
        case free
        /// So far only the start of one ("the" of "the cat"): more of the stream decides. All there is of it shows.
        case startOfOne
        /// It starts with all of one the user turned down here.
        case turnedDown
    }

    private struct Entry {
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
        entries.removeAll { $0.characters == entry.characters && $0.spotCount == entry.spotCount }
        entry.isTurnedDown = true
        entries.append(entry)
        trim()
    }

    /// The user typed something else over `text` shown after `prefix`, and kept it. It counts towards an earlier
    /// type-over when it was the same continuation there, or more of it ("the", then "the dog"), never when only its
    /// start agrees ("the dog", then "the bird"). Returns true when that turned the continuation down.
    @discardableResult
    mutating func typedOver(_ text: String, after prefix: String, prefixIsWholeText: Bool) -> Bool {
        guard var entry = Self.entry(text, after: prefix, prefixIsWholeText: prefixIsWholeText) else { return false }
        let suggestion = entry.characters[entry.spotCount...]
        let tail = Self.tail(of: prefix, length: longestEntry, isWholeText: prefixIsWholeText)
        // The most specific earlier one: the longest continuation this one covers.
        var match: (index: Int, reached: Int, length: Int)?
        for (index, earlier) in entries.enumerated() {
            for reached in Self.reachedCounts(of: earlier, tail: tail)
            where Self.covers(suggestion, earlier.characters[reached...]) {
                let length = earlier.characters.count - reached
                if let best = match, best.length > length { continue }
                match = (index, reached, length)
            }
        }
        if let match {
            var merged = entries.remove(at: match.index)
            // Keep the longer text: "the" typed over, then "the dog", is "the dog" typed over twice.
            merged.characters = Array(merged.characters.prefix(match.reached)) + suggestion
            merged.typeOvers += 1
            merged.isTurnedDown = merged.isTurnedDown || merged.typeOvers >= Self.typeOversToTurnDown
            entry = merged
        } else {
            entry.typeOvers = 1
            entry.isTurnedDown = entry.typeOvers >= Self.typeOversToTurnDown
        }
        entries.append(entry)
        trim()
        return entry.isTurnedDown
    }

    /// What `text` after `prefix` (all the text before the caret) is to the continuations the user turned down there.
    func verdict(on text: String, after prefix: String) -> Verdict {
        let turnedDown = entries.filter(\.isTurnedDown)
        guard let longest = turnedDown.map(\.characters.count).max() else { return .free }
        let suggestion = Self.folded(text)[...]
        let tail = Self.tail(of: prefix, length: longest, isWholeText: true)
        var verdict = Verdict.free
        for entry in turnedDown {
            for reached in Self.reachedCounts(of: entry, tail: tail) {
                let rest = entry.characters[reached...]
                if Self.covers(suggestion, rest) { return .turnedDown }
                if rest.starts(with: suggestion) { verdict = .startOfOne }
            }
        }
        return verdict
    }

    private var longestEntry: Int { entries.map(\.characters.count).max() ?? 0 }

    /// Keeps the newest of each kind within its room.
    private mutating func trim() {
        for (isTurnedDown, room) in [(true, Self.maximumEntries), (false, Self.maximumTypeOvers)] {
            var extra = entries.filter { $0.isTurnedDown == isTurnedDown }.count - room
            while extra > 0, let oldest = entries.firstIndex(where: { $0.isTurnedDown == isTurnedDown }) {
                entries.remove(at: oldest)
                extra -= 1
            }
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

    /// `TextRules.folded` for each character, without its string work for plain ASCII (this runs in the event tap).
    private static func folded<S: StringProtocol>(_ text: S) -> [Character] {
        text.map { character in
            guard let ascii = character.asciiValue else { return TextRules.folded(character) }
            return Character(Unicode.Scalar((65...90).contains(ascii) ? ascii + 32 : ascii))
        }
    }

    /// How far into `entry` the text before the caret (`tail`) reaches: its spot, then none or some of the spaces and
    /// punctuation its suggestion starts with. Typing a letter or digit of it is writing it, and reaches nothing.
    private static func reachedCounts(of entry: Entry, tail: [Character]) -> [Int] {
        let lead = entry.characters[entry.spotCount...].prefix(while: { !isWordCharacter($0) }).count
        return (entry.spotCount...(entry.spotCount + lead)).filter { reached in
            reached <= tail.count && tail.suffix(reached).elementsEqual(entry.characters.prefix(reached))
        }
    }

    /// `suggestion` starts with all of `continuation`, up to the end of a word: "the cat" and "the cat sat" or "the
    /// cat.", but not "the cats" or "the".
    private static func covers(_ suggestion: ArraySlice<Character>, _ continuation: ArraySlice<Character>) -> Bool {
        guard suggestion.starts(with: continuation) else { return false }
        // "the " already ends at a word end: anything may follow.
        guard suggestion.count > continuation.count, let last = continuation.last, isWordCharacter(last) else {
            return true
        }
        return !isWordCharacter(suggestion[suggestion.startIndex + continuation.count])
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
