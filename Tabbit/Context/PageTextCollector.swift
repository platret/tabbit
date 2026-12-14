import CoreGraphics
import Foundation

/// One node of an accessibility tree as the page-text collector sees it. `AXPageNode` is the live implementation;
/// tests use in-memory trees.
protocol PageNode {
    var role: String { get }
    /// The value of static text, or the title / description of a heading or link.
    var text: String? { get }
    /// Quartz global coordinates; nil when the element does not report one.
    var frame: CGRect? { get }
    func children() -> [Self]
    func isSameElement(as other: Self) -> Bool
}

enum PageRole {
    static let staticText = "AXStaticText"
    static let heading = "AXHeading"
    static let link = "AXLink"
    static let webArea = "AXWebArea"

    /// Controls, chrome and other editable fields: their text is labels or the user's own drafts, not page content.
    static let skippedSubtrees: Set<String> = [
        "AXButton", "AXCheckBox", "AXComboBox", "AXImage", "AXMenu", "AXMenuBar", "AXMenuButton", "AXPopUpButton",
        "AXRadioButton", "AXScrollBar", "AXSearchField", "AXSlider", "AXTextArea", "AXTextField", "AXToolbar",
    ]
}

struct PageTextLimits: Sendable {
    var maxNodes = 400
    var maxAncestorLevels = 8
    var aboveCharacters = 900
    var belowCharacters = 300
}

/// Collects the page text around a focused field by walking outwards from it, one ancestor at a time:
/// siblings before the field become `above` (visited nearest first, so caps cut the far end),
/// siblings after it become `below`. The field's own subtree is never read.
struct PageTextCollector {
    struct Result {
        var text: VisibleText
        var visitedNodes: Int
    }

    var limits = PageTextLimits()
    /// The visible part of the page. Subtrees more than one screen away from it are skipped.
    var viewport: CGRect?
    var deadline: ContinuousClock.Instant

    /// `path[0]` is the focused element, `path[i + 1]` the parent of `path[i]`.
    func collect<Node: PageNode>(around path: [Node]) -> Result {
        let walk = PageWalk<Node>(limits: limits, searchArea: viewport.map(Self.searchArea), deadline: deadline)
        let levels = min(path.count - 1, limits.maxAncestorLevels)
        if levels > 0 {
            for level in 1...levels {
                guard walk.canContinue else { break }
                walk.visitSiblings(of: path[level - 1], in: path[level])
            }
        }
        return Result(text: walk.text, visitedNodes: walk.visited)
    }

    /// The viewport grown by one screen up and down: text just scrolled out of view (the start of a long email)
    /// is still what the user is answering.
    static func searchArea(around viewport: CGRect) -> CGRect {
        viewport.insetBy(dx: 0, dy: -viewport.height)
    }
}

/// Long fragments seen before are repeats (quoted text, duplicated labels); short ones are kept because
/// inline runs like "and" legitimately repeat.
private let shortestDeduplicatedFragment = 16

private final class PageWalk<Node: PageNode> {
    private enum Side { case above, below }

    private struct Fragment {
        var text: String
        /// Fragments from the same parent are inline runs of one paragraph and are joined with spaces.
        var group: Int
    }

    let limits: PageTextLimits
    let searchArea: CGRect?
    let deadline: ContinuousClock.Instant

    private(set) var visited = 0
    private var above: [Fragment] = []  // reverse document order
    private var below: [Fragment] = []
    private var aboveCount = 0
    private var belowCount = 0
    private var seen = Set<String>()
    private var lastGroup = 0

    init(limits: PageTextLimits, searchArea: CGRect?, deadline: ContinuousClock.Instant) {
        self.limits = limits
        self.searchArea = searchArea
        self.deadline = deadline
    }

    var canContinue: Bool {
        hasBudget && (aboveCount < limits.aboveCharacters || belowCount < limits.belowCharacters)
    }

    var text: VisibleText {
        VisibleText(above: Self.lines(from: above.reversed()), below: Self.lines(from: below))
    }

    func visitSiblings(of child: Node, in parent: Node) {
        let siblings = parent.children()
        guard let index = siblings.firstIndex(where: { $0.isSameElement(as: child) }) else { return }
        let group = newGroup()
        for sibling in siblings[..<index].reversed() { visit(sibling, side: .above, group: group) }
        for sibling in siblings[(index + 1)...] { visit(sibling, side: .below, group: group) }
    }

    private var hasBudget: Bool {
        visited < limits.maxNodes && ContinuousClock.now < deadline
    }

    private func canContinue(_ side: Side) -> Bool {
        hasBudget && count(side) < cap(side)
    }

    private func visit(_ node: Node, side: Side, group: Int) {
        guard canContinue(side) else { return }
        visited += 1

        let role = node.role
        guard !PageRole.skippedSubtrees.contains(role) else { return }
        let frame = node.frame
        if let frame, !frame.isEmpty, let searchArea, !frame.intersects(searchArea) { return }

        if role == PageRole.staticText {
            // Zero-size static text is collapsed or hidden content.
            if let frame, frame.isEmpty { return }
            emit(node.text, side: side, group: group)
            return
        }

        let children = node.children()
        if children.isEmpty {
            if role == PageRole.heading || role == PageRole.link { emit(node.text, side: side, group: group) }
            return
        }
        // A link is an inline run of the surrounding paragraph, not a paragraph of its own.
        let childGroup = role == PageRole.link ? group : newGroup()
        let ordered = side == .above ? Array(children.reversed()) : children
        for child in ordered { visit(child, side: side, group: childGroup) }
    }

    private func emit(_ raw: String?, side: Side, group: Int) {
        guard let raw, let text = TextCleanup.normalized(raw) else { return }
        if text.count >= shortestDeduplicatedFragment {
            guard seen.insert(text).inserted else { return }
        }

        let room = cap(side) - count(side)
        guard room > 0 else { return }
        let kept: String
        if text.count <= room {
            kept = text
        } else {
            kept = side == .above ? TextTrim.keepingEnd(of: text, limit: room) : TextTrim.keepingStart(of: text, limit: room)
        }

        let fragment = Fragment(text: kept, group: group)
        switch side {
        case .above:
            above.append(fragment)
            aboveCount = kept.count < text.count ? limits.aboveCharacters : aboveCount + kept.count + 1
        case .below:
            below.append(fragment)
            belowCount = kept.count < text.count ? limits.belowCharacters : belowCount + kept.count + 1
        }
    }

    private func newGroup() -> Int {
        lastGroup += 1
        return lastGroup
    }

    private func count(_ side: Side) -> Int { side == .above ? aboveCount : belowCount }
    private func cap(_ side: Side) -> Int { side == .above ? limits.aboveCharacters : limits.belowCharacters }

    private static func lines(from fragments: [Fragment]) -> [String] {
        var lines: [String] = []
        var previousGroup: Int?
        for fragment in fragments {
            if fragment.group == previousGroup, let last = lines.popLast() {
                let glue = fragment.text.first.map(isClosingPunctuation) == true ? "" : " "
                lines.append(last + glue + fragment.text)
            } else {
                lines.append(fragment.text)
            }
            previousGroup = fragment.group
        }
        return lines
    }

    private static func isClosingPunctuation(_ character: Character) -> Bool {
        ".,;:!?)]}…".contains(character)
    }
}
