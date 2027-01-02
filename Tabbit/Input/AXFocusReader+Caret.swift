import AppKit
import ApplicationServices

/// Where the caret is on screen, and how large the text is there.
extension AXFocusReader {
    // MARK: Caret

    /// Where the first letter of the caret's paragraph is, for fields whose font is not known (Chromium never names it).
    func lineStartX(_ element: AXElement, text: TextAroundCaret, fieldFrame: CGRect?) -> CGFloat? {
        guard let letter = Self.firstLetterOfLine(
            before: text.before, caret: text.window.caret, isTruncated: text.window.isTruncatedBefore),
            let rect = element.bounds(for: letter),
            CaretRectResolver(screens: Self.quartzScreenFrames(), fieldFrame: fieldFrame).isPlausible(rect, shape: .tab)
        else { return nil }
        return rect.minX
    }

    /// The range of the first letter of the caret's paragraph; nil when nothing is before the caret there, or when the
    /// paragraph starts before the text that was read.
    nonisolated static func firstLetterOfLine(before: String, caret: Int, isTruncated: Bool) -> Range<Int>? {
        let lineBreak = before.lastIndex(where: \.isNewline)
        guard lineBreak != nil || !isTruncated else { return nil }
        let line = lineBreak.map { before[before.index(after: $0)...] } ?? before[...]
        let start = caret - line.utf16.count
        guard !line.isEmpty, start >= 0 else { return nil }
        return start..<(start + 1)
    }

