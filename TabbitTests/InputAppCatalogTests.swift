import XCTest
@testable import Tabbit

/// How an app's family is told from its bundle: frameworks first, then Electron's and Chromium's marks in
/// Info.plist, for apps that ship their engine under another name (Discord) or are browsers nobody listed.
final class InputAppCatalogTests: XCTestCase {
    private func family(_ bundleID: String = "com.example.app", frameworks: Set<String> = [],
                        plist: [String: Any]? = nil) -> AppFamily {
        AppCatalog.family(bundleID: bundleID, frameworkNames: frameworks, infoPlist: plist)
    }

    func testChromiumFrameworksMakeAnAppElectron() {
        XCTAssertEqual(family(frameworks: ["Electron Framework.framework"]), .electron)
        XCTAssertEqual(family(frameworks: ["MSWebView2.framework"]), .electron)
        XCTAssertEqual(family(frameworks: ["Chromium Embedded Framework.framework"]), .electron)
        XCTAssertEqual(family(frameworks: ["Sparkle.framework", "Squirrel.framework"]), .native)
    }

    /// Discord ships Electron without an "Electron Framework" folder; its Info.plist still says Electron.
    func testElectronMarksInInfoPlistMakeAnAppElectron() {
        XCTAssertEqual(family(plist: ["ElectronAsarIntegrity": ["Resources/app.asar": ["hash": "x"]]]), .electron)
        XCTAssertEqual(family(plist: ["NSPrincipalClass": "AtomApplication"]), .electron)
        XCTAssertEqual(family(plist: ["NSPrincipalClass": "NSApplication"]), .native)
    }

    /// A Chromium browser declares the .crx extension type; an Electron app with Chromium's principal class
    /// (and its archive check) stays Electron.
    func testChromiumExtensionTypeMakesABrowser() {
        let exported: [String: Any] = ["UTExportedTypeDeclarations": [["UTTypeIdentifier": "org.chromium.extension"]]]
        let imported: [String: Any] = ["UTImportedTypeDeclarations": [["UTTypeIdentifier": "org.chromium.extension"]]]
        XCTAssertEqual(family(plist: exported), .chromiumBrowser)
        XCTAssertEqual(family(plist: imported), .chromiumBrowser)
        XCTAssertEqual(family(plist: ["UTExportedTypeDeclarations": [["UTTypeIdentifier": "com.example.doc"]]]), .native)
        var electronApp = exported
        electronApp["ElectronAsarIntegrity"] = [:] as [String: Any]
        XCTAssertEqual(family(plist: electronApp), .electron)
    }

    func testPlainNativeApps() {
        XCTAssertEqual(family(), .native)
        XCTAssertEqual(family(plist: [:]), .native)
        XCTAssertEqual(family("com.apple.TextEdit", plist: ["CFBundleName": "TextEdit"]), .native)
    }

    /// The list of known browsers wins over anything in the bundle.
    func testKnownBrowserListWins() {
        XCTAssertEqual(family("com.google.Chrome", frameworks: ["Electron Framework.framework"],
                              plist: ["ElectronAsarIntegrity": [:] as [String: Any]]), .chromiumBrowser)
        XCTAssertEqual(family("net.imput.helium"), .chromiumBrowser)
        XCTAssertTrue(AppCatalog.isBrowser("net.imput.helium"))
    }

    func testDiscordShapedBundleIsElectron() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogTests-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Frameworks/Squirrel.framework"),
                                                withIntermediateDirectories: true)
        XCTAssertEqual(AppCatalog.family(bundleID: "com.example.discordish", bundleURL: app), .native)
        let plist: NSDictionary = ["CFBundleIdentifier": "com.example.discordish", "NSPrincipalClass": "AtomApplication",
                                   "ElectronAsarIntegrity": ["Resources/app.asar": ["algorithm": "SHA256"]]]
        XCTAssertTrue(plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true))
        XCTAssertEqual(AppCatalog.family(bundleID: "com.example.discordish", bundleURL: app), .electron)
    }

    func testUnlistedChromiumBrowserBundleIsABrowser() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogTests-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: NSDictionary = ["NSPrincipalClass": "BrowserCrApplication",
                                   "UTExportedTypeDeclarations": [["UTTypeIdentifier": "org.chromium.extension"]]]
        XCTAssertTrue(plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true))
        XCTAssertEqual(AppCatalog.family(bundleID: "com.example.newbrowser", bundleURL: app), .chromiumBrowser)
    }
}
