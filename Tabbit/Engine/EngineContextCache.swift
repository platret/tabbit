import ApplicationServices
import Foundation
import os

/// Remembers the extra context of the focused field and keeps it steady while the user types.
///
/// Only the first request in a field (or after a long idle) waits for a lookup, at most `timeout`. Every other request
/// gets what is already in; lookups run on in the background and their answers are used later.
///
/// Every answer is dropped `lifetime` after its lookup started. It is asked for again in the last quarter of that, in
/// the background, so a fresh one is in before it runs out. An answer that is still partial (a slow source missed the
/// provider's time box) is asked for again on later requests, and up to three times in between (`retryDelay`) so the
/// complete one is usually in before the user stops. That is cheap: the provider reads a slow source once and keeps it
/// for a few seconds.
///
/// The context sits at the top of the prompt, so changing it makes the model read the whole prompt again. A different
/// answer therefore waits until the user stops typing for `pause`, the next field, or the one in the prompt running out.
/// One exception: until the prompt has had a complete answer in this field, a complete one joins at once while there
/// is little text before the caret. A short reply then gets the message it answers, and re-reading a short prompt
/// costs little more than reading the context itself.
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
        /// The prompt has had a complete answer in this field.
        var hadCompleteAnswer = false
        var lookup: Task<Void, Never>?
        /// Asks again for a partial answer while no request does.
        var retry: Task<Void, Never>?

        init(field: FieldIdentity) {
            self.field = field
        }

        func forgetAnswers(askedBefore cutoff: Date) {
            if let current, current.askedAt <= cutoff { self.current = nil }
            if let latest, latest.askedAt <= cutoff { self.latest = nil }
        }

        /// No answer yet, a partial one, or one that runs out soon.
        func needsAsking(at date: Date, askAgainAfter age: TimeInterval) -> Bool {
            guard let latest else { return true }
            return !latest.isComplete || date.timeIntervalSince(latest.askedAt) >= age
        }
    }

    /// Less than this before the caret, and the first complete answer in a field needs no pause.
    static let shortTextLimit = 200
    /// How often a partial answer is asked for again while no request does. With the engine's timing that is within
    /// two seconds, while the provider still has the slow source running or cached, so nothing is read again.
    private static let retries = 3

    private let provider: ContextProviding
    private let timeout: Duration
    private let lifetime: TimeInterval
    private let pause: TimeInterval
    private let retryDelay: Duration
    private let now: () -> Date
    private var entry: Entry?
    private var lastActivityAt: Date?
    /// The user stopped for `pause` since the last request.
    private var hasPaused = true

    private static let logger = Logger(subsystem: Brand.bundleID, category: "Context")

    /// `timeout`: the longest the first request in a field waits for a lookup. `pause`: how long the user must have
    /// stopped typing before a different answer replaces the one requests get. `retryDelay`: how long after a partial
    /// answer it is asked for again.
    init(
        provider: ContextProviding,
        timeout: Duration,
        lifetime: TimeInterval,
        pause: TimeInterval = 1,
        retryDelay: Duration = .milliseconds(400),
        now: @escaping () -> Date = Date.init
    ) {
        self.provider = provider
        self.timeout = timeout
        self.lifetime = lifetime
        self.pause = pause
        self.retryDelay = retryDelay
        self.now = now
    }

    /// A key the user pressed. Keys that bring no request (typing through a suggestion) are typing all the same.
    func noteTyping() {
        noteActivity(at: now())
    }

    func context(for field: FieldSnapshot) async -> String? {
        let date = now()
        noteActivity(at: date)
        let paused = hasPaused
        hasPaused = false
        let entry = currentEntry(for: field, at: date)
        if entry.lookup == nil, entry.needsAsking(at: date, askAgainAfter: lifetime * 0.75) {
            entry.lookup = lookUp(field, for: entry, retries: Self.retries)
        }
        // Nothing to give yet: the first request in a field waits a little.
        if entry.latest == nil, let lookup = entry.lookup {
            _ = await TaskDeadline.outcome(of: lookup, within: timeout)
            entry.forgetAnswers(askedBefore: now().addingTimeInterval(-lifetime))
        }
        return answer(from: entry, paused: paused, textBeforeCaret: field.textBeforeCaret)
    }

    private func noteActivity(at date: Date) {
        if lastActivityAt.map({ date.timeIntervalSince($0) >= pause }) ?? true { hasPaused = true }
        lastActivityAt = date
    }

    /// What goes into the prompt: `latest` when it may replace `current` now.
    private func answer(from entry: Entry, paused: Bool, textBeforeCaret: String) -> String? {
        guard let latest = entry.latest else { return entry.current?.text }
        if let current = entry.current, current.text != latest.text {
            // A partial answer never pushes out a complete one before it runs out.
            guard latest.isComplete || !current.isComplete else { return current.text }
            let joinsEarly = latest.isComplete && !entry.hadCompleteAnswer && textBeforeCaret.count < Self.shortTextLimit
            guard paused || joinsEarly else { return current.text }
            Self.logger.debug("""
                Context: a later answer joins the prompt\(paused ? " at a pause" : " early", privacy: .public), \
                \(latest.text?.count ?? 0) chars
                """)
        }
        entry.current = latest
        if latest.isComplete { entry.hadCompleteAnswer = true }
        return latest.text
    }

    /// The entry for the field, without answers past their lifetime. Another field starts afresh.
    private func currentEntry(for snapshot: FieldSnapshot, at date: Date) -> Entry {
        let field = FieldIdentity(snapshot)
        if let entry, entry.field == field {
            entry.forgetAnswers(askedBefore: date.addingTimeInterval(-lifetime))
            return entry
        }
        entry?.retry?.cancel()
        let entry = Entry(field: field)
        self.entry = entry
        return entry
    }

    /// Asks the provider and keeps the answer as the entry's newest. It runs on even when no request waits for it.
    private func lookUp(_ field: FieldSnapshot, for entry: Entry, retries: Int) -> Task<Void, Never> {
        let provider = provider
        let askedAt = now()
        entry.retry?.cancel()
        return Task { [weak self, weak entry] in
            let answer = await provider.context(for: field)
            guard let entry else { return }
            entry.latest = Answer(text: answer.text, isComplete: answer.isComplete, askedAt: askedAt)
            entry.lookup = nil
            if !answer.isComplete, retries > 0 { self?.scheduleRetry(field, for: entry, retries: retries - 1) }
        }
    }

    private func scheduleRetry(_ field: FieldSnapshot, for entry: Entry, retries: Int) {
        let delay = retryDelay
        entry.retry = Task { [weak self, weak entry] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let entry, self.entry === entry, entry.lookup == nil,
                  entry.latest?.isComplete == false else { return }
            entry.lookup = self.lookUp(field, for: entry, retries: retries)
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
