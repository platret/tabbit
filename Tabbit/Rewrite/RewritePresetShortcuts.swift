import KeyboardShortcuts
import SwiftUI

extension RewritePreset.ID {
    /// The global shortcut that runs this preset. KeyboardShortcuts stores the keys under this name, which must not
    /// contain a dot ("custom.<UUID>" does).
    var shortcutName: KeyboardShortcuts.Name {
        .init("rewritePreset-" + rawValue.replacingOccurrences(of: ".", with: "-"))
    }
}

/// Listens for the shortcuts of all presets, hidden ones too, and keeps up with the list. A deleted preset's shortcut goes.
@MainActor
final class RewritePresetShortcuts {
    /// What it does to KeyboardShortcuts, so tests never touch the real global shortcuts.
    struct Actions {
        var listen: @MainActor (RewritePreset.ID, @escaping @MainActor () -> Void) -> Void
        var ignore: @MainActor (RewritePreset.ID) -> Void
        var clear: @MainActor (RewritePreset.ID) -> Void

        static let live = Actions(
            listen: { id, action in KeyboardShortcuts.onKeyUp(for: id.shortcutName) { action() } },
            ignore: { KeyboardShortcuts.removeHandler(for: $0.shortcutName) },
            clear: { KeyboardShortcuts.setShortcut(nil, for: $0.shortcutName) }
        )
    }

    private let preferences: Preferences
    private let actions: Actions
    private var onPress: (@MainActor (RewritePreset) -> Void)?
    private var known: Set<RewritePreset.ID> = []

    init(preferences: Preferences, actions: Actions = .live) {
        self.preferences = preferences
        self.actions = actions
    }

    func start(onPress: @escaping @MainActor (RewritePreset) -> Void) {
        stop()
        self.onPress = onPress
        observe()
    }

    func stop() {
        onPress = nil
        known.forEach(actions.ignore)
        known = []
    }

    /// Observation fires once, so every change registers the next one.
    private func observe() {
        guard onPress != nil else { return }
        let ids = withObservationTracking {
            Set(preferences.rewritePresets.map(\.id))
        } onChange: {
            Task { @MainActor [weak self] in self?.observe() }
        }
        for id in known.subtracting(ids) {
            actions.ignore(id)
            actions.clear(id)
        }
        for id in ids.subtracting(known) {
            actions.listen(id) { [weak self] in self?.pressed(id) }
        }
        known = ids
    }

    /// The preset as it is now: its prompt may have changed since the shortcut was recorded.
    private func pressed(_ id: RewritePreset.ID) {
        guard let preset = preferences.rewritePresets.first(where: { $0.id == id }) else { return }
        onPress?(preset)
    }
}

/// Finds out what already uses a shortcut, so one key never does two things.
enum ShortcutConflicts {
    struct Use: Equatable {
        var name: KeyboardShortcuts.Name
        var title: String
    }

    /// Everything in Tabbit with a recorded shortcut.
    static func uses(presets: [RewritePreset]) -> [Use] {
        [
            Use(name: .toggleGlobally, title: tr("Toggle suggestions everywhere")),
            Use(name: .toggleCurrentApp, title: tr("Toggle suggestions in the current app")),
            Use(name: .rewriteSelection, title: tr("Rewrite selected text")),
        ] + presets.map { Use(name: $0.id.shortcutName, title: $0.name) }
    }

    /// The title of what uses `shortcut`, other than `name` itself.
    static func title(using shortcut: KeyboardShortcuts.Shortcut, except name: KeyboardShortcuts.Name, in uses: [Use],
                      current: (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut?) -> String? {
        uses.first { $0.name != name && current($0.name) == shortcut }?.title
    }
}

/// KeyboardShortcuts' recorder at the size of the other trailing controls. Refuses a shortcut Tabbit already uses.
struct ShortcutRecorder: View {
    var name: KeyboardShortcuts.Name
    var presets: [RewritePreset]
    var width: CGFloat = 150

    var body: some View {
        KeyboardShortcuts.Recorder(for: name)
            .shortcutValidation { shortcut in
                let taken = ShortcutConflicts.title(using: shortcut, except: name, in: ShortcutConflicts.uses(presets: presets),
                                                    current: { KeyboardShortcuts.getShortcut(for: $0) })
                return taken.map { .disallow(reason: tr("“\($0)” already uses this shortcut.")) } ?? .allow
            }
            .frame(width: width)
    }
}
