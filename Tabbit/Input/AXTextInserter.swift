import AppKit
import ApplicationServices
import os

/// Puts text into the focused field of another app.
///
/// Native apps get an Accessibility edit that is verified by re-reading the field, because many apps
/// report success and do nothing. Otherwise text is typed as Unicode key events, and as a last resort
/// pasted with ⌘V while the user's clipboard is saved and restored.
@MainActor
final class AXTextInserter: TextInserting {
    /// How long the pasted text stays on the pasteboard before the user's clipboard comes back.
    static let pasteboardRestoreDelay: TimeInterval = 0.5
    /// How long posted key events are assumed to be still on their way to the target app.
    static let keyEventDeliveryWindow: TimeInterval = 0.25

    private let apps: RunningAppRegistry
    private let pasteboard: NSPasteboard
    private let keyboard = SyntheticKeyboard()
    private var memory = InsertionMethodMemory()
    private var lastKeyEventPostTime: TimeInterval = -.infinity
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Input")

    init(apps: RunningAppRegistry? = nil, pasteboard: NSPasteboard = .general) {
        self.apps = apps ?? .shared
        self.pasteboard = pasteboard
    }

    @discardableResult
    func insert(_ text: String, into field: FieldSnapshot) -> Bool {
        guard !field.isSecure else { return false }
        guard !text.isEmpty else { return true }
        return put(text, into: field)
    }

    @discardableResult
    func deleteBackward(_ count: Int, in field: FieldSnapshot) -> Bool {
        guard !field.isSecure else { return false }
        guard count > 0 else { return true }
        return pressKey(KeyCode.delete, count: count)
    }

    @discardableResult
    func replaceSelection(with text: String, in field: FieldSnapshot) -> Bool {
        guard !field.isSecure else { return false }
        guard text.isEmpty else { return put(text, into: field) }
        // Deleting the selection: set it to "" through Accessibility, or press Delete (typing "" does nothing).
        if methods(for: text, in: field).first == .accessibility,
           setSelectedTextVerified(text, in: field) != .unchanged {
            return true
        }
        return field.selectedText.isEmpty || pressKey(KeyCode.delete)
    }

    // MARK: Strategy

    /// Every method replaces the current selection, so insertion and replacement share this path.
    private func put(_ text: String, into field: FieldSnapshot) -> Bool {
        for method in methods(for: text, in: field) {
            switch method {
            case .accessibility:
                if setSelectedTextVerified(text, in: field) != .unchanged { return true }
            case .typing:
                if keyboard.type(text) {
                    lastKeyEventPostTime = ProcessInfo.processInfo.systemUptime
                    return true
                }
            case .paste:
                if paste(text) { return true }
            }
        }
        logger.error("Every insertion method failed")
        return false
    }

    private func methods(for text: String, in field: FieldSnapshot) -> [InsertionMethod] {
        let inFlight = ProcessInfo.processInfo.systemUptime - lastKeyEventPostTime < Self.keyEventDeliveryWindow
        return memory.methods(
            bundleID: field.appBundleID, family: apps.family(for: field.pid), text: text, keyEventsInFlight: inFlight)
    }

    private func pressKey(_ keyCode: CGKeyCode, flags: CGEventFlags = [], count: Int = 1) -> Bool {
        guard keyboard.press(keyCode, flags: flags, count: count) else { return false }
        lastKeyEventPostTime = ProcessInfo.processInfo.systemUptime
        return true
    }

    /// Sets `AXSelectedText` and checks the field afterwards. `.unchanged` means "fall back to the next method".
    private func setSelectedTextVerified(_ text: String, in field: FieldSnapshot) -> InsertionOutcome {
        let element = AXElement(raw: field.element)
        guard let before = Self.textState(of: element) else {
            // Without a readable state the edit cannot be verified, so this app gets typed text from now on.
            memory.recordAccessibility(.unchanged, bundleID: field.appBundleID)
            return .unchanged
        }
        guard element.set(kAXSelectedTextAttribute, to: text as CFString) == .success else {
            memory.recordAccessibility(.unchanged, bundleID: field.appBundleID)
            return .unchanged
        }
        // The call succeeded but the field can no longer be read: trust the app rather than risk a duplicate.
        guard let after = Self.textState(of: element) else { return .applied }
        let outcome = InsertionOutcome(before: before, after: after, insertedLength: (text as NSString).length)
        memory.recordAccessibility(outcome, bundleID: field.appBundleID)
        if outcome == .unchanged {
            logger.info("Accessibility insert was ignored by \(field.appBundleID, privacy: .public); typing instead")
        }
        return outcome
    }

    private static func textState(of element: AXElement) -> FieldTextState? {
        let values = element.values([kAXNumberOfCharactersAttribute, kAXSelectedTextRangeAttribute])
        guard let length = AXCast.int(values[kAXNumberOfCharactersAttribute]),
              let selection = AXCast.range(values[kAXSelectedTextRangeAttribute])
        else { return nil }
        return FieldTextState(length: length, selection: selection)
    }

    // MARK: Paste

    private func paste(_ text: String) -> Bool {
        let saved = PasteboardSnapshot(of: pasteboard)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: .transient)
        item.setData(Data(), forType: .autoGenerated)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            saved.restore(to: pasteboard)
            return false
        }
        let ourChangeCount = pasteboard.changeCount
        let vKey = KeyboardLayout.currentKeyCode(typing: "v") ?? KeyCode.ansiV
        let pressed = pressKey(vKey, flags: .maskCommand)

        // The target app reads the pasteboard when it handles ⌘V, so restore a little later.
        // If the user copied something in the meantime, leave their new clipboard alone.
        let pasteboard = pasteboard
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pasteboardRestoreDelay) {
            if pasteboard.changeCount == ourChangeCount { saved.restore(to: pasteboard) }
        }
        return pressed
    }
}
