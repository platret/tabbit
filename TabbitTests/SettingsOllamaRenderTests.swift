import AppKit
import SwiftUI
import XCTest
@testable import Tabbit

/// Writes review renders of the Models page with Ollama selected (connected with models, not running with an
/// Open button, not installed with a Get button, no models) and LM Studio (server off, nothing loaded), light and
/// dark, when TABBIT_OLLAMA_RENDER names a folder (pass it to xcodebuild as TEST_RUNNER_TABBIT_OLLAMA_RENDER).
/// Skipped otherwise. Nothing here talks to a server.
@MainActor
final class SettingsOllamaRenderTests: XCTestCase {
    private static let pageSize = CGSize(width: 620, height: 1_340)

    func testWritesModelsPageRendersWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_OLLAMA_RENDER"] else {
            throw XCTSkip("set TABBIT_OLLAMA_RENDER=/some/folder to write Models page review PNGs")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let models = [
            LocalServerModel(name: "llama3.2:3b", detail: "3.2B · Q4_K_M · 2.0 GB"),
            LocalServerModel(name: "gemma3:4b", detail: "4.3B · Q4_K_M · 3.3 GB"),
            LocalServerModel(name: "qwen3:8b", detail: "8.2B · Q4_K_M · 5.2 GB"),
            LocalServerModel(name: "hf.co/someone/a-very-long-model-name-for-testing-GGUF:Q4_K_M", detail: "7B · Q4_K_M · 4.4 GB"),
        ]
        let ollamaApp = LocalServerConnection.Action.open(URL(fileURLWithPath: "/Applications/Ollama.app"))
        let lmStudioApp = LocalServerConnection.Action.open(URL(fileURLWithPath: "/Applications/LM Studio.app"))
        let getOllama = LocalServerConnection.downloadPage(for: .ollama).map(LocalServerConnection.Action.download)
        let shots: [(String, ProviderKind, LocalServerConnection.State, LocalServerConnection.Action?)] = [
            ("ollama-connected", .ollama, .connected(models), nil),
            ("ollama-not-running", .ollama, .failed(LocalServerError.notRunning(.ollama).localizedDescription), ollamaApp),
            ("ollama-not-installed", .ollama, .failed(LocalServerError.notInstalled(.ollama).localizedDescription), getOllama),
            ("ollama-no-models", .ollama, .noModels, nil),
            ("lmstudio-off", .lmStudio, .failed(LocalServerError.notRunning(.lmStudio).localizedDescription), lmStudioApp),
            ("lmstudio-nothing-loaded", .lmStudio, .noModels, nil),
        ]
        for (name, provider, state, action) in shots {
            let preferences = Preferences(defaults: UserDefaults(suiteName: "OllamaRender-\(UUID().uuidString)")!)
            preferences.provider = provider
            preferences.setServerModel(models[0].name, for: provider)
            let connection = LocalServerConnection(provider: provider, preferences: preferences, state: state, action: action,
                                                   listModels: { _, _ in [] }, onSelectionChange: {}, locate: { _ in .missing })
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let page = ModelsPage(preferences: preferences,
                                      ollama: provider == .ollama ? connection : nil,
                                      lmStudio: provider == .lmStudio ? connection : nil,
                                      autoCheck: false)
                    .frame(width: Self.pageSize.width, height: Self.pageSize.height)
                    .background(Theme.canvas)
                let data = try XCTUnwrap(SettingsShortcutsRenderTests.png(of: page, size: Self.pageSize, appearance: appearance), name)
                try data.write(to: url.appendingPathComponent("models-\(name)-\(suffix).png"))
            }
        }
    }
}
