import Foundation

/// Tells when the field behind something on screen is gone. A window can close without a key, a click or an app switch,
/// for example when another app closes it, and macOS does not always tell.
///
/// Looking asks the app in front on the main thread, which the event tap needs too. So whoever owns the watch stops or
/// restarts it with every key, and after a slow look the next one waits longer.
@MainActor
final class FieldWatch {
    /// True while everything on screen has to stay: during a screenshot its own windows can have the focus.
    var isHeld: () -> Bool = { false }

    private let pause: Duration
    private var task: Task<Void, Never>?
    /// Looking takes up at most one part in this many of the time.
    private static let share = 20
    /// A busy app can fail to answer once.
    private static let missesUntilGone = 2

    init(pause: Duration) {
        self.pause = pause
    }

    /// Looks after every `pause`, starting over when it already was. `onGone` is called once, and then it stops.
    func start(isThere: @escaping () -> Bool, onGone: @escaping () -> Void) {
        task?.cancel()
        task = Task { [weak self, pause] in
            var wait = pause
            var misses = 0
            while true {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled, let self else { return }
                if isHeld() {
                    misses = 0
                    continue
                }
                let start = ContinuousClock.now
                misses = isThere() ? 0 : misses + 1
                wait = max(pause, (ContinuousClock.now - start) * Self.share)
                if misses == Self.missesUntilGone { return onGone() }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
