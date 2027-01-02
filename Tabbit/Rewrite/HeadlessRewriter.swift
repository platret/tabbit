import AppKit
import os

/// Shows that a rewrite runs without the panel. Rects are in AppKit global coordinates.
@MainActor
protocol RewriteProgressPresenting: AnyObject {
    func begin(at selectionEnd: CGRect)
    /// The rewrite is in the text.
    func succeed()
    /// Nothing was replaced; `message` says why.
    func end(message: String, near anchor: CGRect)
    func hide()
}

/// Runs a preset on the selection without the panel and replaces the text when the result is ready (the preset shortcuts).
///
/// No panel holds the keyboard meanwhile, so the user can move on. Any key, a click or another app stops the rewrite, and
/// the selection is compared once more before anything is replaced.
@MainActor
final class HeadlessRewriter {
    typealias Rewrite = @MainActor (_ text: String, _ instruction: RewriteInstruction) async throws -> String

    static var stoppedMessage: String { tr("Rewrite stopped") }
    static var copiedMessage: String { tr("Copied — paste it where you want it") }

    private let focus: FocusReading
    private let reader: RewriteTargetReader
    private let inserter: TextInserting
    private let progress: RewriteProgressPresenting
    private let rewrite: Rewrite
    private let copy: @MainActor (String) -> Void
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Rewrite")

    private var task: Task<Void, Never>?
    /// nil while the selection is still being read.
    private var target: RewriteTarget?
    /// The app in front when the shortcut was pressed.
    private var appBundleID: String?

    /// - Parameters:
    ///   - rewrite: loads the model if needed and returns the finished text.
    ///   - copy: puts a result that could not go into the text on the clipboard.
    init(focus: FocusReading, reader: RewriteTargetReader, inserter: TextInserting, progress: RewriteProgressPresenting,
         rewrite: @escaping Rewrite, copy: @escaping @MainActor (String) -> Void) {
        self.focus = focus
        self.reader = reader
        self.inserter = inserter
        self.progress = progress
        self.rewrite = rewrite
        self.copy = copy
    }

    var isRunning: Bool { task != nil }

    /// Starts over when a rewrite is already running.
    func run(_ instruction: RewriteInstruction) {
        cancel()
        appBundleID = focus.frontmostApp()?.bundleID
        task = Task { [weak self] in await self?.perform(instruction) }
    }

    /// Stops without a message.
    func cancel() {
        finish()
        progress.hide()
    }

    // MARK: What the user does meanwhile

    /// Runs inside the event tap: decides at once. Esc only stops the rewrite; any other key also does what it always does.
    func handle(_ key: KeyStroke) -> KeyDecision {
        guard isRunning else { return .passThrough }
        stop()
        return key.keyCode == KeyClassifier.escapeKeyCode ? .swallow : .passThrough
    }

    func clicked() {
        if isRunning { stop() }
    }

    /// A scroll, a click, another window or another app. Where Accessibility shows the selection, scrolling is fine: the
    /// check before replacing finds a selection that moved. Elsewhere nothing would, so the rewrite stops.
    func caretMayHaveMoved() {
        guard isRunning else { return }
        if target?.readFromAccessibility != true || focus.frontmostApp()?.bundleID != appBundleID { stop() }
    }

    private func stop() {
        let anchor = anchor
        finish()
        progress.end(message: Self.stoppedMessage, near: anchor)
    }

    // MARK: Running

    private func perform(_ instruction: RewriteInstruction) async {
        // In a task of its own: a stopped rewrite must not cut the copying short, which gives the clipboard back.
        let reading = await Task { [reader] in await reader.read() }.value
        guard !Task.isCancelled else { return }
        switch reading {
        case .refused(let message, let anchor):
            finish()
            progress.end(message: message, near: anchor)
        case .target(let target):
            self.target = target
            progress.begin(at: target.field.flatMap(RewriteSelectionGeometry.selectionEndRect(in:))
                ?? RewriteSelectionGeometry.mouseRect)
            do {
                let result = try await rewrite(target.originalText, instruction)
                // A cancelled stream ends early without an error, so half a result can arrive here.
                guard !Task.isCancelled else { return }
                replace(target, with: result)
            } catch {
                guard !Task.isCancelled else { return }
                logger.error("Headless rewrite failed: \(error.localizedDescription, privacy: .public)")
                let anchor = anchor
                finish()
                progress.end(message: Self.message(for: error), near: anchor)
            }
        }
    }

    private func replace(_ target: RewriteTarget, with result: String) {
        let replacement = RewriteOutputCleaner.restoringSurroundingWhitespace(of: target.originalText, to: result)
        let anchor = anchor
        finish()
        guard let field = target.field, reader.isUnchanged(target, samePlace: true),
              inserter.replaceSelection(with: replacement, in: field) else {
            copy(replacement)
            progress.end(message: Self.copiedMessage, near: anchor)
            logger.info("The rewrite could not go into the text; copied it instead")
            return
        }
        progress.succeed()
        logger.info("Replaced a selection of \(target.originalText.count) characters headless")
    }

    private func finish() {
        task?.cancel()
        task = nil
        target = nil
        appBundleID = nil
    }

    private var anchor: CGRect {
        target?.field.flatMap(RewriteTargetReader.caretAnchor(in:)) ?? RewriteSelectionGeometry.mouseRect
    }

    private static func message(for error: Error) -> String {
        (error as? TabbitIntentError)?.message ?? RewriteInstruction.failedMessage(translating: false, reason: error.localizedDescription)
    }
}
