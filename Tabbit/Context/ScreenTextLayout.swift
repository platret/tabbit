import CoreGraphics
import Foundation

/// A line of text recognised on screen. `frame` is in Quartz global coordinates (top-left origin).
struct RecognizedLine: Equatable, Sendable {
    var text: String
    var frame: CGRect
}

/// Turns recognised lines into reading-ordered text around the focused field.
enum ScreenTextLayout {
    static let characterLimit = 1200

    static func visibleText(
        from lines: [RecognizedLine],
        fieldFrame: CGRect?,
        caretRect: CGRect?,
        limit: Int = characterLimit
    ) -> VisibleText {
        let cleaned = lines.compactMap { line -> RecognizedLine? in
            guard let text = TextCleanup.normalized(line.text) else { return nil }
            // Lines inside the field are the user's own draft.
            if let fieldFrame, fieldFrame.contains(CGPoint(x: line.frame.midX, y: line.frame.midY)) { return nil }
            return RecognizedLine(text: text, frame: line.frame)
        }
        let ordered = readingOrder(preferringFieldColumn(cleaned, fieldFrame: fieldFrame, limit: limit))

        guard let splitY = caretRect?.midY ?? fieldFrame?.minY else {
            return VisibleText(above: ordered.map(\.text)).fitted(to: limit)
        }
        let above = ordered.filter { $0.frame.midY < splitY }.map(\.text)
        let below = ordered.filter { $0.frame.midY >= splitY }.map(\.text)
        return VisibleText(above: above, below: below).fitted(to: limit)
    }

    /// Top to bottom; lines whose vertical centres are within half a line of each other form a row, read left to right.
    static func readingOrder(_ lines: [RecognizedLine]) -> [RecognizedLine] {
        var rows: [[RecognizedLine]] = []
        for line in lines.sorted(by: { $0.frame.midY < $1.frame.midY }) {
            if let anchor = rows.last?.first,
               abs(line.frame.midY - anchor.frame.midY) <= min(line.frame.height, anchor.frame.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { $0.sorted { $0.frame.minX < $1.frame.minX } }
    }

    /// Sidebars put unrelated text at the same height as the conversation. When the field's own column
    /// (lines overlapping it horizontally) holds enough text on its own, the other columns are dropped.
    static func preferringFieldColumn(_ lines: [RecognizedLine], fieldFrame: CGRect?, limit: Int) -> [RecognizedLine] {
        guard let fieldFrame, fieldFrame.width > 0 else { return lines }
        let column = lines.filter { $0.frame.maxX > fieldFrame.minX && $0.frame.minX < fieldFrame.maxX }
        return TextTrim.joinedCount(column.map(\.text)) >= limit / 2 ? column : lines
    }

    /// Maps a Vision bounding box (normalised, bottom-left origin) inside a captured window to Quartz global coordinates.
    static func screenRect(forNormalized box: CGRect, in windowFrame: CGRect) -> CGRect {
        CGRect(
            x: windowFrame.minX + box.minX * windowFrame.width,
            y: windowFrame.minY + (1 - box.maxY) * windowFrame.height,
            width: box.width * windowFrame.width,
            height: box.height * windowFrame.height
        )
    }
}

/// The parts of a shareable window needed to find the one holding the focused field.
struct WindowCandidate: Equatable {
    var id: CGWindowID
    var pid: pid_t
    var layer: Int
    /// Quartz global coordinates.
    var frame: CGRect
    var title: String?
}

enum WindowMatcher {
    /// The normal-layer window of `pid` under the field; the title breaks ties and is the fallback without a frame.
    static func focusedWindowID(among candidates: [WindowCandidate], pid: pid_t, title: String?, fieldFrame: CGRect?) -> CGWindowID? {
        let own = candidates.filter { $0.pid == pid && $0.layer == 0 && !$0.frame.isEmpty }
        let titled = { (windows: [WindowCandidate]) in
            windows.first { title?.isEmpty == false && $0.title == title }
        }

        if let fieldFrame {
            let center = CGPoint(x: fieldFrame.midX, y: fieldFrame.midY)
            let underField = own.filter { $0.frame.contains(center) }
            if let match = titled(underField) ?? underField.first { return match.id }
        }
        if let match = titled(own) { return match.id }
        return own.count == 1 ? own[0].id : nil
    }
}
