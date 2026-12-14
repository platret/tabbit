import CoreGraphics
import XCTest
@testable import Tabbit

/// In-memory accessibility tree for the page-text collector.
private final class FakeNode: PageNode {
    let role: String
    let text: String?
    let frame: CGRect?
    private(set) weak var parent: FakeNode?
    private let kids: [FakeNode]

    init(_ role: String, text: String? = nil, frame: CGRect? = nil, _ children: [FakeNode] = []) {
        self.role = role
        self.text = text
        self.frame = frame
        kids = children
        for child in children { child.parent = self }
    }

    func children() -> [FakeNode] { kids }
    func isSameElement(as other: FakeNode) -> Bool { self === other }

    /// This node and its ancestors, nearest first, as the reader passes them to the collector.
    var path: [FakeNode] { Array(sequence(first: self, next: { $0.parent })) }

    static func text(_ value: String, frame: CGRect? = nil) -> FakeNode {
        FakeNode(PageRole.staticText, text: value, frame: frame)
    }

    static func group(_ children: [FakeNode], frame: CGRect? = nil) -> FakeNode {
        FakeNode("AXGroup", frame: frame, children)
    }

    static func field(_ draft: String) -> FakeNode {
        FakeNode("AXTextArea", [.text(draft)])
    }
}

final class ContextPageTextTests: XCTestCase {
    private let viewport = CGRect(x: 0, y: 0, width: 1000, height: 800)

    /// Parents are weak, so the root must outlive the walk.
    private func collect(_ field: FakeNode, in root: FakeNode, limits: PageTextLimits = PageTextLimits()) -> PageTextCollector.Result {
        withExtendedLifetime(root) {
            PageTextCollector(limits: limits, viewport: viewport, deadline: .now + .seconds(10)).collect(around: field.path)
        }
    }

    func testCollectsTextAboveAndBelowInDocumentOrderWithoutTheFieldsOwnText() {
        let field = FakeNode.field("my private draft")
        let root = FakeNode(PageRole.webArea, frame: viewport, [
            FakeNode(PageRole.heading, [.text("Inbox")]),
            .group([.text("Hi Sam,")]),
            .group([.text("Can you send the deck before Friday?")]),
            .group([.group([field])]),
            .group([.text("Sent from my phone")]),
        ])

        let text = collect(field, in: root).text

        XCTAssertEqual(text.above, ["Inbox", "Hi Sam,", "Can you send the deck before Friday?"])
        XCTAssertEqual(text.below, ["Sent from my phone"])
        XCTAssertFalse(text.lines.joined().contains("draft"))
    }

    func testSkipsControlsHiddenTextAndSubtreesFarOffscreen() {
        let field = FakeNode.field("draft")
        let root = FakeNode(PageRole.webArea, frame: viewport, [
            FakeNode("AXButton", [.text("Send now")]),
            .text("Collapsed text", frame: CGRect(x: 10, y: 10, width: 0, height: 14)),
            .group([.text("Far below the page")], frame: CGRect(x: 0, y: 5000, width: 500, height: 40)),
            .group([.text("Just scrolled out of view")], frame: CGRect(x: 0, y: -300, width: 500, height: 40)),
            .text("No frame reported"),
            field,
        ])

        let above = collect(field, in: root).text.above

        XCTAssertEqual(above, ["Just scrolled out of view", "No frame reported"])
    }

    func testJoinsInlineRunsAndLinksIntoOneLine() {
        let field = FakeNode.field("draft")
        let root = FakeNode(PageRole.webArea, frame: viewport, [
            .group([.text("Read"), FakeNode(PageRole.link, [.text("the launch plan")]), .text(", then reply.")]),
            .group([FakeNode(PageRole.link, text: "Open in new tab")]),
            field,
        ])

        XCTAssertEqual(collect(field, in: root).text.above, ["Read the launch plan, then reply.", "Open in new tab"])
    }

