import AppKit

/// Reads suggestions out for people who use VoiceOver: the grey text is drawn over other apps, where VoiceOver
/// never looks. Says nothing while VoiceOver is off.
@MainActor
final class SuggestionAnnouncer {
    private let isVoiceOverOn: @MainActor () -> Bool
    private let delay: Duration
    private let say: @MainActor (String, NSWindow) -> Void
    /// The text waiting to be read, or read last while the same suggestion is up.
    private var current: String?
    private var waiting: Task<Void, Never>?

    /// - Parameter delay: How long a suggestion has to stand still, so it does not talk over someone typing.
    init(isVoiceOverOn: @escaping @MainActor () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled },
         delay: Duration = .milliseconds(500),
         say: @escaping @MainActor (String, NSWindow) -> Void = SuggestionAnnouncer.post) {
        self.isVoiceOverOn = isVoiceOverOn
        self.delay = delay
        self.say = say
    }

    /// Call on every draw; the same text again is not read twice.
    func suggestionShown(_ text: String, from window: NSWindow) {
        guard isVoiceOverOn() else { return cancel() }
        guard text != current else { return }
        cancel()
        current = text
        waiting = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.say(text, window)
        }
    }

    func cancel() {
        waiting?.cancel()
        waiting = nil
        current = nil
    }

    static func post(_ text: String, from window: NSWindow) {
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}
