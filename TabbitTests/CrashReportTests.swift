import XCTest
@testable import Tabbit

/// What the "Not working here?" report takes from a crash report of macOS, and what it leaves out.
final class CrashReportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CrashReportTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func report(version: String = "0.8.0", bundleID: String? = Bundle.main.bundleIdentifier) -> Data {
        let header: [String: Any] = [
            "app_name": "Tabbit", "app_version": version, "build_version": "18", "bundleID": bundleID ?? "",
            "timestamp": "2026-12-30 21:14:05.00 +0100",
        ]
        let body: [String: Any] = [
            "procPath": "/Users/maya/Applications/Tabbit.app/Contents/MacOS/Tabbit",
            "exception": ["type": "EXC_BREAKPOINT", "signal": "SIGTRAP", "codes": "0x1"],
            "asi": ["libswiftCore.dylib": ["Fatal error: my secret plan"]],
            "threads": [
                ["frames": [["imageIndex": 0, "imageOffset": 1]]],
                ["triggered": true, "frames": [
                    ["imageIndex": 1, "imageOffset": 11, "symbol": "abort"],
                    ["imageIndex": 1, "imageOffset": 12],
                    ["imageIndex": 0, "imageOffset": 4242, "symbol": "main"],
                    ["imageIndex": 9, "imageOffset": 1],
                    ["imageIndex": 0, "imageOffset": 77],
                ]],
            ],
            "usedImages": [["name": "Tabbit", "path": "/Users/maya/Applications"], ["name": "libswiftCore.dylib"]],
        ]
        return try! JSONSerialization.data(withJSONObject: header) + Data("\n".utf8) + JSONSerialization.data(withJSONObject: body)
    }

    func testTakesTheKindAndThePlaceAndNoMessages() throws {
        let crash = try XCTUnwrap(CrashReport.parse(report()))
        XCTAssertEqual(crash.summary, "2026-12-30, 0.8.0 18, EXC_BREAKPOINT SIGTRAP")
        XCTAssertEqual(crash.place, "libswiftCore.dylib+12 < Tabbit+4242 < Tabbit+77")
        for secret in ["secret", "maya", "/"] {
            XCTAssertFalse((crash.summary + crash.place).contains(secret), secret)
        }
    }

    func testTextWhereANameBelongsIsDropped() throws {
        let crash = try XCTUnwrap(CrashReport.parse(report(version: "my secret plan")))
        XCTAssertEqual(crash.version, "18")
    }

    func testOnlyRecentCrashesOfTabbitCount() throws {
        XCTAssertNil(CrashReport.latest(in: folder))
        try report(version: "0.7.0").write(to: folder.appendingPathComponent("Tabbit-2026-12-01-100000.ips"))
        try report(version: "9.9").write(to: folder.appendingPathComponent("Other-2026-12-30-100000.ips"))
        try report(bundleID: "com.example.other").write(to: folder.appendingPathComponent("Tabbit-other.ips"))
        try Data("no JSON".utf8).write(to: folder.appendingPathComponent("Tabbit-broken.ips"))
        XCTAssertEqual(CrashReport.latest(in: folder)?.version, "0.7.0 18")
        XCTAssertNil(CrashReport.latest(in: folder, now: Date().addingTimeInterval(15 * 86_400)))
    }
}
