import Foundation
import Observation

/// macOS's own grey suggestions ("Show inline predictive text" in System Settings › Keyboard). They appear in the
/// same place as Tabbit's, so the tour and Settings offer to turn them off.
@MainActor
@Observable
final class SystemPredictions {
    static let shared = SystemPredictions()

    /// Where the setting lives: the current user's global preferences.
    struct Store {
        var read: () -> Bool?
        /// nil removes the value, which gives macOS its default (on) back.
        var write: (Bool?) -> Void

        static let key = "NSAutomaticInlinePredictionEnabled"

        static let global = Store(
            read: {
                CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
                return CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication,
                                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool
            },
            write: { value in
                CFPreferencesSetValue(key as CFString, value as CFPropertyList?, kCFPreferencesAnyApplication,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            })
    }

    private(set) var areOff = false
    @ObservationIgnored private let store: Store

    init(store: Store = .global) {
        self.store = store
        refresh()
    }

    /// Reads the setting again: it can also change in System Settings.
    func refresh() {
        let off = store.read() == false
        if areOff != off { areOff = off }
    }

    func setOff(_ off: Bool) {
        store.write(off ? false : nil)
        refresh()
    }
}

/// The same words in the tour and in Settings.
enum SystemPredictionsCopy {
    static var title: String { tr("Turn off macOS’s own grey suggestions") }
    static var detail: String { tr("They show up in the same spot as \(Brand.name)’s and get in the way.") }
}
