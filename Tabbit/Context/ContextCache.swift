import Foundation

/// Values that expire `lifetime` seconds after they were stored. The clock is injectable for tests.
struct ExpiringStore<Key: Hashable, Value> {
    private struct Entry {
        let value: Value
        let storedAt: Date
    }

    let lifetime: TimeInterval
    private let now: () -> Date
    private var entries: [Key: Entry] = [:]

    init(lifetime: TimeInterval, now: @escaping () -> Date) {
        self.lifetime = lifetime
        self.now = now
    }

    var count: Int { entries.count }

    /// The stored value, or nil when it is missing or expired.
    func value(for key: Key) -> Value? {
        guard let entry = entries[key], isFresh(entry, at: now()) else { return nil }
        return entry.value
    }

    mutating func store(_ value: Value, for key: Key) {
        let date = now()
        entries = entries.filter { isFresh($0.value, at: date) }
        entries[key] = Entry(value: value, storedAt: date)
    }

    private func isFresh(_ entry: Entry, at date: Date) -> Bool {
        date.timeIntervalSince(entry.storedAt) < lifetime
    }
}

/// Loads values off the main actor, at most once per key at a time, and caches them (nil results included).
/// Callers wait only up to a deadline: a load that misses it keeps running and fills the cache for the next call,
/// so a slow capture costs one keystroke without context instead of a late suggestion.
@MainActor
final class CachedLoader<Key: Hashable, Value: Sendable> {
    private var store: ExpiringStore<Key, Value?>
    private var inFlight: [Key: Task<Value?, Never>] = [:]

    init(lifetime: TimeInterval, now: @escaping () -> Date) {
        store = ExpiringStore(lifetime: lifetime, now: now)
    }

    /// A fresh cached value; nil when there is none or the cached result was nil.
    func cachedValue(for key: Key) -> Value? {
        store.value(for: key) ?? nil
    }

    func value(for key: Key, timeout: Duration, load: @escaping @Sendable () async -> Value?) async -> Value? {
        if let cached = store.value(for: key) { return cached }
        let task = inFlight[key] ?? start(key: key, load: load)
        return await TaskDeadline.value(of: task, within: timeout)
    }

    private func start(key: Key, load: @escaping @Sendable () async -> Value?) -> Task<Value?, Never> {
        let task = Task.detached(priority: .userInitiated) { await load() }
        inFlight[key] = task
        Task { [weak self] in
            let value = await task.value
            self?.finish(key: key, value: value)
        }
        return task
    }

    private func finish(key: Key, value: Value?) {
        inFlight[key] = nil
        store.store(value, for: key)
    }
}

enum TaskDeadline {
    /// Waits for `task` at most `timeout`, then returns nil. The task itself is not cancelled.
    static func value<T: Sendable>(of task: Task<T?, Never>, within timeout: Duration) async -> T? {
        await withCheckedContinuation { continuation in
            let gate = ResumeOnce(continuation)
            let timer = Task {
                try? await Task.sleep(for: timeout)
                gate.resume(returning: nil)
            }
            Task {
                let value = await task.value
                timer.cancel()
                gate.resume(returning: value)
            }
        }
    }
}

/// Resumes a continuation exactly once, from whichever racer gets there first.
private final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