    /// The caret from the best probe that answers, cheapest and most exact first:
    /// 1. `AXBoundsForRange` at, before and after the caret (exact; one to three calls, usually one).
    /// 2. Text markers (exact; WebKit, Chromium and Electron rich editors).
    /// 3. The caret's line, x measured from the line's start (approximate).
    /// 4. The last exact caret moved by what was typed since (approximate), unless the text marker is on an empty line
    ///    somewhere else.
    /// 5. The piece of text the text marker is in, or the empty line (approximate).
    /// 6. The frame of a small field, only in apps that draw their own text or whose text geometry is switched off
    ///    (approximate). Large canvases get nothing rather than a far-off anchor, and other apps keep "no caret"
    ///    (so Tab stays theirs).
    ///
    /// Steps 2 and 3 are skipped with a selection, for a while after failing in this element
    /// (`CaretProbeHistory`), and once `budget` is spent. `trace` notes how each step ended.
    func caretAnchor(
        _ element: AXElement,
        snapshot: FieldSnapshot,
        text: TextAroundCaret,
        family: AppFamily,
        budget: TimeInterval,
        trace: inout CaretTrace
    ) -> CaretAnchor? {
        let window = text.window
        // Copied back at the end: closures cannot hold an `inout`.
        var notes = CaretTrace()
        defer { trace = notes }
        let resolver = CaretRectResolver(
            screens: Self.quartzScreenFrames(),
            fieldFrame: snapshot.fieldFrame,
            fontSize: snapshot.fontSize,
            referenceLineHeight: caretMemory.lineHeight(in: element.raw),
            skipsEmptyRange: AppCatalog.mergesEmptyRangeBounds(snapshot.appBundleID))
        if let anchor = resolver.anchor(
            caret: window.caret,
            length: window.length,
            previousCharacterIsNewline: text.before.last?.isNewline ?? false,
            previousCharacterIsTab: text.before.last == "\t",
            nextCharacterIsTab: text.after.first == "\t",
            bounds: { range in
                let answer = element.boundsAnswer(for: range)
                notes.note(range.isEmpty ? .range : .character, rect: answer.rect, error: answer.error,
                           shape: range.isEmpty ? .caret : .character, resolver: resolver)
                return answer.rect
            }) {
            rememberIfPrecise(anchor, element: element, snapshot: snapshot, text: text)
            return anchor
        }
        // A selection has no single caret to suggest at; the fallbacks are not worth their cost there.
        guard window.selection.isEmpty else { return nil }

        let clock = { ProcessInfo.processInfo.systemUptime }
        let deadline = clock() + budget
        let hasTimeLeft = { clock() < deadline }

        let measuringFont = TextMeasurer.font(name: snapshot.fontName, size: snapshot.fontSize ?? Self.defaultFontSize)
        let measure: (String) -> CGFloat = { TextMeasurer.width(of: $0, font: measuringFont) }
        var run: TextRun?
        var runAnchor: CaretAnchor?
        if !probeHistory.shouldTry(.textMarker, in: element.raw, now: clock()) {
            notes.note(.marker, .paused)
        } else {
            let walksParents = family != .native || AppCatalog.isBrowser(snapshot.appBundleID)
            let found = element.textMarkerCaret(
                maxDepth: walksParents ? Self.maxTextMarkerDepth : 1,
                hasTimeLeft: hasTimeLeft,
                accept: { rect, error, isCaret in
                    notes.note(isCaret ? .marker : .markerCharacter, rect: rect, error: error,
                               shape: isCaret ? .caret : .character, resolver: resolver)
                })
            if !found.hasMarkers {
                notes.note(.marker, .miss(isTimedOut: found.isTimedOut, otherwise: hasTimeLeft() ? .unsupported : .outOfTime))
            }
            run = found.run
            if let run {
                runAnchor = resolver.runAnchor(run, measure: measure)
                notes.note(.textRun, runAnchor == nil ? .unusable : .found(run.frame.size))
            }
            // Before the page is asked: the time that takes says nothing about how fast the markers answer.
            let answeredInTime = hasTimeLeft()
            var pageHasBoxes: Bool?
            if notes.hasNoGeometry, Self.isGeometryOff(
                family: apps.family(for: webAppPID), run: found.run,
                hadCaret: elementWithGeometry.map { CFEqual($0, element.raw) } ?? false,
                pageHasTextBoxes: {
                    pageHasBoxes = webArea(containing: element, hasTimeLeft: hasTimeLeft)?.pageHasTextBoxes(hasTimeLeft: hasTimeLeft)
                    return pageHasBoxes
                }) {
                elementWithoutGeometry = element.raw
                apps.enableWebAccessibilityIfNeeded(pid: webAppPID, isMissing: true)
            } else if pageHasBoxes == true, elementWithoutGeometry.map({ CFEqual($0, element.raw) }) == true {
                // The page has its boxes back and this field still has none: it never has any.
                elementWithoutGeometry = nil
            }
            // An app too slow to answer within the budget is paused at once, like one without text markers. One that
            // is only just switching its text geometry on is asked again on the next read.
            let isSettling = notes.hasNoGeometry && answeredInTime && apps.isSwitchingOnWebAccessibility(pid: webAppPID)
            if !isSettling {
                probeHistory.record(.textMarker, succeeded: found.rect != nil || runAnchor != nil,
                                    isSupported: found.hasMarkers && answeredInTime, in: element.raw, now: clock())
            }
            if let rect = found.rect {
                let anchor = CaretAnchor(rect: rect, source: .textMarker)
                rememberIfPrecise(anchor, element: element, snapshot: snapshot, text: text)
                return anchor
            }
        }

        if !hasTimeLeft() {
            notes.note(.line, .outOfTime)
        } else if !probeHistory.shouldTry(.line, in: element.raw, now: clock()) {
            notes.note(.line, .paused)
        } else {
            var anchor: CaretAnchor?
            var isTimedOut = false
            let line = element.caretLine(
                caret: window.caret, previousCharacterIsNewline: text.before.last?.isNewline ?? false, isTimedOut: &isTimedOut)
            if let line {
                let measured = Self.measureLine(
                    before: Self.lineText(before: text.before, lineStart: line.range.lowerBound, caret: window.caret),
                    after: Self.lineText(after: text.after, caret: window.caret, lineEnd: line.range.upperBound),
                    lineWidth: line.bounds.width,
                    measure: measure)
                if !measured.spansSeveralLines {
                    anchor = resolver.lineAnchor(
                        lineRect: line.bounds,
                        widthBeforeCaret: measured.widthBeforeCaret,
                        caretAtLineEnd: snapshot.isCaretAtLineEnd)
                }
            }
            notes.note(.line, anchor.map { .found($0.rect.size) }
                ?? .miss(isTimedOut: line == nil && isTimedOut, otherwise: .unusable))
            probeHistory.record(.line, succeeded: anchor != nil, in: element.raw, now: clock())
            if let anchor { return anchor }
        }

        if let rect = caretMemory.estimate(
            element: element.raw, caret: window.caret,
            textBeforeCaret: text.before, textAfterCaret: text.after,
            fieldFrame: snapshot.fieldFrame, measure: measure),
           resolver.isPlausible(rect, shape: .caret), run?.rulesOut(rect) != true {
            notes.note(.lastKnown, .found(rect.size))
            return CaretAnchor(rect: rect, source: .lastKnown)
        }
        if let runAnchor { return runAnchor }

        guard Self.allowsFieldFrameAnchor(
            bundleID: snapshot.appBundleID, fieldLength: window.length, isReadable: text.isReadable,
            hasNoGeometry: elementWithoutGeometry.map { CFEqual($0, element.raw) } ?? false) else { return nil }
        let lineHeight = (snapshot.fontSize ?? Self.defaultFontSize) / Self.fontSizePerLineHeight
        let anchor = resolver.elementAnchor(lineHeight: lineHeight)
        notes.note(.fieldFrame, anchor.map { .found($0.rect.size) } ?? .unusable)
        return anchor
    }

