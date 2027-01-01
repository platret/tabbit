import KeyboardShortcuts
import SwiftUI

struct KeyboardPage: View {
    @Bindable private var preferences = Preferences.shared

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: "Accepting Suggestions") {
                SettingsCard {
                    SettingsRow(title: "Accept next word", subtitle: "Takes the suggestion one word at a time.") {
                        KeyComboRecorder(combo: acceptKeyBinding(.word), defaultCombo: .tab,
                                         accessibilityName: "Accept next word")
                    }
                    CardDivider()
                    SettingsRow(title: "Accept full completion", subtitle: "Takes the whole suggestion at once.") {
                        KeyComboRecorder(combo: acceptKeyBinding(.all), defaultCombo: .grave,
                                         accessibilityName: "Accept full completion")
                    }
                    CardDivider()
                    SettingsRow(title: "Undo last accept",
                                subtitle: "Takes back what you just accepted and shows it as a suggestion again. Works only right after accepting.") {
                        KeyComboRecorder(combo: acceptKeyBinding(.undo), defaultCombo: .escape,
                                         accessibilityName: "Undo last accept")
                    }
                    CardDivider()
                    SettingsToggleRow(title: "Accept with arrow keys",
                                      subtitle: "→ takes the rest of the sentence, ⌥→ takes one word, when the suggestion is at the end of a line.",
                                      isOn: $preferences.acceptWithArrowKeys)
                    CardDivider()
                    SettingsToggleRow(title: "Numbered word choices",
                                      subtitle: "Pause to see the likeliest next words. Type a word’s number to take it. Works with the models \(Brand.name) downloads.",
                                      isOn: $preferences.showWordChoices)
                    CardDivider()
                    SettingsToggleRow(title: "Synonyms for a selected word",
                                      subtitle: "Select a word you wrote to see others that fit. Type a number to swap it.",
                                      isOn: $preferences.showSynonyms)
                }
            }

            SettingsSection(title: "Turning Suggestions On and Off") {
                SettingsCard {
                    SettingsRow(title: "Toggle suggestions everywhere",
                                subtitle: "Switches suggestions on or off in every app.") {
                        ShortcutRecorder(name: .toggleGlobally, presets: preferences.rewritePresets)
                    }
                    CardDivider()
                    SettingsRow(title: "Toggle suggestions in the current app",
                                subtitle: "Adds the frontmost app to the blocklist, or takes it off again.") {
                        ShortcutRecorder(name: .toggleCurrentApp, presets: preferences.rewritePresets)
                    }
                }
            }

            SettingsSection(title: "Rewriting") {
                SettingsCard {
                    SettingsRow(title: "Rewrite selected text",
                                subtitle: "Opens rewrites of the selection in other tones or languages, right from the keyboard.") {
                        ShortcutRecorder(name: .rewriteSelection, presets: preferences.rewritePresets)
                    }
                }
            }

            HStack(spacing: 16) {
                Text("Click a shortcut, then press the new keys. Esc cancels. Delete clears a shortcut, or restores the default of an accept or undo key.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Restore Defaults", action: restoreDefaults)
                    .buttonStyle(.soft)
            }
            .padding(.horizontal, Theme.rowHorizontalPadding)
        }
    }

    private func acceptKeyBinding(_ slot: AcceptKeySlot) -> Binding<KeyCombo> {
        Binding(
            get: { currentKeys[slot] },
            set: { newValue in
                let keys = currentKeys.assigning(newValue, to: slot)
                preferences.acceptWordKey = keys.word
                preferences.acceptAllKey = keys.all
                preferences.undoKey = keys.undo
            })
    }

    private var currentKeys: AcceptKeys {
        AcceptKeys(word: preferences.acceptWordKey, all: preferences.acceptAllKey, undo: preferences.undoKey)
    }

    private func restoreDefaults() {
        preferences.resetKeyboard()
        KeyboardShortcuts.reset(.toggleGlobally, .toggleCurrentApp, .rewriteSelection)
    }
}

enum AcceptKeySlot: CaseIterable { case word, all, undo }

/// The keys the event tap handles: the two accept keys and the undo key. Giving one slot another slot's key
/// swaps them, so the keys always stay distinct.
struct AcceptKeys: Equatable {
    var word: KeyCombo
    var all: KeyCombo
    var undo: KeyCombo = .escape

    subscript(slot: AcceptKeySlot) -> KeyCombo {
        get {
            switch slot {
            case .word: return word
            case .all: return all
            case .undo: return undo
            }
        }
        set {
            switch slot {
            case .word: word = newValue
            case .all: all = newValue
            case .undo: undo = newValue
            }
        }
    }

    func assigning(_ combo: KeyCombo, to slot: AcceptKeySlot) -> AcceptKeys {
        var result = self
        let previous = self[slot]
        for other in AcceptKeySlot.allCases where other != slot && self[other] == combo {
            result[other] = previous
        }
        result[slot] = combo
        return result
    }
}

#Preview("Keyboard") {
    KeyboardPage()
        .frame(width: 620, height: 560)
        .background(Theme.canvas)
}
