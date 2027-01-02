import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

/// Reads the focused text field of the frontmost app through the Accessibility API.
///
/// One `snapshot()` costs a handful of IPC round trips: a batched attribute read, one or two text reads (two
/// more at a line end in web editors), one to three caret probes, a font read, the window title and (in browsers) the page URL.
///
/// Split over the `AXFocusReader+….swift` files. What they share can't be `private`, but only they may use it.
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
    let apps: RunningAppRegistry
    private let isSecureInputEnabled: () -> Bool
    private let isBlockedHost: @MainActor (String) -> Bool
    /// The last focused element and the web area that contains it, so typing in one page
    /// does not walk the tree on every keystroke.
    var webAreaCache: (element: AXUIElement, webArea: AXElement)?
    /// How far the way up from the focused element got when its time ran out.
    var webAreaProgress: (element: AXUIElement, node: AXElement)?
    /// The last exact caret, to estimate the caret when a later read gets no geometry.
    var caretMemory = CaretMemory()
    /// Slow caret probes that failed recently in the focused element, skipped for a while.
    var probeHistory = CaretProbeHistory()
    /// The element that last gave an exact caret.
    var elementWithGeometry: AXUIElement?
    /// The element whose text geometry is known to be switched off, until it gives an exact caret.
    var elementWithoutGeometry: AXUIElement?
    /// The app being read, whose web accessibility is asked for. The field itself can belong to another process (Teams).
    var webAppPID: pid_t = 0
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
    func isBrowser(_ app: RunningAppRegistry.AppInfo) -> Bool {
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

    struct TextAroundCaret {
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
}
