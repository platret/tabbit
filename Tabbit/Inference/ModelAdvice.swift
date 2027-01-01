import Foundation

/// Which model suits this Mac, by its memory. Measured on 24 texts (M5 Pro, pull request 43): Gemma 4 E2B Base gets
/// 44.6 % of next words right in 82 ms and peaks at 3.9 GB, E4B Base 47.1 % in 107 ms at 5.8 GB, the chat model E2B
/// (recommended up to 0.6.0) 39.6 % in 92 ms.
struct ModelAdvice: Equatable {
    /// Room for the bigger model and the one Rewrite loads next to it (about 9 GB together) with most memory left over.
    static let biggerModelMemory = 24
    static let biggerModelID = "gemma-4-e4b-base"
    /// Under this many GB the recommended model can slow the Mac down.
    static let smallMemory = 12
    /// The smallest download (0.8 GB), and the least memory.
    static let lighterModelID = "gemma-3-1b"

    /// The Mac's memory in GB, as "About This Mac" counts it.
    let memory: Int

    init(memoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        memory = Int((Double(memoryBytes) / 1_073_741_824).rounded())
    }

    static let current = ModelAdvice()

    /// Small for everyone: it is faster, and the bigger one is only a little better.
    var recommendedID: String { ModelCatalog.defaultModelID }

    /// Offered next to it when there is room; nil on Macs with less memory.
    var biggerID: String? { memory >= Self.biggerModelMemory ? Self.biggerModelID : nil }

    /// Offered next to it on a small Mac without Apple Intelligence, which would otherwise have no lighter choice.
    func lighterID(appleIsAvailable: Bool) -> String? {
        memory < Self.smallMemory && !appleIsAvailable ? Self.lighterModelID : nil
    }

    /// The line under the choices in the welcome tour.
    func note(appleIsAvailable: Bool) -> String {
        let name = ModelCatalog.entry(for: recommendedID)?.name ?? ""
        if biggerID != nil {
            return "Your Mac has \(memory) GB of memory, enough for both. E2B is faster, E4B guesses a little better."
        }
        if memory < Self.smallMemory {
            let lighter = lighterID(appleIsAvailable: appleIsAvailable).flatMap(ModelCatalog.entry(for:))?.name
            let wayOut = "take \(lighter ?? "Apple Intelligence")"
            return "Your Mac has \(memory) GB of memory, and \(name) uses about 4 GB while you write. If your Mac gets slow, \(wayOut)."
        }
        return "Your Mac has \(memory) GB of memory. \(name) suits it best: it uses about 4 GB while you write."
    }
}

/// Tells people who set Tabbit up with the old recommended model, once, that there is a better one. Nothing is
/// downloaded without a click.
@MainActor
enum ModelUpgrade {
    static let title = "There’s a better model for your suggestions"

    /// The model to offer, or nil: only while suggestions come from the old recommended model.
    static func offer(preferences: Preferences, store: ModelStore) -> ModelEntry? {
        guard preferences.hasCompletedOnboarding, !preferences.hasDismissedModelUpgrade, preferences.provider == .llama,
              store.selectedID == ModelCatalog.rewriteModelID, store.state(for: store.selectedID) == .installed
        else { return nil }
        return store.entry(for: ModelCatalog.defaultModelID)
    }

    static func detail(for model: ModelEntry) -> String {
        "\(model.name) guessed 13 % more next words right than your model in our test. The old one stays for Rewrite."
    }
}
