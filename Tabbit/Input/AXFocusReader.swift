import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

/// Reads the focused text field of the frontmost app through the Accessibility API.
///
/// One `snapshot()` costs a handful of IPC round trips: a batched attribute read, one or two text reads (two
/// more at a line end in web editors), one to three caret probes, a font read, the window title and (in browsers) the page URL.
@MainActor
final class AXFocusReader: FocusReading {
    /// Fields up to this size are read with a single `AXValue` call instead of range reads.
    static let wholeValueReadLimit = 6000
    /// The same in web editors, where range reads leave out the breaks between paragraphs (`WebTextPosition`). Chromium
    /// takes about 4 ms for 25,000 characters.
    static let wholeWebValueReadLimit = 20_000
    /// Most parents walked in one read from the focused element up to its web area. Time runs out first in a slow app.
    static let maxWebAreaDepth = 200
    /// Most elements visited when searching a browser window for its web area.
    static let maxWebAreaSearch = 400
    /// Font sizes outside this range are treated as unknown.
    nonisolated static let fontSizeRange: ClosedRange<CGFloat> = 4...300
    nonisolated static let fontSizePerLineHeight: CGFloat = 0.8
    /// Assumed font size for measuring when the field reports none.
    nonisolated static let defaultFontSize: CGFloat = 13
    /// Most elements tried, from the focused one up, for a text-marker caret in web content.
    static let maxTextMarkerDepth = 6
    /// Most time spent on the slow caret fallbacks in one read; the main thread also runs the event tap.
    static let fallbackBudget: TimeInterval = 0.06
    /// The same for the "Not working here?" check, which runs once and not while typing.
    static let checkupBudget: TimeInterval = 0.5
    /// Most time one read spends on the way up to the web page. The next read goes on from there.
    static let webAreaBudget: TimeInterval = 0.1
    /// Most time spent looking for the page of a browser window whose focus is outside it.
    static let webAreaSearchBudget: TimeInterval = 0.15
    /// Obsidian loses a request in its first tenths of a second.
    private static let electronStartTime: TimeInterval = 1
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
    private let isBlockedHost: @MainActor (String) -> Bool
    /// The last focused element and the web area that contains it, so typing in one page
    /// does not walk the tree on every keystroke.
    private var webAreaCache: (element: AXUIElement, webArea: AXElement)?
    /// How far the way up from the focused element got when its time ran out.
    private var webAreaProgress: (element: AXUIElement, node: AXElement)?
    /// The last exact caret, to estimate the caret when a later read gets no geometry.
    private var caretMemory = CaretMemory()
    /// Slow caret probes that failed recently in the focused element, skipped for a while.
    private var probeHistory = CaretProbeHistory()
    /// The element that last gave an exact caret.
    private var elementWithGeometry: AXUIElement?
    /// The element whose text geometry is known to be switched off, until it gives an exact caret.
    private var elementWithoutGeometry: AXUIElement?
    /// The app being read, whose web accessibility is asked for. The field itself can belong to another process (Teams).
    private var webAppPID: pid_t = 0
    /// The last element whose label was read, and that label (`fieldLabel(of:)`).
    private var labelCache: (element: AXUIElement, label: String?)?
    /// Asks the app in front for its web accessibility once it has started (`prepareFrontmostWebApp`).
    private var webAppPreparation: Task<Void, Never>?

    init(
        apps: RunningAppRegistry? = nil,
        messagingTimeout: Float = 0.05,
        isSecureInputEnabled: @escaping () -> Bool = { IsSecureEventInputEnabled() },
        isBlockedHost: @escaping @MainActor (String) -> Bool = { _ in false }
    ) {
        self.apps = apps ?? .shared
        self.isSecureInputEnabled = isSecureInputEnabled
        self.isBlockedHost = isBlockedHost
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
        readFocusedField { [isBlockedHost] host in !(host.map(isBlockedHost) ?? false) }
    }

    func requestedSnapshot() -> FieldSnapshot? {
        readFocusedField { _ in true }
    }

    private func readFocusedField(readsText: (_ host: String?) -> Bool) -> FieldSnapshot? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication else { return nil }
        webAppPID = frontmost.processIdentifier
        apps.enableWebAccessibilityIfNeeded(pid: frontmost.processIdentifier)

