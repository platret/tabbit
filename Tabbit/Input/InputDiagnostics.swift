import CoreGraphics
import Foundation

/// One-line descriptions of a field snapshot for debugging. Never includes user text:
/// only the app, lengths, rects and flags.
enum InputDiagnostics {
    static func describe(_ snapshot: FieldSnapshot?) -> String {
        guard let snapshot else { return "no editable field" }
        let parts = [
            "app=\(snapshot.appBundleID)",
            "pid=\(snapshot.pid)",
            "secure=\(snapshot.isSecure)",
            "before=\(snapshot.textBeforeCaret.utf16.count)",
            "selected=\(snapshot.selectedText.utf16.count)",
            "after=\(snapshot.textAfterCaret.utf16.count)",
            "lineEnd=\(snapshot.isCaretAtLineEnd)",
            "caret=\(format(snapshot.caretRect))",
            "source=\(snapshot.caretRect == nil ? "none" : snapshot.caretSource.rawValue)",
            "field=\(format(snapshot.fieldFrame))",
            "font=\(snapshot.fontSize.map { String(format: "%.1f", $0) } ?? "nil")",
            "web=\(snapshot.browserHost != nil)",
            "windowTitle=\(snapshot.windowTitle != nil)",
        ]
        return parts.joined(separator: " ")
    }

    private static func format(_ rect: CGRect?) -> String {
        guard let rect else { return "nil" }
        return String(format: "(%.0f,%.0f %.0fx%.0f)", rect.minX, rect.minY, rect.width, rect.height)
    }
}
