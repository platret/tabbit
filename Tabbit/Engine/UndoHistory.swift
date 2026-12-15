import Foundation

/// One accept the user can take back: what went into the field and what comes back out.
enum AcceptedEdit: Equatable {
    /// A chunk of a completion, inserted at the caret.
    case completion(String)
    /// A typo fix: `original` was replaced with `corrected`.
    case typo(TypoFix)
    /// A text shortcut: the typed trigger was replaced with the expansion.
    case shortcut(ShortcutExpansion)

    /// The text the field ends with right after the accept; undo deletes exactly this.
    var inserted: String {
        switch self {
        case .completion(let chunk): return chunk
        case .typo(let fix): return fix.corrected
        case .shortcut(let expansion): return expansion.text
        }
    }

    /// The text undo puts back after deleting `inserted` (empty for completions).
    var restored: String {
        switch self {
        case .completion: return ""
        case .typo(let fix): return fix.original
        case .shortcut(let expansion): return expansion.trigger
        }
    }

    /// Words the accept added to the statistics.
    var wordCount: Int { WordChunker.wordCount(inserted) }

    /// Keystrokes the accept saved, as counted when it was accepted. A shortcut saves what it adds beyond the
    /// trigger the user typed.
    var keystrokesSaved: Int {
        switch self {
        case .completion, .typo: return max(0, inserted.count - 1)
        case .shortcut(let expansion): return max(0, expansion.text.count - expansion.trigger.count)
        }
    }

    var isTypo: Bool {
        if case .typo = self { return true }
        return false
    }

    var isShortcut: Bool {
        if case .shortcut = self { return true }
        return false
    }
}

/// The accepts of the current suggestion that the undo key can still take back, newest last.
///
/// Undo is only offered while nothing else has happened since the accept: the engine clears the history on
/// any other key, caret move or app switch, and it expires on its own after `lifetime` seconds.
/// Accepting from a different suggestion starts a new history, so undo walks back one suggestion at most.
/// `Snapshot` is whatever the engine needs to bring the suggestion back. Nothing here is ever stored on disk.
struct UndoHistory<Snapshot> {
    struct Entry {
        var edit: AcceptedEdit
        /// The suggestion as it was right after the accept.
        var snapshot: Snapshot
        /// The suggestion the accept belongs to.
        var sessionID: UUID
    }

    /// Bounds memory for a very long suggestion accepted one word at a time.
    static var maximumEntries: Int { 32 }

    let lifetime: TimeInterval
    private(set) var entries: [Entry] = []
    private var deadline = Date.distantPast

    init(lifetime: TimeInterval) {
        self.lifetime = lifetime
    }

    /// True while the undo key would take something back.
    func canUndo(at now: Date) -> Bool {
        !entries.isEmpty && now < deadline
    }

    /// Remembers an accept. An accept from another suggestion replaces what was remembered before.
    mutating func record(_ edit: AcceptedEdit, snapshot: Snapshot, sessionID: UUID, at now: Date) {
        if entries.last?.sessionID != sessionID || !canUndo(at: now) {
            entries.removeAll()
        }
        entries.append(Entry(edit: edit, snapshot: snapshot, sessionID: sessionID))
        if entries.count > Self.maximumEntries {
            entries.removeFirst(entries.count - Self.maximumEntries)
        }
        deadline = now.addingTimeInterval(lifetime)
    }

    /// Hands out the newest accept to take back, or nil (and forgets everything) once the history expired.
    /// Each undo restarts the clock, so the user can keep walking back.
    mutating func takeLast(at now: Date) -> Entry? {
        guard canUndo(at: now) else {
            clear()
            return nil
        }
        deadline = now.addingTimeInterval(lifetime)
        return entries.popLast()
    }

    mutating func clear() {
        entries.removeAll()
        deadline = .distantPast
    }
}

/// Statistics that can take back an accept the user undid. Counts only, like `StatsRecording`.
/// The engine uses it when its stats recorder adopts it; otherwise undone accepts stay counted.
@MainActor
protocol StatsUndoRecording: StatsRecording {
    /// Reverses one `recordAccepted(words:keystrokesSaved:app:)` call with the same numbers.
    func recordAcceptUndone(words: Int, keystrokesSaved: Int, app: String)
    /// Reverses one `recordTypoAccepted(app:)` call.
    func recordTypoUndone(app: String)
}
