import Foundation

/// Waits for a model to be ready for a Shortcuts rewrite.
///
/// A shortcut can run right after Tabbit was launched for it, or after the model was freed while idle;
/// in both cases the model is loading and is worth a short wait instead of failing at once.
enum IntentBackendWaiter {
    /// What the model looks like right now.
    enum Probe {
        case ready(CompletionBackend)
        case loading
        /// Will not become ready by waiting; carries the loader's explanation when there is one.
        case unavailable(String?)
    }

    @MainActor
    static func waitForBackend(
        timeout: Duration = .seconds(45),
        pollInterval: Duration = .milliseconds(250),
        probe: @MainActor () -> Probe
    ) async throws -> CompletionBackend {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while true {
            switch probe() {
            case .ready(let backend):
                return backend
            case .unavailable(let reason):
                throw TabbitIntentError.noModel(reason)
            case .loading:
                guard clock.now < deadline else { throw TabbitIntentError.modelStillLoading }
                try await Task.sleep(for: pollInterval)
            }
        }
    }

    /// Probes the app's `InferenceService`. When nothing is loaded or loading, starts a load once.
    @MainActor
    static func liveProbe(_ inference: InferenceService? = nil) -> @MainActor () -> Probe {
        let inference = inference ?? .shared
        var startedLoading = false
        return {
            if let backend = inference.backend, backend.isReady { return .ready(backend) }
            switch inference.status {
            case .failed(let reason):
                return .unavailable(reason)
            case .loading, .ready:
                return .loading
            case .idle:
                // Reading `backend` above restarts a model freed while idle; otherwise ask for it once.
                if !startedLoading {
                    startedLoading = true
                    Task { await inference.reload() }
                }
                return .loading
            }
        }
    }
}
