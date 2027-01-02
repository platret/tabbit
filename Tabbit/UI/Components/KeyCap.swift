import AppKit
import Carbon.HIToolbox
import SwiftUI

/// One keyboard key drawn as a cap, e.g. "Tab", "`" or "⌥".
struct KeyCap: View {
    var label: String

    init(_ label: String) {
        self.label = label
    }

    var body: some View {
        Text(label)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 24)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.control)
                    .shadow(color: .black.opacity(0.25), radius: 0, x: 0, y: 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Theme.cardStroke)
            }
    }
}

/// A row of caps for a key combination.
struct KeyCapGroup: View {
    var labels: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                KeyCap(label)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(labels.joined(separator: " "))
    }
}

/// Turns a `KeyCombo` into the labels drawn on key caps.
enum KeyComboFormatter {
    /// Converts a virtual key code to the character it types on the current layout (nil when it types none).
    typealias CharacterLookup = (UInt16) -> String?

    static func capLabels(for combo: KeyCombo, character: CharacterLookup = currentLayoutCharacter) -> [String] {
        modifierLabels(combo.modifierFlags) + [keyLabel(combo.keyCode, character: character)]
    }

    static func modifierLabels(_ flags: NSEvent.ModifierFlags) -> [String] {
        var labels: [String] = []
        if flags.contains(.control) { labels.append("⌃") }
        if flags.contains(.option) { labels.append("⌥") }
        if flags.contains(.shift) { labels.append("⇧") }
        if flags.contains(.command) { labels.append("⌘") }
        return labels
    }

    static func keyLabel(_ keyCode: UInt16, character: CharacterLookup = currentLayoutCharacter) -> String {
        if let name = namedKeys[Int(keyCode)] { return name }
        if let typed = character(keyCode), !typed.isEmpty { return typed.uppercased() }
        return tr("Key \(keyCode)")
    }

    private static let namedKeys: [Int: String] = [
        kVK_Tab: "Tab", kVK_Space: "Space", kVK_Return: "Return", kVK_Escape: "Esc",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "Home", kVK_End: "End",
        kVK_PageUp: "Page Up", kVK_PageDown: "Page Down", kVK_ANSI_KeypadEnter: "Enter",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    /// The character a key types on the current keyboard layout, without modifiers.
    static func currentLayoutCharacter(_ keyCode: UInt16) -> String? {
        guard
            let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let layoutPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPointer).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }

        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState,
                                        characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return nil }
            let string = String(utf16CodeUnits: characters, count: length)
            return string.trimmingCharacters(in: .controlCharacters).isEmpty ? nil : string
        }
    }
}

#Preview("Key caps") {
    HStack(spacing: 16) {
        KeyCap("Tab")
        KeyCap("`")
        KeyCapGroup(labels: ["⌥", "`"])
    }
    .padding()
}
