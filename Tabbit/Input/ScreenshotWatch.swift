import AppKit
import Carbon.HIToolbox

/// Knows when the user is taking a screenshot with the macOS shortcuts, so that what Tabbit shows stays in the picture.
///
/// macOS does not say whether a screenshot really started, so this only holds input back: a click or Space it took is
/// remembered (`missedInput`) until the field was seen unchanged (`settle`) or everything on screen was dropped (`end`).
struct ScreenshotWatch {
    enum KeyRole {
        case shortcut
        /// Space, Esc or Return meant for the screenshot.
        case followUp
        /// Not for the screenshot, which is over with it.
        case ordinary
    }

    private enum Phase {
        case idle
        /// ⌘⇧4: the crosshair is up until a drag or click ends, or Esc.
        case area
        /// ⌘⇧5: the toolbar is up, for any number of clicks.
        case toolbar
        /// The picture is being taken.
        case finishing
    }

    /// How long a crosshair or toolbar nobody touches counts as being up.
    static let patience: TimeInterval = 30
    /// How long after its last click or key the picture may still be taken.
    static let finish: TimeInterval = 0.5

    /// Something was held back that may have changed the field after all.
    private(set) var missedInput = false
    /// A left click was among it.
    private(set) var missedClick = false

    private var phase = Phase.idle
    private var deadline = Date.distantPast
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    private var isOn: Bool { phase != .idle && now() < deadline }
    /// The crosshair or toolbar is still up, as far as we know.
    var isWaiting: Bool { isOn && phase != .finishing }

    /// A screenshot is going on, or the field was not looked at since.
    var isHolding: Bool { isOn || missedInput }

    mutating func role(of key: KeyStroke) -> KeyRole {
        if let phase = Self.phase(startedBy: key) {
            enter(phase)
            return .shortcut
        }
        if isWaiting, !key.modifiers.contains(.command) {
            if key.keyCode == UInt16(kVK_Space) {
                missedInput = true
                enter(phase)
                return .followUp
            }
            if key.keyCode == KeyClassifier.escapeKeyCode || (phase == .toolbar && KeyClassifier.endsLine(key)) {
                missedInput = true
                enter(.finishing)
                return .followUp
            }
        }
        phase = .idle
        return .ordinary
    }

    /// A click, scroll, app switch or change of window. True when it belongs to the screenshot.
    mutating func takesCaretMove() -> Bool {
        guard isOn else { return false }
        missedInput = true
        if isWaiting { enter(phase) }
        return true
    }

    /// The left click `takesCaretMove` was just asked about.
    mutating func takesClick() -> Bool {
        guard isOn else { return false }
        missedClick = true
        return true
    }

    /// The end of a left click or drag. With the crosshair up it takes the picture. Also the end of one that was held
    /// back and outlasted the screenshot.
    mutating func takesMouseUp() -> Bool {
        guard isOn || missedClick else { return false }
        if phase == .area, missedClick { enter(.finishing) }
        return true
    }

    /// The field is as it was: what was held back did not reach it.
    mutating func settle() {
        missedInput = false
        missedClick = false
    }

    mutating func end() {
        phase = .idle
        settle()
    }

    /// Whether `field` still looks as it did in `earlier`, so what is shown for it still fits.
    static func isUnchanged(_ field: FieldSnapshot, since earlier: FieldSnapshot) -> Bool {
        guard field.pid == earlier.pid, CFEqual(field.element, earlier.element), field.isSecure == earlier.isSecure,
              field.selectedText == earlier.selectedText,
              TextRules.sameEnding(field.textBeforeCaret, earlier.textBeforeCaret) else { return false }
        guard let earlierCaret = earlier.caretRect else { return true }
        // Scrolled out of view.
        guard let caret = field.caretRect else { return false }
        return abs(caret.minX - earlierCaret.minX) <= 2 && abs(caret.minY - earlierCaret.minY) <= 2
    }

    private mutating func enter(_ phase: Phase) {
        self.phase = phase
        deadline = now().addingTimeInterval(phase == .finishing ? Self.finish : Self.patience)
    }

    /// ⌘⇧3 to ⌘⇧6 by key position, also with ⌃ (to the clipboard).
    private static func phase(startedBy key: KeyStroke) -> Phase? {
        let modifiers = key.modifiers.intersection([.command, .shift, .control, .option])
        guard modifiers.subtracting(.control) == [.command, .shift] else { return nil }
        switch Int(key.keyCode) {
        case kVK_ANSI_3, kVK_ANSI_6: return .finishing
        case kVK_ANSI_4: return .area
        case kVK_ANSI_5: return .toolbar
        default: return nil
        }
    }
}
