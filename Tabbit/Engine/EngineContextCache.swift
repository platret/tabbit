import ApplicationServices
import Foundation

/// Remembers the extra context of the focused field for a while and never lets a slow lookup
/// hold up a suggestion: a lookup that misses the time box still fills the cache for the next request.
@MainActor
final class ContextCache {
    private struct Entry {
        let field: FieldIdentity
        let startedAt: Date
        let lookup: Task<String?, Never>
    }

    private let provider: ContextProviding
    private let timeout: Duration
    private let lifetime: TimeInterval
    private let now: () -> Date
    private var entry: Entry?

    init(provider: ContextProviding, timeout: Duration, lifetime: TimeInterval, now: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.timeout = timeout
        self.lifetime = lifetime
        self.now = now
    }

    func context(for field: FieldSnapshot) async -> String? {
        let identity = FieldIdentity(field)
        let lookup: Task<String?, Never>
        if let entry, entry.field == identity, now().timeIntervalSince(entry.startedAt) < lifetime {
            lookup = entry.lookup
        } else {
            let provider = provider
            lookup = Task { await provider.context(for: field) }
            entry = Entry(field: identity, startedAt: now(), lookup: lookup)
        }
        return await Self.value(of: lookup, within: timeout)
    }

    /// The task's value, or nil when it is not ready in time. The task keeps running either way.
    private static func value(of task: Task<String?, Never>, within timeout: Duration) async -> String? {
        let once = ResumeOnce()
        return await withCheckedContinuation { continuation in
            once.continuation = continuation
            Task { @MainActor in once.resume(with: await task.value) }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                once.resume(with: nil)
            }
        }
    }
}

@MainActor
private final class ResumeOnce {
    var continuation: CheckedContinuation<String?, Never>?

    func resume(with value: String?) {
        continuation?.resume(returning: value)
        continuation = nil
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
