import AppKit
import Carbon.HIToolbox
import os

/// The text to rewrite and where the rewrite goes back to.
struct RewriteTarget {
    /// nil when no editable field was focused (e.g. text selected on a web page); the result is copied then.
    var field: FieldSnapshot?
    var pid: pid_t?
    var appName: String?
    var originalText: String
    /// True when the selection came from Accessibility rather than a synthetic ⌘C.
    var readFromAccessibility: Bool
}

/// Reads the selection for a rewrite and checks later that it is still there. The panel and the preset shortcuts share it.
@MainActor
final class RewriteTargetReader {
    enum Reading {
        case target(RewriteTarget)
        /// Nothing to rewrite, with the message to show at `anchor` (AppKit global coordinates).
        case refused(String, anchor: CGRect)
    }

    private let focus: FocusReading
    private let copier: RewriteSelectionCopier
    private let problem: @MainActor () -> String?
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Rewrite")

    /// - Parameter problem: why no model can rewrite right now; nil when one can.
    init(focus: FocusReading, copier: RewriteSelectionCopier, problem: @escaping @MainActor () -> String?) {
        self.focus = focus
        self.copier = copier
        self.problem = problem
    }

    func read() async -> Reading {
        let field = focus.requestedSnapshot()
        let anchor = field.flatMap(Self.caretAnchor(in:)) ?? RewriteSelectionGeometry.mouseRect

        if field?.isSecure == true || (field == nil && IsSecureEventInputEnabled()) {
            logger.debug("Rewrite refused: secure field")
            return .refused(tr("Rewriting is off in password fields"), anchor: anchor)
        }
        if let problem = problem() { return .refused(problem, anchor: anchor) }

        var text = field?.selectedText ?? ""
        let readFromAccessibility = !text.isBlank
        if !readFromAccessibility {
            text = await copier.copySelection() ?? ""
        }
        guard !text.isBlank else { return .refused(tr("Select some text first"), anchor: anchor) }
        guard text.count <= RewritePrompts.maxSelectionLength else {
            return .refused(tr("That’s a lot of text — select a shorter part"), anchor: anchor)
        }
        let frontmost = NSWorkspace.shared.frontmostApplication
        return .target(RewriteTarget(
            field: field,
            pid: field?.pid ?? frontmost?.processIdentifier,
            appName: field?.appName ?? frontmost?.localizedName,
            originalText: text,
            readFromAccessibility: readFromAccessibility
        ))
    }

    /// The field must still be focused with the same selection, or replacing would hit the wrong text.
    /// - Parameter samePlace: also compare the text before the selection. The same words can be selected elsewhere in the
    ///   field when no panel held the keyboard meanwhile.
    func isUnchanged(_ target: RewriteTarget, samePlace: Bool = false) -> Bool {
        guard let original = target.field, let current = focus.requestedSnapshot(),
              current.pid == original.pid, CFEqual(current.element, original.element), !current.isSecure
        else { return false }
        if samePlace, !TextRules.sameEnding(current.textBeforeCaret, original.textBeforeCaret) { return false }
        if target.readFromAccessibility {
            return current.selectedText == target.originalText
        }
        // The app does not expose its selection through Accessibility; the field is the best check we have.
        return current.selectedText.isEmpty || current.selectedText == target.originalText
    }

    static func caretAnchor(in field: FieldSnapshot) -> CGRect? {
        (field.caretRect ?? field.fieldFrame).map(CGRect.appKitRect(fromQuartz:))
    }
}

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
