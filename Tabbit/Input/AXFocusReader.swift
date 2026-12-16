import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

/// Reads the focused text field of the frontmost app through the Accessibility API.
///
/// One `snapshot()` costs a handful of IPC round trips: a batched attribute read, one or two text reads,
/// one to three caret probes, a font read, the window title and (in browsers) the page URL.
@MainActor
final class AXFocusReader: FocusReading {
    /// Fields up to this size are read with a single `AXValue` call instead of range reads.
    static let wholeValueReadLimit = 6000
    /// Most parents walked from the focused element up to its web area.
    static let maxWebAreaDepth = 40
    /// Most elements visited when searching a browser window for its web area.
    static let maxWebAreaSearch = 400
    /// Font sizes outside this range are treated as unknown.
    nonisolated static let fontSizeRange: ClosedRange<CGFloat> = 4...300
    static let fontSizePerLineHeight: CGFloat = 0.8
    /// Assumed font size for measuring when the field reports none.
    static let defaultFontSize: CGFloat = 13
    /// Most elements tried, from the focused one up, for a text-marker caret in web content.
    static let maxTextMarkerDepth = 6
    /// Most time spent on the slow caret fallbacks in one read; the main thread also runs the event tap.
    static let fallbackBudget: TimeInterval = 0.06
    private static let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Input")

