import Foundation

/// Ways of putting text into another app, from most to least precise.
enum InsertionMethod: Equatable {
    /// Set `AXSelectedText`, then verify the field really changed.
    case accessibility
    /// Post Unicode key events.
    case typing
    /// Put the text on the pasteboard, press ⌘V, restore the pasteboard.
    case paste
}

/// Length and selection of a field, enough to tell whether an Accessibility edit took effect.
struct FieldTextState: Equatable {
    var length: Int
    var selection: Range<Int>
}

enum InsertionOutcome: Equatable {
    /// The field changed exactly as an insertion of the text would.
    case applied
    /// Nothing changed: the app accepted the call but ignored it.
    case unchanged
    /// Something changed, but not as expected (the app reformatted or autocorrected). Do not retry.
    case unexpected

    /// Compares the field before and after replacing its selection with `insertedLength` UTF-16 units.
    init(before: FieldTextState, after: FieldTextState, insertedLength: Int) {
        let caret = before.selection.lowerBound + insertedLength
        let expectedLength = before.length - before.selection.count + insertedLength
        if after.length == expectedLength, after.selection == caret..<caret {
            self = .applied
        } else if after == before {
            self = .unchanged
        } else {
            self = .unexpected
        }
    }
}

/// Remembers, per app, whether Accessibility edits work, and orders the methods to try.
struct InsertionMethodMemory {
    private var accessibilityIgnoredBy: Set<String> = []

    /// Chromium applies AX edits asynchronously, so a check right after the call cannot tell "ignored" from
    /// "not yet": falling back would type the text twice. Those apps always get typed text.
    /// Text with line breaks is pasted rather than typed, because a typed Return sends the message in chat apps.
    /// While our own key events may still be queued (e.g. Deletes for a typo fix), an Accessibility edit
    /// could overtake them, so the text joins the same event stream instead.
    func methods(
        bundleID: String, family: AppFamily, text: String, keyEventsInFlight: Bool = false
    ) -> [InsertionMethod] {
        var methods: [InsertionMethod] = []
        if family == .native, !keyEventsInFlight, !accessibilityIgnoredBy.contains(bundleID) {
            methods.append(.accessibility)
        }
        if !text.contains(where: \.isNewline) { methods.append(.typing) }
        methods.append(.paste)
        return methods
    }

    mutating func recordAccessibility(_ outcome: InsertionOutcome, bundleID: String) {
        switch outcome {
        case .applied: accessibilityIgnoredBy.remove(bundleID)
        case .unchanged: accessibilityIgnoredBy.insert(bundleID)
        case .unexpected: break
        }
    }
}
