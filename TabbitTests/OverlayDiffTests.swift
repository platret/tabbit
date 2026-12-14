import XCTest
@testable import Tabbit

final class OverlayDiffTests: XCTestCase {
    private func diff(_ old: String, _ new: String) -> [DiffSegment] {
        CharacterDiff.segments(from: old, to: new)
    }

    private func assertRebuilds(_ old: String, _ new: String, file: StaticString = #filePath, line: UInt = #line) {
        let segments = diff(old, new)
        let rebuiltOld = segments.filter { $0.kind != .added }.map(\.text).joined()
        let rebuiltNew = segments.filter { $0.kind != .removed }.map(\.text).joined()
        XCTAssertEqual(rebuiltOld, old, file: file, line: line)
        XCTAssertEqual(rebuiltNew, new, file: file, line: line)
        for (left, right) in zip(segments, segments.dropFirst()) {
            XCTAssertNotEqual(left.kind, right.kind, "neighbouring segments must be merged", file: file, line: line)
            XCTAssertFalse(left.kind == .added && right.kind == .removed,
                           "removals must come before additions", file: file, line: line)
        }
    }

    func testIdenticalWordsAreOneUnchangedSegment() {
        XCTAssertEqual(diff("hello", "hello"), [DiffSegment(kind: .unchanged, text: "hello")])
    }

    func testEmptyInputs() {
        XCTAssertEqual(diff("", ""), [])
        XCTAssertEqual(diff("", "new"), [DiffSegment(kind: .added, text: "new")])
        XCTAssertEqual(diff("old", ""), [DiffSegment(kind: .removed, text: "old")])
    }

    func testMissingLetterIsAdded() {
        XCTAssertEqual(diff("helo", "hello"), [
            DiffSegment(kind: .unchanged, text: "hel"),
            DiffSegment(kind: .added, text: "l"),
            DiffSegment(kind: .unchanged, text: "o"),
        ])
    }

    func testExtraLetterIsRemoved() {
        XCTAssertEqual(diff("helllo", "hello"), [
            DiffSegment(kind: .unchanged, text: "hell"),
            DiffSegment(kind: .removed, text: "l"),
            DiffSegment(kind: .unchanged, text: "o"),
        ])
    }

    func testWrongLetterIsRemovedThenAdded() {
        XCTAssertEqual(diff("wprd", "word"), [
            DiffSegment(kind: .unchanged, text: "w"),
            DiffSegment(kind: .removed, text: "p"),
            DiffSegment(kind: .added, text: "o"),
            DiffSegment(kind: .unchanged, text: "rd"),
        ])
    }

    func testTranspositionKeepsTheLongestCommonPart() {
        let segments = diff("teh", "the")
        XCTAssertEqual(segments.filter { $0.kind == .unchanged }.map(\.text).joined().count, 2)
        assertRebuilds("teh", "the")
    }

    func testSwappedVowels() {
        XCTAssertEqual(diff("recieve", "receive"), [
            DiffSegment(kind: .unchanged, text: "rec"),
            DiffSegment(kind: .removed, text: "i"),
            DiffSegment(kind: .unchanged, text: "e"),
            DiffSegment(kind: .added, text: "i"),
            DiffSegment(kind: .unchanged, text: "ve"),
        ])
    }

    func testCompletelyDifferentWordsGroupRemovalsFirst() {
        XCTAssertEqual(diff("abc", "xyz"), [
            DiffSegment(kind: .removed, text: "abc"),
            DiffSegment(kind: .added, text: "xyz"),
        ])
    }

    func testGraphemeClustersCountAsOneCharacter() {
        XCTAssertEqual(diff("cafe", "café"), [
            DiffSegment(kind: .unchanged, text: "caf"),
            DiffSegment(kind: .removed, text: "e"),
            DiffSegment(kind: .added, text: "é"),
        ])
        assertRebuilds("👍🏽ok", "ok👍🏽")
    }

    func testRebuildsBothWordsForManyPairs() {
        let pairs = [
            ("definately", "definitely"), ("occured", "occurred"), ("seperate", "separate"),
            ("acommodate", "accommodate"), ("wierd", "weird"), ("Tabit", "Tabbit"), ("a", "b"),
        ]
        for (old, new) in pairs {
            assertRebuilds(old, new)
        }
    }

    func testHugeInputFallsBackToReplaceAll() {
        let old = String(repeating: "a", count: 600)
        let new = String(repeating: "b", count: 600)
        XCTAssertEqual(diff(old, new), [
            DiffSegment(kind: .removed, text: old),
            DiffSegment(kind: .added, text: new),
        ])
    }
}
