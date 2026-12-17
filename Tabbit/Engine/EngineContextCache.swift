import ApplicationServices
import Foundation
import os

/// Remembers the extra context of the focused field and keeps it steady while the user types.
///
/// A request never waits long for it: a lookup that misses the time box keeps running and its answer is used later.
/// A complete answer is kept for `lifetime`. One that is still partial (a slow source missed the provider's time box)
/// is asked for again on later requests, which is cheap once the provider has the late source.
///
/// The context sits at the top of the prompt, so changing it makes the model read the whole prompt again. A different
/// answer that comes in while the user types therefore waits for a pause, or the next field, before requests get it.
@MainActor
final class ContextCache {
    private struct Answer {
        let text: String?
        let isComplete: Bool
        /// When the lookup that found it started; `lifetime` counts from here.
        let askedAt: Date
    }

    @MainActor
    private final class Entry {
        let field: FieldIdentity
        /// What requests get. Nil until the first answer is in.
        var current: Answer?
        /// The newest answer. When its text differs from `current`, it waits for a pause.
        var latest: Answer?
        var lookup: Task<Void, Never>?
        var lastRequestAt: Date?

        init(field: FieldIdentity) {
            self.field = field
        }

        func forgetAnswers(askedBefore cutoff: Date) {
            if let current, current.askedAt <= cutoff { self.current = nil }
            if let latest, latest.askedAt <= cutoff { self.latest = nil }
        }
    }

    private let provider: ContextProviding
    private let timeout: Duration
    private let lifetime: TimeInterval
    private let pause: TimeInterval
    private let now: () -> Date
    private var entry: Entry?

    private static let logger = Logger(subsystem: Brand.bundleID, category: "Context")

    /// `timeout`: the longest a request waits for a lookup. `pause`: how long the user must have stopped typing
    /// before a different answer replaces the one requests get.
    init(
        provider: ContextProviding,
        timeout: Duration,
        lifetime: TimeInterval,
        pause: TimeInterval = 1,
        now: @escaping () -> Date = Date.init
    ) {
        self.provider = provider
        self.timeout = timeout
        self.lifetime = lifetime
        self.pause = pause
        self.now = now
    }

    func context(for field: FieldSnapshot) async -> String? {
        let date = now()
        let entry = currentEntry(for: field, at: date)
        // Nothing is in the prompt yet, or the user paused: a different answer may go in now.
        let mayChange = entry.current == nil || entry.lastRequestAt.map { date.timeIntervalSince($0) >= pause } ?? true
        entry.lastRequestAt = date
        if entry.latest?.isComplete != true, entry.lookup == nil {
            entry.lookup = lookUp(field, for: entry)
        }
        if mayChange, let lookup = entry.lookup {
            _ = await TaskDeadline.outcome(of: lookup, within: timeout)
        }

        entry.forgetAnswers(askedBefore: now().addingTimeInterval(-lifetime))
        guard let latest = entry.latest, mayChange || latest.text == entry.current?.text else {
            return entry.current?.text
        }
        if let replaced = entry.current, replaced.text != latest.text {
            Self.logger.debug("Context: a later answer joins the prompt, \(latest.text?.count ?? 0) chars")
        }
        entry.current = latest
        return latest.text
    }

    /// The entry for the field, without answers past their lifetime. Another field starts afresh.
    private func currentEntry(for snapshot: FieldSnapshot, at date: Date) -> Entry {
        let field = FieldIdentity(snapshot)
        if let entry, entry.field == field {
            entry.forgetAnswers(askedBefore: date.addingTimeInterval(-lifetime))
            return entry
        }
        let entry = Entry(field: field)
        self.entry = entry
        return entry
    }

    /// Asks the provider and keeps the answer as the entry's newest. It runs on even when no request waits for it.
    private func lookUp(_ field: FieldSnapshot, for entry: Entry) -> Task<Void, Never> {
        let provider = provider
        let askedAt = now()
        return Task { [weak entry] in
            let answer = await provider.context(for: field)
            guard let entry else { return }
            entry.latest = Answer(text: answer.text, isComplete: answer.isComplete, askedAt: askedAt)
            entry.lookup = nil
        }
    }
}

/// Which text element a snapshot came from.
private struct FieldIdentity: Equatable {
    let pid: pid_t
    let element: AXUIElement
    let windowTitle: String?

    init(_ field: FieldSnapshot) {
        pid = field.pid
        element = field.element
        windowTitle = field.windowTitle
    }

    static func == (a: FieldIdentity, b: FieldIdentity) -> Bool {
        a.pid == b.pid && a.windowTitle == b.windowTitle && CFEqual(a.element, b.element)
    }
}