        guard let element = focusedElement(fallbackPID: frontmost.processIdentifier) else {
            apps.wakeWebAccessibility(pid: frontmost.processIdentifier)
            return nil
        }
        guard let pid = element.pid, let app = apps.info(for: pid) else { return nil }
        var noProbe: FocusProbe?
        return readField(element, pid: pid, app: app, probe: &noProbe, readsText: readsText)
    }

    /// An editor that has not laid out the typed text yet may give no caret: that must not pause the caret lookups.
    func earlySnapshot() -> FieldSnapshot? {
        let history = probeHistory
        defer { probeHistory = history }
        return snapshot()
    }

    /// Reads the focused `element` of app `pid` into a snapshot; nil when it is not an editable text field or
    /// has no caret. Notes what it finds on the way in `probe` (when one is passed) for the diagnostic report:
    /// role names, yes/no checks and how the caret lookups ended. `readsText` gets the page's host (nil outside a
    /// web page) and may stop before the field's text is read: the snapshot then comes back with no text and no caret.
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
        var pageHost: String?
        if isBrowser(app) {
            guard case .known(let host) = page(of: element) else {
                Self.logger.notice("The browser was too slow to say which page the field is in; not read")
                return nil
            }
            pageHost = host
        }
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
            browserHost: pageHost,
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
        let text = readText(element, length: length, selection: selection, family: app.family)
        probe?.textReadable = text.isReadable
        probe?.caretCorrection = text.caretCorrection
        snapshot.isTextReadable = text.isReadable
        snapshot.textBeforeCaret = TextRules.plainLastSpace(text.before)
        snapshot.selectedText = text.selected
        snapshot.textAfterCaret = text.after

        let font = font(element, window: text.window)
        snapshot.fontSize = font?.size
        snapshot.fontName = font?.name
        var trace = CaretTrace()
        let anchor = caretAnchor(element, snapshot: snapshot, text: text, family: app.family,
                                 budget: probe == nil ? Self.fallbackBudget : Self.checkupBudget, trace: &trace)
        probe?.caretTrace = trace
        probe?.hasSelection = !selection.isEmpty
        snapshot.caretRect = anchor?.rect
        snapshot.caretSource = anchor?.source ?? .exact
        if anchor?.source.isPrecise == true, !TextMeasurer.isInstalled(font?.name) {
            snapshot.lineStartX = lineStartX(element, text: text, fieldFrame: snapshot.fieldFrame)
        }
        // Only a caret-sized rect tells the font size; a line box may be a whole paragraph.
        if font == nil, let anchor, anchor.source.hasLineHeight, anchor.source != .line {
            snapshot.fontSize = anchor.rect.height * Self.fontSizePerLineHeight
        }
        if anchor == nil {
            Self.logger.debug("No caret anchor: role=\(role ?? "nil", privacy: .public) subrole=\(subrole ?? "nil", privacy: .public) family=\(String(describing: app.family), privacy: .public) lookups=\(trace.summary, privacy: .public)")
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
        guard let element = focusedElement(fallbackPID: frontmost.processIdentifier) else {
            apps.wakeWebAccessibility(pid: frontmost.processIdentifier)
            return nil
        }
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
    /// but only checks, role names, box sizes and a character count leave this method; never any text. In a blocked app
    /// (`appBlocked`) or on a blocked site the field's text is not read at all, and a blocked app's web content
    /// is not switched on for Accessibility. It asks every caret lookup, also one that is paused while typing, and
    /// leaves the pauses of typing as they are.
    func probe(pid: pid_t, isBlockedHost: (String) -> Bool, appBlocked: Bool = false) -> FocusProbe {
        let typingHistory = probeHistory
        probeHistory = CaretProbeHistory()
        defer { probeHistory = typingHistory }
        webAppPID = pid
        if !appBlocked { apps.enableWebAccessibilityIfNeeded(pid: pid) }
        var probe = readProbe(pid: pid, isBlockedHost: isBlockedHost, appBlocked: appBlocked)
        if !appBlocked, !probe.elementFound {
            // A web app whose accessibility was switched off has a focused element again right after this.
            apps.wakeWebAccessibility(pid: pid)
            probe = readProbe(pid: pid, isBlockedHost: isBlockedHost, appBlocked: appBlocked)
        }
        probe.webAccessibility = apps.info(for: pid) == nil ? nil : apps.webAccessibilitySummary(pid: pid)
        return probe
    }

    private func readProbe(pid: pid_t, isBlockedHost: (String) -> Bool, appBlocked: Bool) -> FocusProbe {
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
        var probe = FocusProbe.from(
            field: field, role: found.role, subrole: found.subrole,
            isEditable: found.isEditable, hasSelectedRange: found.hasSelectedRange,
            isSecure: found.isSecure, textReadable: found.textReadable,
            host: pageHost, textSkipped: found.textSkipped, isBlockedHost: isBlockedHost)
        probe.caretTrace = found.caretTrace
        probe.caretCorrection = found.caretCorrection
        probe.hasSelection = found.hasSelection
        return probe
    }

    /// Browsers known by name, and Chromium browsers recognised from their bundle.
    private func isBrowser(_ app: RunningAppRegistry.AppInfo) -> Bool {
        AppCatalog.isBrowser(app.bundleID) || app.family == .chromiumBrowser
    }

    func forgetCaretEstimate() {
        caretMemory.forget()
    }

    var isCaretComing: Bool { apps.isSwitchingOnWebAccessibility(pid: webAppPID) }

    /// An Electron app has its text boxes two seconds after it is asked, so it is asked when it comes to the front and
    /// not with the first key. One that is still starting would lose the request, and is not asked twice without proof
    /// (`WebAccessibilityRequests`), so it gets a moment first.
    ///
    /// A Chromium browser that is still starting loses the request too, but says so. It is asked again until it answers,
    /// so its two seconds do not only start with the first key.
    func prepareFrontmostWebApp() {
        webAppPreparation?.cancel()
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let pid = app.processIdentifier
        switch apps.family(for: pid) {
        case .native:
            return
        case .electron:
            let wait = app.launchDate.map { Self.electronStartTime + $0.timeIntervalSinceNow } ?? 0
            guard wait > 0 else { return apps.enableWebAccessibilityIfNeeded(pid: pid) }
            webAppPreparation = Task { [weak self] in _ = await self?.askForWebAccessibility(pid: pid, after: wait) }
        case .chromiumBrowser:
            apps.enableWebAccessibilityIfNeeded(pid: pid)
            webAppPreparation = Task { [weak self] in
                while let wait = self?.apps.lostRequestWait(pid: pid) {
                    guard await self?.askForWebAccessibility(pid: pid, after: max(wait, 0.05)) == true else { return }
                }
            }
        }
    }

    /// False when the app is no longer in front by then.
    private func askForWebAccessibility(pid: pid_t, after wait: TimeInterval) async -> Bool {
        try? await Task.sleep(for: .seconds(wait))
        guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        apps.enableWebAccessibilityIfNeeded(pid: pid)
        return true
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
        /// How far the caret is from where the app's range puts it in the field's text (`WebTextPosition`).
        var caretCorrection = 0
    }

    /// `window` keeps the app's own count, which is what its caret lookups take.
    private func readText(_ element: AXElement, length: Int?, selection: Range<Int>, family: AppFamily) -> TextAroundCaret {
        if let length, length > (family == .native ? Self.wholeValueReadLimit : Self.wholeWebValueReadLimit),
           let text = readRanges(element, window: TextWindow(length: length, selection: selection)) {
            return text
        }
        guard let value = element.string(kAXValueAttribute) else {
            return TextAroundCaret(window: TextWindow(length: length ?? 0, selection: selection), isReadable: false)
        }
        // Trust the value we actually got over a character count that may be stale.
        let ns = value as NSString
        let window = TextWindow(length: ns.length, selection: selection)
        guard family == .native || selection.upperBound == 0 else {
            guard let found = Self.webSelection(
                selection, in: value, textUpTo: { element.string(for: 0..<$0) }, isAtStartOfText: element.isCaretAtStartOfText)
            else {
                // The text around a wrong place would be worse than none: a typo fix there deletes at the real caret.
                // The app's own ranges at least fit each other.
                return readRanges(element, window: window).flatMap { $0.before.isEmpty && $0.selected.isEmpty ? nil : $0 }
                    ?? TextAroundCaret(window: window, isReadable: false)
            }
            return textAround(ns, place: TextWindow(length: ns.length, selection: found), window: window)
        }
        return textAround(ns, place: window, window: window)
    }

    private func textAround(_ ns: NSString, place: TextWindow, window: TextWindow) -> TextAroundCaret {
        TextAroundCaret(
            window: window,
            before: TextWindow.slice(ns, place.before),
            selected: TextWindow.slice(ns, place.readableSelection),
            after: TextWindow.slice(ns, place.after),
            caretCorrection: place.caret - window.caret)
    }

    /// The place of a web editor's selection in its text, or nil when it is not known. A caret at the end of a line and one
    /// at the start of the next have the same range there; `isAtStartOfText` (two round trips, only asked then) tells
    /// them apart.
    ///
    /// - Parameter textUpTo: The app's own text from the start to an offset; nil or empty when it gives none (too slow, or
    ///   its text just got shorter).
    nonisolated static func webSelection(
        _ selection: Range<Int>, in value: String, textUpTo: (Int) -> String?, isAtStartOfText: () -> Bool
    ) -> Range<Int>? {
        guard let text = textUpTo(selection.upperBound), !text.isEmpty else {
            // Without a line break before it, there is nothing the range could have left out.
            let units = Array(value.utf16.prefix(selection.upperBound))
            return units.count == selection.upperBound && !units.contains(where: WebTextPosition.isBreak) ? selection : nil
        }
        guard let found = WebTextPosition.selection(selection, of: text, in: value) else { return nil }
        guard found.isEmpty, WebTextPosition.mayBeOnNextLine(found.lowerBound, in: value), isAtStartOfText() else { return found }
        return (found.lowerBound + 1)..<(found.lowerBound + 1)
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

    /// Where the first letter of the caret's paragraph is, for fields whose font is not known (Chromium never names it).
    private func lineStartX(_ element: AXElement, text: TextAroundCaret, fieldFrame: CGRect?) -> CGFloat? {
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
    private func caretAnchor(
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

    private enum Page {
        /// nil when the element is in no web page.
        case known(host: String?)
        /// The app did not answer in time. It may be a site Tabbit is turned off for.
        case unknown
    }

    private func page(of element: AXElement) -> Page {
        switch findWebArea(containing: element, hasTimeLeft: Self.timer(Self.webAreaBudget)) {
        case .none: return .known(host: nil)
        case .unfinished: return .unknown
        case .found(let webArea):
            let url = webArea.answer(kAXURLAttribute)
            guard url.error != .cannotComplete else { return .unknown }
            return .known(host: AXCast.url(url.value).flatMap(AppCatalog.host(of:)))
        }
    }

    private func host(containing element: AXElement) -> String? {
        guard case .known(let host) = page(of: element) else { return nil }
        return host
    }

    private func webArea(containing element: AXElement, hasTimeLeft: () -> Bool) -> AXElement? {
        guard case .found(let webArea) = findWebArea(containing: element, hasTimeLeft: hasTimeLeft) else { return nil }
        return webArea
    }

    private func findWebArea(containing element: AXElement, hasTimeLeft: () -> Bool) -> WebAreaWalk.Result<AXElement> {
        if let cache = webAreaCache, CFEqual(cache.element, element.raw) { return .found(cache.webArea) }
        let earlier = webAreaProgress.flatMap { CFEqual($0.element, element.raw) ? $0.node : nil }
        webAreaProgress = nil
        var result = Self.walkUp(from: earlier ?? element, hasTimeLeft: hasTimeLeft)
        // The page can have changed since: only the whole way up tells that there is none.
        if earlier != nil, case .none = result { result = Self.walkUp(from: element, hasTimeLeft: hasTimeLeft) }
        switch result {
        case .found(let webArea): webAreaCache = (element.raw, webArea)
        case .unfinished(let node): webAreaProgress = (element.raw, node)
        case .none: break
        }
        return result
    }

    private static func walkUp(from start: AXElement, hasTimeLeft: () -> Bool) -> WebAreaWalk.Result<AXElement> {
        WebAreaWalk.up(from: start, maxDepth: maxWebAreaDepth, hasTimeLeft: hasTimeLeft) { node in
            let answer = node.answers([kAXRoleAttribute, kAXParentAttribute])
            if answer.error == .cannotComplete { return .noAnswer }
            if AXCast.string(answer.values[kAXRoleAttribute]) == AXExtraAttribute.webAreaRole { return .webArea }
            return AXCast.element(answer.values[kAXParentAttribute]).map { .parent($0) } ?? .top
        }
    }

    private static func timer(_ budget: TimeInterval) -> () -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        return { ProcessInfo.processInfo.systemUptime < deadline }
    }

    /// Breadth-first search with a budget, for when focus is outside the page (e.g. in the address bar).
    private func searchWebArea(in root: AXElement) -> AXElement? {
        let hasTimeLeft = Self.timer(Self.webAreaSearchBudget)
        var queue = [root]
        var index = 0
        while index < queue.count, index < Self.maxWebAreaSearch, hasTimeLeft() {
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
