import Foundation
import Observation
import Sparkle
import os

/// Sparkle, wrapped for SwiftUI. One shared instance: create it at launch so scheduled checks run.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    /// False when the build has no update signing key (local and CI builds); update checks are then unavailable.
    let isConfigured: Bool
    private(set) var canCheckForUpdates = false

    var automaticallyChecksForUpdates: Bool {
        get {
            access(keyPath: \.automaticallyChecksForUpdates)
            return controller.updater.automaticallyChecksForUpdates
        }
        set {
            withMutation(keyPath: \.automaticallyChecksForUpdates) {
                controller.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    init(bundle: Bundle = .main) {
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        isConfigured = Self.hasSigningKey(bundle)

        guard isConfigured else {
            Logger.settingsUI.info("Updates disabled: this build has no SUPublicEDKey")
            return
        }
        controller.startUpdater()
        canCheckForUpdates = controller.updater.canCheckForUpdates
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] updater, _ in
            let canCheck = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheckForUpdates = canCheck }
        }
    }

    func checkForUpdates() {
        guard isConfigured else { return }
        controller.checkForUpdates(nil)
    }

    static func hasSigningKey(_ bundle: Bundle) -> Bool {
        let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return !key.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