    /// Whether an element that has its text but only empty boxes for it belongs to a web app whose text geometry is
    /// switched off, rather than to one that never has any (a code editor's hidden input). Asking an Electron app
    /// again while it is on tells it that a screen reader runs, and VS Code changes how it works then. So it
    /// takes proof there: a piece of text that is laid out but has no boxes, or a caret this element gave before. A plain
    /// text area has neither when it was switched off before Tabbit started. Then the rest of the page tells: around a
    /// hidden input the other texts have their boxes.
    ///
    /// - Parameter pageHasTextBoxes: `AXElement.pageHasTextBoxes`, only asked when nothing else is proof.
    nonisolated static func isGeometryOff(
        family: AppFamily, run: TextRun?, hadCaret: Bool, pageHasTextBoxes: () -> Bool?
    ) -> Bool {
        switch family {
        case .native: return false
        case .chromiumBrowser: return true
        case .electron:
            if let run, !run.isEmptyLine, run.frame.height > 0 { return true }
            return hadCaret || pageHasTextBoxes() == false
        }
    }

    /// Whether a small field's own frame may stand in for a caret nobody reports: in apps that draw their own text,
    /// and in any empty field. An empty field starts where typing goes, and only an About me offer can show there
    /// (everything else needs text before the caret). A field whose text could not be read is not known to be empty.
    /// Also in a web field that has its text but no boxes for it (`hasNoGeometry`): a bubble under it until the caret is back.
    nonisolated static func allowsFieldFrameAnchor(
        bundleID: String, fieldLength: Int, isReadable: Bool = true, hasNoGeometry: Bool = false
    ) -> Bool {
        AppCatalog.allowsFieldFrameAnchor(bundleID) || (isReadable && (fieldLength == 0 || hasNoGeometry))
    }

    private func rememberIfPrecise(_ anchor: CaretAnchor, element: AXElement, snapshot: FieldSnapshot, text: TextAroundCaret) {
        guard anchor.source.isPrecise else { return }
        apps.webAccessibilityWorked(pid: webAppPID)
        elementWithGeometry = element.raw
        elementWithoutGeometry = nil
        caretMemory.remember(
            element: element.raw, rect: anchor.rect, caret: text.window.caret,
            textBeforeCaret: text.before, textAfterCaret: text.after, fieldFrame: snapshot.fieldFrame)
    }

    /// The text of the caret's line before the caret, from the line's start offset; nil when it is not all
    /// inside `before` (the text read around the caret).
    nonisolated static func lineText(before: String, lineStart: Int, caret: Int) -> String? {
        guard let text = CaretMemory.suffix(of: before, utf16Count: caret - lineStart) else { return nil }
        // Some apps report a paragraph as one line: measure from its last line break.
        guard let newline = text.lastIndex(where: \.isNewline) else { return text }
        return String(text[text.index(after: newline)...])
    }

    /// The rest of the caret's line after the caret, up to the line's end offset or its first line break;
    /// nil when the line ends beyond `after` (the text read around the caret).
    nonisolated static func lineText(after: String, caret: Int, lineEnd: Int) -> String? {
        let count = lineEnd - caret
        guard count >= 0 else { return nil }
        let units = after.utf16
        let head: String
        if count <= units.count {
            guard let prefix = String(units.prefix(count)) else { return nil }
            head = prefix
        } else {
            // The line runs past the text read, unless a line break ends it first.
            guard after.contains(where: \.isNewline) else { return nil }
            head = after
        }
        return String(head.prefix { !$0.isNewline })
    }