    func testDropsLongRepeatsButKeepsShortRepeatedWords() {
        let field = FakeNode.field("draft")
        let root = FakeNode(PageRole.webArea, frame: viewport, [
            .group([.text("This quoted sentence appears twice")]),
            .group([.text("Reply")]),
            .group([.text("This quoted sentence appears twice")]),
            .group([.text("Reply")]),
            field,
        ])

        let above = collect(field, in: root).text.above

        XCTAssertEqual(above.filter { $0 == "Reply" }.count, 2)
        XCTAssertEqual(above.filter { $0.hasPrefix("This quoted") }.count, 1)
    }

    func testKeepsTheTextNearestAboveTheFieldWhenCapped() {
        let field = FakeNode.field("draft")
        let paragraphs = (1...30).map { FakeNode.group([.text("Paragraph number \($0) of the thread")]) }
        let root = FakeNode(PageRole.webArea, frame: viewport, paragraphs + [field])

        var limits = PageTextLimits()
        limits.aboveCharacters = 100
        let above = collect(field, in: root, limits: limits).text.above

        XCTAssertEqual(above.last, "Paragraph number 30 of the thread")
        XCTAssertFalse(above.contains("Paragraph number 1 of the thread"))
        XCTAssertLessThanOrEqual(TextTrim.joinedCount(above), 100)
        XCTAssertTrue(above.first?.hasPrefix("…") ?? false, "the farthest kept line is cut from its start")
    }

    func testStopsAtTheNodeBudget() {
        let field = FakeNode.field("draft")
        let feed = (1...500).map { FakeNode.group([.text("Post \($0)")]) }
        let root = FakeNode(PageRole.webArea, frame: viewport, feed + [field])

        var limits = PageTextLimits()
        limits.maxNodes = 40
        let result = collect(field, in: root, limits: limits)

        XCTAssertLessThanOrEqual(result.visitedNodes, 40)
        XCTAssertEqual(result.text.above.last, "Post 500")
    }

    func testDoesNotClimbPastTheAncestorLimit() {
        let field = FakeNode.field("draft")
        let root = FakeNode(PageRole.webArea, frame: viewport, [
            .text("Three levels up"),
            .group([.text("Two levels up"), .group([.text("Sibling"), field])]),
        ])

        var limits = PageTextLimits()
        limits.maxAncestorLevels = 2
        XCTAssertEqual(collect(field, in: root, limits: limits).text.above, ["Two levels up", "Sibling"])

        limits.maxAncestorLevels = 3
        XCTAssertEqual(collect(field, in: root, limits: limits).text.above, ["Three levels up", "Two levels up", "Sibling"])
    }

    func testAnExpiredDeadlineReadsNothing() {
        let field = FakeNode.field("draft")
        let root = FakeNode(PageRole.webArea, frame: viewport, [.text("Hello"), field])

        let result = withExtendedLifetime(root) {
            PageTextCollector(viewport: viewport, deadline: .now - .seconds(1)).collect(around: field.path)
        }

        XCTAssertTrue(result.text.isEmpty)
        XCTAssertEqual(result.visitedNodes, 0)
    }

    /// A social feed of 200 posts (about 3,000 nodes) with the reply box in the middle.
    /// This measures the walk's own cost; on a live tree each visited node adds one batched AX call.
    func testWalkLatencyOnALargeFeed() {
        let field = FakeNode.field("draft")
        let posts = (1...200).map { index -> FakeNode in
            .group([
                FakeNode(PageRole.link, [.text("Author \(index)")]),
                .text("· \(index)h"),
                .group([.text("Post \(index) talks about the release schedule and asks a question")]),
                .group([FakeNode("AXButton", [.text("Reply")]), FakeNode("AXButton", [.text("Repost")])]),
                .group((1...4).map { .group([.text("Reaction \($0)")]) }),
            ])
        }
        let reply = FakeNode.group([.group([field])])
        let root = FakeNode(PageRole.webArea, frame: viewport, Array(posts[..<100]) + [reply] + Array(posts[100...]))

        var result: PageTextCollector.Result?
        measure {
            result = collect(field, in: root)
        }

        XCTAssertLessThanOrEqual(result?.visitedNodes ?? .max, PageTextLimits().maxNodes)
        XCTAssertTrue(result?.text.above.contains { $0.contains("Post 100 talks") } ?? false)
        XCTAssertTrue(result?.text.below.first?.contains("Author 101") ?? false)
    }
}