    private static let fieldAttributes: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXRoleDescriptionAttribute, kAXIdentifierAttribute,
        kAXPlaceholderValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
        AXExtraAttribute.domIdentifier, AXExtraAttribute.domClassList, AXExtraAttribute.editableAncestor,
        kAXNumberOfCharactersAttribute, kAXSelectedTextRangeAttribute,
        kAXPositionAttribute, kAXSizeAttribute, kAXWindowAttribute,
    ]

    private let systemWide = AXElement.systemWide()
    private let apps: RunningAppRegistry
    private let isSecureInputEnabled: () -> Bool
    /// The last focused element and the web area that contains it, so typing in one page
    /// does not walk the tree on every keystroke.
    private var webAreaCache: (element: AXUIElement, webArea: AXElement)?
    /// The last exact caret, to estimate the caret when a later read gets no geometry.
    private var caretMemory = CaretMemory()
    /// Slow caret probes that failed recently in the focused element, skipped for a while.
    private var probeHistory = CaretProbeHistory()
    /// The last element whose label was read, and that label (`fieldLabel(of:)`).
    private var labelCache: (element: AXUIElement, label: String?)?

    init(
        apps: RunningAppRegistry? = nil,
        messagingTimeout: Float = 0.05,
        isSecureInputEnabled: @escaping () -> Bool = { IsSecureEventInputEnabled() }
    ) {
        self.apps = apps ?? .shared
        self.isSecureInputEnabled = isSecureInputEnabled
        // A timeout set on the system-wide element applies to every element: a hung app
        // must not freeze typing for the default six seconds.
        AXUIElementSetMessagingTimeout(systemWide.raw, messagingTimeout)
    }

    // MARK: FocusReading

    func frontmostApp() -> (bundleID: String, name: String)? {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier else { return nil }
        return (bundleID, app.localizedName ?? bundleID)
    }

    func snapshot() -> FieldSnapshot? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication else { return nil }
        apps.enableWebAccessibilityIfNeeded(pid: frontmost.processIdentifier)

        guard let element = focusedElement(fallbackPID: frontmost.processIdentifier),
              let pid = element.pid, let app = apps.info(for: pid)
        else { return nil }
        var noProbe: FocusProbe?
        return readField(element, pid: pid, app: app, probe: &noProbe, readsText: { _ in true })
    }

    /// Reads the focused `element` of app `pid` into a snapshot; nil when it is not an editable text field or
    /// has no caret. Notes what it finds on the way in `probe` (when one is passed) for the diagnostic report:
    /// role names and yes/no checks only. `readsText` gets the page's host (nil outside a web page) and may stop
    /// before the field's text is read: the snapshot then comes back with no text and no caret.
    private func readField(
        _ element: AXElement,
        pid: pid_t,
        app: RunningAppRegistry.AppInfo,
        probe: inout FocusProbe?,
        readsText: (_ host: String?) -> Bool
    ) -> FieldSnapshot? {
        let attributes = element.values(Self.fieldAttributes)
        let role = AXCast.string(attributes[kAXRoleAttribute])
        let subrole = AXCast.string(attributes[kAXSubroleAttribute])
        let reportedRange = AXCast.range(attributes[kAXSelectedTextRangeAttribute])
        let editable = FieldEditability.isEditable(
            role: role,
            subrole: subrole,
            hasEditableAncestor: attributes[AXExtraAttribute.editableAncestor] != nil,
            hasSelectedRange: reportedRange != nil,
            isValueSettable: { element.isSettable(kAXValueAttribute) })
        probe?.role = role
        probe?.subrole = subrole
        probe?.isEditable = editable
        probe?.hasSelectedRange = reportedRange != nil
        guard editable else { return nil }

        let window = AXCast.element(attributes[kAXWindowAttribute])
            ?? AXElement.application(pid).element(kAXFocusedWindowAttribute)
        // Already in the batched read above: nothing extra is asked of the app.
        let hints = Self.hints(attributes, role: role, subrole: subrole)
        var snapshot = FieldSnapshot(
            appBundleID: app.bundleID,
            appName: app.name,
            pid: pid,
            element: element.raw,
            textBeforeCaret: "",
            textAfterCaret: "",
            selectedText: "",
            caretRect: nil,
            fieldFrame: Self.frame(attributes),
            fontSize: nil,
            isSecure: isSecure(hints),
            browserHost: isBrowser(app) ? host(containing: element) : nil,
            windowTitle: window?.string(kAXTitleAttribute),
            hints: hints)
        probe?.isSecure = snapshot.isSecure
        // Secure fields are reported (so suggestions hide) but never read.
        if snapshot.isSecure { return snapshot }
        // Without a selection there is no caret to suggest at.
        guard let selection = reportedRange else {
            Self.logger.debug("No selected text range: role=\(role ?? "nil", privacy: .public) subrole=\(subrole ?? "nil", privacy: .public)")
            return nil
        }
        guard readsText(snapshot.browserHost) else {
            probe?.textSkipped = true
            return snapshot
        }

        let length = AXCast.int(attributes[kAXNumberOfCharactersAttribute])
        let text = readText(element, length: length, selection: selection)
        probe?.textReadable = text.isReadable
        snapshot.isTextReadable = text.isReadable
        snapshot.textBeforeCaret = text.before
        snapshot.selectedText = text.selected
        snapshot.textAfterCaret = text.after

        let font = font(element, window: text.window)
        snapshot.fontSize = font?.size
        let anchor = caretAnchor(element, snapshot: snapshot, text: text, fontName: font?.name, family: app.family)
        snapshot.caretRect = anchor?.rect
        snapshot.caretSource = anchor?.source ?? .exact
        // Only a caret-sized rect tells the font size; a line box may be a whole paragraph.
        if font == nil, let anchor, anchor.source.hasLineHeight, anchor.source != .line {
            snapshot.fontSize = anchor.rect.height * Self.fontSizePerLineHeight
        }
        if anchor == nil {
            Self.logger.debug("No caret anchor: role=\(role ?? "nil", privacy: .public) subrole=\(subrole ?? "nil", privacy: .public)")
        }
        return snapshot
    }

    /// What the field says about itself, from the batched read.
    private static func hints(_ attributes: [String: CFTypeRef], role: String?, subrole: String?) -> FieldHints {
        // A text area, or rich text inside a web page's editable region (an editor, not a form field).
        let isTextArea = role == kAXTextAreaRole
            || (attributes[AXExtraAttribute.editableAncestor] != nil
                && role != kAXTextFieldRole && role != kAXComboBoxRole && subrole != kAXSearchFieldSubrole)
        return FieldHints(
            subrole: subrole,
            roleDescription: AXCast.string(attributes[kAXRoleDescriptionAttribute]),
            identifier: AXCast.string(attributes[kAXIdentifierAttribute]),
            placeholder: AXCast.string(attributes[kAXPlaceholderValueAttribute]),
            title: AXCast.string(attributes[kAXTitleAttribute]),
            description: AXCast.string(attributes[kAXDescriptionAttribute]),
            domIdentifier: AXCast.string(attributes[AXExtraAttribute.domIdentifier]),
            domClasses: AXCast.strings(attributes[AXExtraAttribute.domClassList]),
            isTextArea: isTextArea)
    }

    // MARK: Glance

    private static let glanceAttributes: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXRoleDescriptionAttribute, kAXIdentifierAttribute,
        kAXPlaceholderValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
        AXExtraAttribute.domIdentifier, AXExtraAttribute.domClassList, AXExtraAttribute.editableAncestor,
        kAXNumberOfCharactersAttribute, kAXSelectedTextRangeAttribute,
    ]

    /// The focused element and one batched attribute read: no text, no caret, no font, no page address. A click
    /// into a document costs this and nothing more.
    func glance() -> FieldGlance? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication else { return nil }
        apps.enableWebAccessibilityIfNeeded(pid: frontmost.processIdentifier)
        guard let element = focusedElement(fallbackPID: frontmost.processIdentifier) else { return nil }
        let attributes = element.values(Self.glanceAttributes)
        let role = AXCast.string(attributes[kAXRoleAttribute])
        let subrole = AXCast.string(attributes[kAXSubroleAttribute])
        guard FieldEditability.isEditable(
            role: role,
            subrole: subrole,
            hasEditableAncestor: attributes[AXExtraAttribute.editableAncestor] != nil,
            hasSelectedRange: AXCast.range(attributes[kAXSelectedTextRangeAttribute]) != nil,
            isValueSettable: { element.isSettable(kAXValueAttribute) }) else { return nil }
        let hints = Self.hints(attributes, role: role, subrole: subrole)
        return FieldGlance(element: element.raw, hints: hints,
                           characterCount: AXCast.int(attributes[kAXNumberOfCharactersAttribute]), isSecure: isSecure(hints))
    }

    // MARK: Diagnostics

    /// The "Not working here?" check of app `pid`'s focused element. Asks the app itself rather than the
    /// system-wide focus, because Tabbit's own window may be in front by now. Runs the same read as `snapshot()`,
    /// but only checks, role names and a character count leave this method; never any text. In a blocked app
    /// (`appBlocked`) or on a blocked site the field's text is not read at all, and a blocked app's web content
    /// is not switched on for Accessibility.
    func probe(pid: pid_t, isBlockedHost: (String) -> Bool, appBlocked: Bool = false) -> FocusProbe {
        if !appBlocked { apps.enableWebAccessibilityIfNeeded(pid: pid) }
        guard let element = AXElement.application(pid).element(kAXFocusedUIElementAttribute) else { return FocusProbe() }
        let elementPID = element.pid ?? pid
        guard let app = apps.info(for: elementPID) else { return FocusProbe(elementFound: true) }
        var notes: FocusProbe? = FocusProbe(elementFound: true)
        let field = readField(element, pid: elementPID, app: app, probe: &notes, readsText: { host in
            FocusProbe.readsText(host: host, appBlocked: appBlocked, isBlockedHost: isBlockedHost)
        })
        let found = notes ?? FocusProbe(elementFound: true)
        // A field that was not read still tells whether its page is blocked.
        let pageHost = field == nil && isBrowser(app) ? host(containing: element) : nil
        return FocusProbe.from(
            field: field, role: found.role, subrole: found.subrole,
            isEditable: found.isEditable, hasSelectedRange: found.hasSelectedRange,
            isSecure: found.isSecure, textReadable: found.textReadable,
            host: pageHost, textSkipped: found.textSkipped, isBlockedHost: isBlockedHost)
    }

    /// Browsers known by name, and Chromium browsers recognised from their bundle.
    private func isBrowser(_ app: RunningAppRegistry.AppInfo) -> Bool {
        AppCatalog.isBrowser(app.bundleID) || app.family == .chromiumBrowser
    }

    func forgetCaretEstimate() {
        caretMemory.forget()
    }

    func frontmostBrowserHost() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
              AppCatalog.isBrowser(bundleID) || apps.family(for: app.processIdentifier) == .chromiumBrowser
        else { return nil }
        apps.enableWebAccessibilityIfNeeded(pid: app.processIdentifier)
        let appElement = AXElement.application(app.processIdentifier)
        if let focused = appElement.element(kAXFocusedUIElementAttribute), let host = host(containing: focused) {
            return host
        }
        guard let window = appElement.element(kAXFocusedWindowAttribute) else { return nil }
        // Safari (and some others) put the page address on the window itself.
        if let url = AXCast.url(window.value(kAXDocumentAttribute)), let host = AppCatalog.host(of: url) {
            return host
        }
        return searchWebArea(in: window).flatMap(Self.host(ofWebArea:))
    }

    // MARK: Focus

    private func focusedElement(fallbackPID: pid_t) -> AXElement? {
        systemWide.element(kAXFocusedUIElementAttribute)
            ?? AXElement.application(fallbackPID).element(kAXFocusedUIElementAttribute)
    }

    // MARK: Security

    private func isSecure(_ hints: FieldHints) -> Bool {
        if isSecureInputEnabled() { return true }
        return SecureFieldDetector.isSecure(hints)
    }

    // MARK: Label

    /// Longest label kept, in characters.
    static let maxLabelLength = 120

    /// The text of the field's visible label: its `AXTitleUIElement`, then that element's value, title or
    /// description. Two round trips, once per focused element (the last answer is kept). Never logged.
    func fieldLabel(of element: AXUIElement) -> String? {
        if let cache = labelCache, CFEqual(cache.element, element) { return cache.label }
        let label = Self.readLabel(of: AXElement(raw: element))
        labelCache = (element, label)
        return label
    }

    private static func readLabel(of element: AXElement) -> String? {
        guard let labelElement = element.element(kAXTitleUIElementAttribute) else { return nil }
        let keys = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
        let values = labelElement.values(keys)
        for key in keys {
            guard let text = AXCast.string(values[key])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            return String(text.prefix(maxLabelLength))
        }
        return nil
    }

    // MARK: Text

    private struct TextAroundCaret {
        var window: TextWindow
        var before = ""
        var selected = ""
        var after = ""
        /// False when the app gave no text at all (the strings above are then empty, not the field's).
        var isReadable = true
    }

    private func readText(_ element: AXElement, length: Int?, selection: Range<Int>) -> TextAroundCaret {
        if let length, length > Self.wholeValueReadLimit,
           let text = readRanges(element, window: TextWindow(length: length, selection: selection)) {
            return text
        }
        guard let value = element.string(kAXValueAttribute) else {
            return TextAroundCaret(window: TextWindow(length: length ?? 0, selection: selection), isReadable: false)
        }
        // Trust the value we actually got over a character count that may be stale.
        let ns = value as NSString
        let window = TextWindow(length: ns.length, selection: selection)
        return TextAroundCaret(
            window: window,
            before: TextWindow.slice(ns, window.before),
            selected: TextWindow.slice(ns, window.readableSelection),
            after: TextWindow.slice(ns, window.after))
    }

    private func readRanges(_ element: AXElement, window: TextWindow) -> TextAroundCaret? {
        func read(_ range: Range<Int>, cutAtStart: Bool, cutAtEnd: Bool) -> String? {
            guard !range.isEmpty else { return "" }
            return element.string(for: range).map {
                TextWindow.trimmingSplitSurrogates($0, cutAtStart: cutAtStart, cutAtEnd: cutAtEnd)
            }
        }
        let selectionCut = window.readableSelection.upperBound < window.selection.upperBound
        guard let before = read(window.before, cutAtStart: window.isTruncatedBefore, cutAtEnd: false),
              let selected = read(window.readableSelection, cutAtStart: false, cutAtEnd: selectionCut),
              let after = read(window.after, cutAtStart: false, cutAtEnd: window.isTruncatedAfter)
        else { return nil }
        return TextAroundCaret(window: window, before: before, selected: selected, after: after)
    }

    // MARK: Caret

    /// The caret from the best probe that answers, cheapest and most exact first:
    /// 1. `AXBoundsForRange` at, before and after the caret (exact; one to three calls, usually one).
    /// 2. Text markers (exact; WebKit, Chromium and Electron rich editors).
    /// 3. The caret's line, x measured from the line's start (approximate).
    /// 4. The last exact caret moved by what was typed since (approximate).
    /// 5. The frame of a small field, only in apps that draw their own text (approximate). Large canvases get
    ///    nothing rather than a far-off anchor, and other apps keep "no caret" (so Tab stays theirs).
    ///
    /// Steps 2 and 3 are skipped with a selection, after failing in this element in the last few seconds, and
    /// once `fallbackBudget` is spent.
    private func caretAnchor(
        _ element: AXElement,
        snapshot: FieldSnapshot,
        text: TextAroundCaret,
        fontName: String?,
        family: AppFamily
    ) -> CaretAnchor? {
        let window = text.window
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
            bounds: { element.bounds(for: $0) }) {
            rememberIfPrecise(anchor, element: element, snapshot: snapshot, text: text)
            return anchor
        }
        // A selection has no single caret to suggest at; the fallbacks are not worth their cost there.
        guard window.selection.isEmpty else { return nil }

        let clock = { ProcessInfo.processInfo.systemUptime }
        let deadline = clock() + Self.fallbackBudget
        let hasTimeLeft = { clock() < deadline }

        if probeHistory.shouldTry(.textMarker, in: element.raw, now: clock()) {
            let walksParents = family != .native || AppCatalog.isBrowser(snapshot.appBundleID)
            let rect = element.textMarkerCaret(
                maxDepth: walksParents ? Self.maxTextMarkerDepth : 1,
                hasTimeLeft: hasTimeLeft,
                accept: { rect, isCaret in resolver.isPlausible(rect, shape: isCaret ? .caret : .character) })
            probeHistory.record(.textMarker, succeeded: rect != nil, in: element.raw, now: clock())
            if let rect {
                let anchor = CaretAnchor(rect: rect, source: .textMarker)
                rememberIfPrecise(anchor, element: element, snapshot: snapshot, text: text)
                return anchor
            }
        }

        let measuringFont = Self.measuringFont(name: fontName, size: snapshot.fontSize ?? Self.defaultFontSize)
        let measure: (String) -> CGFloat = { TextMeasurer.width(of: $0, font: measuringFont) }
        if hasTimeLeft(), probeHistory.shouldTry(.line, in: element.raw, now: clock()) {
            var anchor: CaretAnchor?
            if let line = element.caretLine(caret: window.caret, previousCharacterIsNewline: text.before.last?.isNewline ?? false) {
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
            probeHistory.record(.line, succeeded: anchor != nil, in: element.raw, now: clock())
            if let anchor { return anchor }
        }

        if let rect = caretMemory.estimate(
            element: element.raw, caret: window.caret,
            textBeforeCaret: text.before, textAfterCaret: text.after,
            fieldFrame: snapshot.fieldFrame, measure: measure),
           resolver.isPlausible(rect, shape: .caret) {
            return CaretAnchor(rect: rect, source: .lastKnown)
        }

        guard Self.allowsFieldFrameAnchor(bundleID: snapshot.appBundleID, fieldLength: window.length,
                                          isReadable: text.isReadable) else { return nil }
        let lineHeight = (snapshot.fontSize ?? Self.defaultFontSize) / Self.fontSizePerLineHeight
        return resolver.elementAnchor(lineHeight: lineHeight)
    }

    /// Whether a small field's own frame may stand in for a caret nobody reports: in apps that draw their own text,
    /// and in any empty field. An empty field starts where typing goes, and only an About me offer can show there
    /// (everything else needs text before the caret). A field whose text could not be read is not known to be empty.
    nonisolated static func allowsFieldFrameAnchor(bundleID: String, fieldLength: Int, isReadable: Bool = true) -> Bool {
        AppCatalog.allowsFieldFrameAnchor(bundleID) || (isReadable && fieldLength == 0)
    }

    /// The app's font when it is installed here, else the system font at the same size.
    private static func measuringFont(name: String?, size: CGFloat) -> NSFont {
        name.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
    }

    private func rememberIfPrecise(_ anchor: CaretAnchor, element: AXElement, snapshot: FieldSnapshot, text: TextAroundCaret) {
        guard anchor.source.isPrecise else { return }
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

    private static func frame(_ attributes: [String: CFTypeRef]) -> CGRect? {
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
    private func font(_ element: AXElement, window: TextWindow) -> (size: CGFloat, name: String?)? {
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

    // MARK: Browser host

    private func host(containing element: AXElement) -> String? {
        webArea(containing: element).flatMap(Self.host(ofWebArea:))
    }

    private func webArea(containing element: AXElement) -> AXElement? {
        if let cache = webAreaCache, CFEqual(cache.element, element.raw) { return cache.webArea }
        var current: AXElement? = element
        for _ in 0..<Self.maxWebAreaDepth {
            guard let node = current else { break }
            let attributes = node.values([kAXRoleAttribute, kAXParentAttribute])
            if AXCast.string(attributes[kAXRoleAttribute]) == AXExtraAttribute.webAreaRole {
                webAreaCache = (element.raw, node)
                return node
            }
            current = AXCast.element(attributes[kAXParentAttribute])
        }
        return nil
    }

    /// Breadth-first search with a budget, for when focus is outside the page (e.g. in the address bar).
    private func searchWebArea(in root: AXElement) -> AXElement? {
        var queue = [root]
        var index = 0
        while index < queue.count, index < Self.maxWebAreaSearch {
            let node = queue[index]
            index += 1
            let attributes = node.values([kAXRoleAttribute, kAXChildrenAttribute])
            if AXCast.string(attributes[kAXRoleAttribute]) == AXExtraAttribute.webAreaRole { return node }
            queue.append(contentsOf: AXCast.elements(attributes[kAXChildrenAttribute]))
        }
        return nil
    }

    private static func host(ofWebArea webArea: AXElement) -> String? {
        AXCast.url(webArea.value(kAXURLAttribute)).flatMap(AppCatalog.host(of:))
    }
}
