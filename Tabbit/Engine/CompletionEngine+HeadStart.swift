import Foundation

/// Asking the model a little before the usual read of the field.
extension CompletionEngine {
    // MARK: Head start

    /// Only for the built-in model: a request too many costs a local server or Apple Intelligence more.
    var mayLookEarly: Bool {
        guard typedRun.canProveArrival, lastReadTime <= timing.earlyLookLimit, modelCanStartEarly,
              let app = focus.frontmostApp() else { return false }
        return app.bundleID != Brand.bundleID && !preferences.isBlocked(bundleID: app.bundleID)
    }

    /// Reads the field before the usual wait is over and, when it certainly shows the typed text and the model would be
    /// asked there, asks it already. True when there is no point in another early look. Everything else (word counts,
    /// typo fixes, what shows and where) is left to the usual read, so an app that changes the text a moment later
    /// (autocorrect, a completion in an address bar) is treated as ever.
    func lookEarly(generation: Int) -> Bool {
        guard let field = readField(early: true), !field.isSecure else { return true }
        guard typedRun.hasArrived(in: field.textBeforeCaret), field.caretRect != nil else { return false }
        guard RequestGate.eligibility(of: field, preferences: preferences) == nil,
              RequestGate.suggestionRejection(for: field) == nil, RequestGate.modelRejection(for: field) == nil else { return true }
        if case .asks = aboutMePurpose(of: field, facts: AboutMeFacts(preferences: preferences)) { return true }
        guard let backend = readyBackend(), backend.kind == .llama else { return true }
        // On its own: the first context in a field can take a while, and the usual read does not wait for this one.
        headStartTask = Task { [weak self] in
            guard let self else { return }
            let context = await self.contextIfEnabled(for: field)
            // Asked again, as in `streamCompletion`: a Shortcuts rewrite may have taken the model, and this would stop it.
            guard self.isCurrent(generation), self.readyBackend() === backend else { return }
            let request = self.completionRequest(for: field, context: context, backend: backend)
            self.headStart = HeadStart(request: request, backend: backend, stream: backend.complete(request))
        }
        return true
    }

    /// The model to ask, when one is ready. Only for a field that may get a suggestion: asking keeps the model in memory,
    /// and loads it again after it was unloaded for being idle (`InferenceService.backend`). Typing in a terminal or a
    /// password field must do neither.
    func readyBackend() -> CompletionBackend? {
        let ready = backend().flatMap { $0.isReady ? $0 : nil }
        modelCanStartEarly = ready?.kind == .llama
        return ready
    }

    /// The early answer when it was asked for with exactly this request; any other one is stopped.
    func takeHeadStart(for request: CompletionRequest, from backend: CompletionBackend) -> AsyncThrowingStream<String, Error>? {
        defer { dropHeadStart() }
        guard let headStart, headStart.backend === backend, headStart.request == request else { return nil }
        return headStart.stream
    }

    /// Letting go of a stream nobody reads stops its request.
    func dropHeadStart() {
        headStartTask?.cancel()
        headStartTask = nil
        headStart = nil
    }
}
