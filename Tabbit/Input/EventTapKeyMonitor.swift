import AppKit
import Carbon.HIToolbox
import os

/// Watches every key press system-wide with a CGEvent tap and lets the engine swallow accept keys.
///
/// The tap is an active (`.defaultTap`) session tap at the head of the queue, so `onKey` can eat a key.
/// Its run loop source lives on the main run loop, so `onKey` runs synchronously on the main thread and
/// must decide in a few milliseconds. Mouse clicks and scrolls are only observed, never held back.
@MainActor
final class EventTapKeyMonitor: KeyMonitoring {
    var onKey: ((KeyStroke) -> KeyDecision)?
    var onCaretMayHaveMoved: (() -> Void)?
    private(set) var isRunning = false

    private let isSecureInputEnabled: () -> Bool
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var activationObserver: NSObjectProtocol?
    private var caretNotificationPending = false
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Input")

    init(isSecureInputEnabled: @escaping () -> Bool = { IsSecureEventInputEnabled() }) {
        self.isSecureInputEnabled = isSecureInputEnabled
    }

    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: EventRoute.eventMask,
            callback: eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            logger.error("Could not create the event tap; Accessibility or Input Monitoring is missing")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onCaretMayHaveMoved?() }
        }
        isRunning = true
        logger.info("Event tap started")
        return true
    }

    func stop() {
        guard isRunning else { return }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        tap = nil
        runLoopSource = nil
        activationObserver = nil
        isRunning = false
        logger.info("Event tap stopped")
    }

    /// Returns true to let the event through, false to swallow it.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let route = EventRoute(
            type: type,
            isSynthetic: SyntheticEvent.isSynthetic(event),
            isSecureInputEnabled: type == .keyDown && isSecureInputEnabled())
        switch route {
        case .reenableTap:
            // macOS turns slow taps off; turn ours straight back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            logger.notice("Event tap was disabled by the system and has been re-enabled")
            return true
        case .key:
            guard let onKey else { return true }
            return onKey(KeyStroke(event: event)) == .passThrough
        case .caretMayHaveMoved:
            scheduleCaretNotification()
            return true
        case .ignore:
            return true
        }
    }

    /// Delivered on the next main-queue turn so the tap returns at once; bursts (scrolling) coalesce into one call.
    private func scheduleCaretNotification() {
        guard !caretNotificationPending else { return }
        caretNotificationPending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.caretNotificationPending = false
                self.onCaretMayHaveMoved?()
            }
        }
    }
}

private func eventTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<EventTapKeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    // The tap's run loop source is on the main run loop, so this callback runs on the main thread.
    let passThrough = MainActor.assumeIsolated { monitor.handle(type, event) }
    return passThrough ? Unmanaged.passUnretained(event) : nil
}

/// What the tap does with one event. Pure, so the filtering rules are unit-testable.
enum EventRoute: Equatable {
    case reenableTap
    /// Ask the engine whether to swallow this key.
    case key
    /// Notify that the caret may have moved; always pass the event through.
    case caretMayHaveMoved
    /// Pass through without telling anyone.
    case ignore

    static let observedTypes: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]

    static var eventMask: CGEventMask {
        observedTypes.reduce(0) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }

    init(type: CGEventType, isSynthetic: Bool, isSecureInputEnabled: Bool) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            self = .reenableTap
        case .keyDown:
            // Our own typing must not trigger suggestions, and secure input (password prompts) is off-limits.
            self = isSynthetic || isSecureInputEnabled ? .ignore : .key
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            self = .caretMayHaveMoved
        default:
            self = .ignore
        }
    }
}

extension KeyStroke {
    /// Reads a key-down event. Characters come from the event itself, so they follow the active layout.
    init(event: CGEvent) {
        var length = 0
        var units = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        self.init(
            keyCode: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
            characters: length > 0 ? String(utf16CodeUnits: units, count: length) : nil,
            modifiers: NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
                .intersection(.deviceIndependentFlagsMask),
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
    }
}
