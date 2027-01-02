import XCTest
@testable import Tabbit

/// The way up from a text box to its page: it stops in time, and never takes "no answer" for "no page".
final class InputWebAreaWalkTests: XCTestCase {
    /// Elements are numbers, their parent is the next one; the page is number 10.
    private func walk(from start: Int = 0, page: Int? = 10, top: Int = 12, silent: Set<Int> = [], steps: Int = .max) -> String {
        var left = steps
        let result = WebAreaWalk.up(from: start, maxDepth: 50, hasTimeLeft: { left > 0 }) { node -> WebAreaWalk.Step<Int> in
            left -= 1
            if silent.contains(node) { return .noAnswer }
            if node == page { return .webArea }
            return node == top ? .top : .parent(node + 1)
        }
        switch result {
        case .found(let node): return "found \(node)"
        case .none: return "none"
        case .unfinished(let node): return "unfinished \(node)"
        }
    }

    func testFindsThePageOrTellsThereIsNone() {
        XCTAssertEqual(walk(), "found 10")
        XCTAssertEqual(walk(page: nil), "none")
    }

    func testAPageDeeperThanOneReadGoesIsNotTakenForNoPage() {
        XCTAssertEqual(walk(page: 80, top: 100), "unfinished 50")
        XCTAssertEqual(walk(from: 50, page: 80, top: 100), "found 80")
    }

    func testGoesOnWhereItsTimeRanOut() {
        XCTAssertEqual(walk(steps: 4), "unfinished 4")
        XCTAssertEqual(walk(from: 4, steps: 7), "found 10")
        XCTAssertEqual(walk(steps: 0), "unfinished 0")
    }

    func testAnAppThatDoesNotAnswerIsNotTakenForNoPage() {
        XCTAssertEqual(walk(silent: [3]), "unfinished 3")
    }
}
