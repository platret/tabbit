import Carbon.HIToolbox
import CoreGraphics

/// Maps characters to virtual key codes for the user's keyboard layout, so ⌘V is pressed as "V"
/// even on Dvorak, AZERTY and friends.
enum KeyboardLayout {
    /// First key code (0…127) that types `character` without modifiers, according to `translate`.
    static func keyCode(typing character: String, translate: (CGKeyCode) -> String?) -> CGKeyCode? {
        (0..<128).lazy.map { CGKeyCode($0) }.first { translate($0)?.lowercased() == character.lowercased() }
    }

    /// Looks in the current layout first, then in the ASCII-capable layout macOS uses for shortcuts
    /// when the current one is non-Latin (Russian, Greek…).
    @MainActor
    static func currentKeyCode(typing character: String) -> CGKeyCode? {
        let sources = [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()]
        for source in sources.compactMap({ $0?.takeRetainedValue() }) {
            guard let layout = layoutData(of: source) else { continue }
            if let code = keyCode(typing: character, translate: { characters(for: $0, layout: layout) }) {
                return code
            }
        }
        return nil
    }

    /// An input method (Pinyin, Japanese) turns what is typed into text itself, instead of a plain layout. Main thread only.
    static var isInputMethodActive: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let type = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        return !CFEqual(Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue(), kTISTypeKeyboardLayout)
    }

    private static func layoutData(of source: TISInputSource) -> Data? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }

    private static func characters(for keyCode: CGKeyCode, layout: Data) -> String? {
        layout.withUnsafeBytes { buffer -> String? in
            guard let base = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var units = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                base, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState, units.count, &length, &units)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: units, count: length)
        }
    }
}
