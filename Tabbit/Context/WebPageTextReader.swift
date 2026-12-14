import ApplicationServices
import Foundation
import os

protocol WebPageTextReading: Sendable {
    /// Text of the web page around `element`, or nil when the element is not inside an AXWebArea.
    func pageText(around element: AXUIElement) async -> VisibleText?
}

/// Reads page text from browsers and Electron apps through the accessibility tree.
struct WebPageTextReader: WebPageTextReading {
    var limits = PageTextLimits()
    /// Per-call IPC timeout, in seconds.
    var messagingTimeout: Float = 0.05
    /// Hard stop for the whole walk; the caller's own deadline is shorter, a late result still fills the cache.
    var walkBudget: Duration = .milliseconds(250)
    /// How far up to look for the AXWebArea. Deeply nested editors (Gmail, Notion) sit 20 to 40 levels down.
    var maxClimb = 64

    private static let queue = DispatchQueue(label: "app.tabbit.Tabbit.context.accessibility", qos: .userInitiated)
    private static let logger = Logger(subsystem: Brand.bundleID, category: "Context")

    func pageText(around element: AXUIElement) async -> VisibleText? {
        let reference = AXElementReference(element: element)
        return await withCheckedContinuation { continuation in
            Self.queue.async {
                continuation.resume(returning: readSynchronously(around: reference.element))
            }
        }
    }

    private func readSynchronously(around element: AXUIElement) -> VisibleText? {
        let started = ContinuousClock.now
        guard let (path, webArea) = climbToWebArea(from: element) else { return nil }

        let collector = PageTextCollector(limits: limits, viewport: webArea.frame, deadline: started + walkBudget)
        let result = collector.collect(around: path)

        let elapsed = ContextClock.milliseconds(since: started)
        Self.logger.debug("Page walk: \(result.visitedNodes) nodes, \(result.text.characterCount) chars, \(elapsed) ms")
        return result.text.nonEmpty
    }

    /// The focused element and up to `limits.maxAncestorLevels` of its ancestors, plus the enclosing web area.
    private func climbToWebArea(from element: AXUIElement) -> (path: [AXPageNode], webArea: AXPageNode)? {
        var path = [AXPageNode(element, timeout: messagingTimeout)]
        var ancestor = AXPageNode.roleAndParent(of: element, timeout: messagingTimeout)?.parent
        for _ in 0..<maxClimb {
            guard let current = ancestor,
                  let (role, parent) = AXPageNode.roleAndParent(of: current, timeout: messagingTimeout)
            else { return nil }
            let node = AXPageNode(current, timeout: messagingTimeout)
            if path.count <= limits.maxAncestorLevels { path.append(node) }
            if role == PageRole.webArea { return (path, node) }
            ancestor = parent
        }
        return nil
    }
}

/// Lets an element cross into background work. AXUIElement is an immutable CF reference and the
/// accessibility API may be called from any thread.
struct AXElementReference: @unchecked Sendable {
    let element: AXUIElement
}

enum ContextClock {
    static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let (seconds, attoseconds) = (ContinuousClock.now - start).components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}
