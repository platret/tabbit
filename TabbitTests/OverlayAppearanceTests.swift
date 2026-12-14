import XCTest
@testable import Tabbit

final class OverlayAppearanceTests: XCTestCase {
    func testSchemeFollowsSampleWhenPresent() {
        XCTAssertEqual(OverlayScheme.resolve(backgroundLuminance: 0.1, systemIsDark: false), .dark)
        XCTAssertEqual(OverlayScheme.resolve(backgroundLuminance: 0.9, systemIsDark: true), .light)
    }

    func testSchemeFallsBackToSystemAppearance() {
        XCTAssertEqual(OverlayScheme.resolve(backgroundLuminance: nil, systemIsDark: true), .dark)
        XCTAssertEqual(OverlayScheme.resolve(backgroundLuminance: nil, systemIsDark: false), .light)
    }

    func testDominantLuminanceIgnoresTextGlyphs() throws {
        // A dark field (RGB 40) with 30 % white text pixels.
        let background: [UInt8] = [40, 40, 40, 255]
        let glyph: [UInt8] = [255, 255, 255, 255]
        let pixels = Array([[UInt8]](repeating: background, count: 70).joined())
            + Array([[UInt8]](repeating: glyph, count: 30).joined())
        let luminance = try XCTUnwrap(BackgroundLuminance.dominant(inRGBA: pixels))
        XCTAssertEqual(luminance, 40.0 / 255, accuracy: 0.001)
    }

    func testDominantLuminanceOfLightField() throws {
        let pixels = Array([[UInt8]](repeating: [250, 250, 250, 255], count: 10).joined())
            + [0, 0, 0, 255]
        let luminance = try XCTUnwrap(BackgroundLuminance.dominant(inRGBA: pixels))
        XCTAssertGreaterThan(luminance, 0.95)
    }

    func testDominantLuminanceOfNothingIsNil() {
        XCTAssertNil(BackgroundLuminance.dominant(inRGBA: []))
    }

    func testDominantLuminanceReadsCGImage() throws {
        let width = 8
        let height = 4
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for index in stride(from: 0, to: bytes.count, by: 4) {
            bytes[index] = 20
            bytes[index + 1] = 20
            bytes[index + 2] = 20
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let luminance = try XCTUnwrap(BackgroundLuminance.dominant(in: image))
        XCTAssertLessThan(luminance, 0.15)
    }

    func testSampleRectIsTheStripLeftOfTheCaretInsideTheField() throws {
        let caret = CGRect(x: 200, y: 300, width: 1, height: 18)
        let wide = try XCTUnwrap(FieldBackgroundSampler.sampleRect(caret: caret, field: CGRect(x: 50, y: 290, width: 400, height: 40)))
        XCTAssertEqual(wide, CGRect(x: 160, y: 300, width: 39, height: 18))

        let nearStart = try XCTUnwrap(FieldBackgroundSampler.sampleRect(caret: caret, field: CGRect(x: 180, y: 290, width: 400, height: 40)))
        XCTAssertEqual(nearStart.minX, 182)
        XCTAssertEqual(nearStart.maxX, 199)
    }

    func testNoSampleRectAtTheVeryStartOfTheField() {
        let caret = CGRect(x: 52, y: 300, width: 1, height: 18)
        XCTAssertNil(FieldBackgroundSampler.sampleRect(caret: caret, field: CGRect(x: 50, y: 290, width: 400, height: 40)))
    }
}
