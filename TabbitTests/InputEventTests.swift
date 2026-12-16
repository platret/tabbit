import AppKit
import XCTest
@testable import Tabbit

final class InputEventTests: XCTestCase {
    // MARK: Marker

    func testMarkerTagsAndRecognisesOurEvents() throws {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        XCTAssertFalse(SyntheticEvent.isSynthetic(event))
        SyntheticEvent.tag(event)
        XCTAssertTrue(SyntheticEvent.isSynthetic(event))

        let other = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        other.setIntegerValueField(.eventSourceUserData, value: 42)
        XCTAssertFalse(SyntheticEvent.isSynthetic(other))
    }

    // MARK: Routing

    func testKeyRouting() {
        XCTAssertEqual(EventRoute(type: .keyDown, isSynthetic: false, isSecureInputEnabled: false), .key)
        XCTAssertEqual(EventRoute(type: .keyDown, isSynthetic: true, isSecureInputEnabled: false), .ignore)
        XCTAssertEqual(EventRoute(type: .keyDown, isSynthetic: false, isSecureInputEnabled: true), .ignore)
    }

    func testMouseAndScrollOnlyNotify() {
        XCTAssertEqual(EventRoute(type: .leftMouseDown, isSynthetic: false, isSecureInputEnabled: false), .click,
                       "a left click may also put the caret into another field")
        for type in [CGEventType.rightMouseDown, .otherMouseDown, .scrollWheel] {
            XCTAssertEqual(EventRoute(type: type, isSynthetic: false, isSecureInputEnabled: false), .caretMayHaveMoved)
        }
        XCTAssertEqual(EventRoute(type: .keyUp, isSynthetic: false, isSecureInputEnabled: false), .ignore)
    }

    @MainActor
    func testAClickIsDeliveredAfterTheCaretNotification() {
        var calls: [String] = []
        EventTapKeyMonitor.deliver(clicked: true, caretMayHaveMoved: { calls.append("caret") }, click: { calls.append("click") })
        XCTAssertEqual(calls, ["caret", "click"], "the caret handler drops pending work, so the click comes second")

        calls.removeAll()
        EventTapKeyMonitor.deliver(clicked: false, caretMayHaveMoved: { calls.append("caret") }, click: { calls.append("click") })
        XCTAssertEqual(calls, ["caret"], "a scroll or right click is no click")

        calls.removeAll()
        EventTapKeyMonitor.deliver(clicked: true, caretMayHaveMoved: nil, click: { calls.append("click") })
        XCTAssertEqual(calls, ["click"])
    }

    func testDisabledTapIsReenabled() {
        XCTAssertEqual(EventRoute(type: .tapDisabledByTimeout, isSynthetic: false, isSecureInputEnabled: false),
                       .reenableTap)
        XCTAssertEqual(EventRoute(type: .tapDisabledByUserInput, isSynthetic: false, isSecureInputEnabled: false),
                       .reenableTap)
    }

    func testEventMaskCoversObservedTypes() {
        let mask = EventRoute.eventMask
        for type in EventRoute.observedTypes {
            XCTAssertNotEqual(mask & (CGEventMask(1) << CGEventMask(type.rawValue)), 0)
        }
        XCTAssertEqual(mask & (CGEventMask(1) << CGEventMask(CGEventType.keyUp.rawValue)), 0)
    }

    // MARK: Key strokes

    func testKeyStrokeFromEvent() throws {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: true))
        event.flags = [.maskShift, .maskAlphaShift, CGEventFlags(rawValue: 0x2)]  // 0x2: device-dependent bit
        var units: [UniChar] = Array("~".utf16)
        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)

        let stroke = KeyStroke(event: event)
        XCTAssertEqual(stroke.keyCode, 50)
        XCTAssertEqual(stroke.characters, "~")
        XCTAssertEqual(stroke.modifiers, [.shift, .capsLock])
        XCTAssertTrue(stroke.isRepeat)
    }

    func testTabKeyStrokeTakesCharactersFromTheLayout() throws {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: true))
        event.flags = []
        let stroke = KeyStroke(event: event)
        XCTAssertEqual(stroke.keyCode, 48)
        XCTAssertEqual(stroke.characters, "\t")
        XCTAssertEqual(stroke.modifiers, [])
        XCTAssertFalse(stroke.isRepeat)
    }

    // MARK: Chunking

    func testShortTextIsOneChunk() {
        XCTAssertEqual(UnicodeChunker.chunks("hello world"), [Array("hello world".utf16)])
        XCTAssertEqual(UnicodeChunker.chunks(""), [])
    }

    func testLongTextIsSplitAtTwentyUnits() {
        let text = String(repeating: "abcde", count: 9)  // 45 units
        let chunks = UnicodeChunker.chunks(text)
        XCTAssertEqual(chunks.map(\.count), [20, 20, 5])
        XCTAssertEqual(String(utf16CodeUnits: chunks.flatMap { $0 }, count: 45), text)
    }

    func testChunksKeepGraphemeClustersWhole() {
        let text = String(repeating: "a", count: 19) + "😀b"
        let chunks = UnicodeChunker.chunks(text)
        XCTAssertEqual(chunks.map(\.count), [19, 3])
        for chunk in chunks { XCTAssertFalse(UTF16.isLeadSurrogate(chunk.last!)) }
    }

    func testOversizedClusterIsSplitBetweenScalars() {
        // A ZWJ family is one Character of 11 UTF-16 units; with a limit of 4 it must split by scalar.
        let family = "👨‍👩‍👧"
        let chunks = UnicodeChunker.chunks(family, maxUnits: 4)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 4 })
        XCTAssertEqual(String(utf16CodeUnits: chunks.flatMap { $0 }, count: family.utf16.count), family)
        for chunk in chunks {
            XCTAssertFalse(UTF16.isLeadSurrogate(chunk.last!))
            XCTAssertFalse(UTF16.isTrailSurrogate(chunk.first!))
        }
    }

    // MARK: Keyboard layout

    func testKeyCodeLookupUsesTheLayout() {
        let dvorak: [CGKeyCode: String] = [9: ".", 47: "v", 0: "a"]
        XCTAssertEqual(KeyboardLayout.keyCode(typing: "v", translate: { dvorak[$0] }), 47)
        let qwerty: [CGKeyCode: String] = [9: "v"]
        XCTAssertEqual(KeyboardLayout.keyCode(typing: "v", translate: { qwerty[$0] }), 9)
        let cyrillic: [CGKeyCode: String] = [9: "м"]
        XCTAssertNil(KeyboardLayout.keyCode(typing: "v", translate: { cyrillic[$0] }))
    }

    @MainActor
    func testCurrentLayoutCanTypeV() {
        XCTAssertNotNil(KeyboardLayout.currentKeyCode(typing: "v"))
    }
}
