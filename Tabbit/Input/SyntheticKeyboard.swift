import CoreGraphics
import Foundation

/// Marks the keyboard events Tabbit posts itself, so its own event tap can let them through untouched.
enum SyntheticEvent {
    /// "TABBIT" in ASCII, stored in `eventSourceUserData`.
    static let marker: Int64 = 0x5441_4242_4954

    static func tag(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
    }

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}

/// Virtual key codes (ANSI positions) for the keys Tabbit presses.
enum KeyCode {
    static let delete: CGKeyCode = 51
    static let ansiV: CGKeyCode = 9
}

/// Splits text into pieces small enough for `CGEvent.keyboardSetUnicodeString`, which many apps
/// truncate at 20 UTF-16 units. Grapheme clusters stay whole whenever they fit in one piece.
enum UnicodeChunker {
    static let maxUnitsPerEvent = 20

    static func chunks(_ text: String, maxUnits: Int = maxUnitsPerEvent) -> [[UniChar]] {
        precondition(maxUnits >= 2, "a chunk must fit a surrogate pair")
        var chunks: [[UniChar]] = []
        var current: [UniChar] = []

        func append(_ units: [UniChar]) {
            if current.count + units.count > maxUnits, !current.isEmpty {
                chunks.append(current)
                current = []
            }
            current += units
        }

        for character in text {
            let units = Array(character.utf16)
            if units.count <= maxUnits {
                append(units)
            } else {
                // An oversized cluster (long emoji sequence, stacked accents): split between scalars.
                for scalar in character.unicodeScalars { append(Array(String(scalar).utf16)) }
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}

/// Posts tagged keyboard events at the HID level, as if typed on the keyboard.
struct SyntheticKeyboard {
    /// A private source, so physically held modifiers (e.g. Shift) do not leak into our events.
    /// The source carries the marker too: CGEvent ignores a user-data write once the field is set.
    private let source: CGEventSource? = {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = SyntheticEvent.marker
        return source
    }()

    /// Types `text` as Unicode key events. Returns false if events could not be created.
    func type(_ text: String) -> Bool {
        for chunk in UnicodeChunker.chunks(text) {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else { return false }
            for event in [down, up] {
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                SyntheticEvent.tag(event)
                event.post(tap: .cghidEventTap)
            }
        }
        return true
    }

    /// Presses and releases a key `count` times.
    func press(_ keyCode: CGKeyCode, flags: CGEventFlags = [], count: Int = 1) -> Bool {
        for _ in 0..<max(0, count) {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
            else { return false }
            for event in [down, up] {
                event.flags = flags
                SyntheticEvent.tag(event)
                event.post(tap: .cghidEventTap)
            }
        }
        return true
    }
}