    struct LineMeasurement: Equatable {
        /// Distance from the line box's start to the caret, or nil when unknown.
        var widthBeforeCaret: CGFloat?
        /// The line's text is far wider than its box: the "line" is a wrapped paragraph, so its box is
        /// several lines tall and no single line to anchor to.
        var spansSeveralLines = false
    }

    /// Ratio of the app's text width to Tabbit's measurement of it that is put down to a different font.
    /// Outside it the box is container-wide (wider) or holds several lines (narrower).
    nonisolated static let lineScaleRange: ClosedRange<CGFloat> = 0.8...1.25
    /// The line's text measuring more than this many times its box's width cannot be a single line.
    nonisolated static let maxLineOverflow: CGFloat = 1.6

    /// Where the caret is on its line box. Tabbit measures in its own font, which is not the app's (Calibri
    /// and other fonts are narrower or wider), and the error grows along the line. When the box is tight
    /// around the whole line's text, the measured width before the caret is scaled by box width over the
    /// measured width of the whole line, which cancels the font difference.
    nonisolated static func measureLine(
        before: String?,
        after: String?,
        lineWidth: CGFloat,
        measure: (String) -> CGFloat
    ) -> LineMeasurement {
        guard let before else { return LineMeasurement() }
        let widthBefore = measure(before)
        guard let after, lineWidth > 0 else { return LineMeasurement(widthBeforeCaret: widthBefore) }
        let full = widthBefore + measure(after)
        guard full > 0 else { return LineMeasurement(widthBeforeCaret: widthBefore) }
        if full > lineWidth * maxLineOverflow {
            return LineMeasurement(widthBeforeCaret: nil, spansSeveralLines: true)
        }
        let scale = lineWidth / full
        return LineMeasurement(widthBeforeCaret: lineScaleRange.contains(scale) ? widthBefore * scale : widthBefore)
    }

    // MARK: Geometry

    static func frame(_ attributes: [String: CFTypeRef]) -> CGRect? {
        guard let origin = AXCast.point(attributes[kAXPositionAttribute]),
              let size = AXCast.size(attributes[kAXSizeAttribute]),
              size.width > 0, size.height > 0
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Screen frames flipped into Quartz global coordinates (origin at the primary display's top-left).
    private static func quartzScreenFrames() -> [CGRect] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map {
            CGRect(x: $0.frame.minX, y: primaryHeight - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height)
        }
    }

    /// The font at the caret: its size and, when reported, its name.
    func font(_ element: AXElement, window: TextWindow) -> (size: CGFloat, name: String?)? {
        let caret = window.caret
        let range: Range<Int>
        if caret > 0 {
            range = (caret - 1)..<caret
        } else if caret < window.length {
            range = caret..<(caret + 1)
        } else {
            return nil
        }
        let attributed = element.attributedString(for: range)
        guard let size = Self.fontSize(in: attributed) else { return nil }
        return (size, Self.fontName(in: attributed))
    }

    /// Font size of the first run of an `AXAttributedStringForRange` answer.
    nonisolated static func fontSize(in attributed: NSAttributedString?) -> CGFloat? {
        guard let size = fontAttributes(in: attributed)?[kAXFontSizeKey.takeUnretainedValue() as String] as? NSNumber
        else { return nil }
        let points = CGFloat(size.doubleValue)
        return fontSizeRange.contains(points) ? points : nil
    }

    /// PostScript font name of the first run of an `AXAttributedStringForRange` answer.
    nonisolated static func fontName(in attributed: NSAttributedString?) -> String? {
        guard let name = fontAttributes(in: attributed)?[kAXFontNameKey.takeUnretainedValue() as String] as? String,
              !name.isEmpty
        else { return nil }
        return name
    }

    private nonisolated static func fontAttributes(in attributed: NSAttributedString?) -> [String: Any]? {
        guard let attributed, attributed.length > 0 else { return nil }
        return attributed.attribute(
            NSAttributedString.Key(kAXFontTextAttribute.takeUnretainedValue() as String), at: 0, effectiveRange: nil) as? [String: Any]
    }
}
