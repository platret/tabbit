import AppKit
import Observation

/// The Models page's view of one local server (Ollama or LM Studio): is it there, and which models does it have.
@MainActor
@Observable
final class LocalServerConnection {
    enum State: Equatable {
        case unchecked
        case checking
        case connected([LocalServerModel])
        /// The server answers but has no models yet.
        case noModels
        case failed(String)
    }

    typealias ModelLister = @Sendable (ProviderKind, String) async throws -> [LocalServerModel]

    /// Where the other app is on this Mac, so a "not running" message can offer the next step.
    enum Installation: Equatable {
        /// The app, which can be opened.
        case app(URL)
        /// Only the command line tool (e.g. `brew install ollama`): it has to be started there.
        case commandLine
        case missing
    }

    typealias Locator = @MainActor (ProviderKind) -> Installation

    /// A button next to the status: open the app, or get it when it is not on this Mac.
    enum Action: Equatable {
        case open(URL)
        case download(URL)

        func title(for app: String) -> String {
            switch self {
            case .open: return tr("Open \(app)")
            case .download: return tr("Get \(app)")
            }
        }
    }

    let provider: ProviderKind
    private(set) var state: State
    /// What the user can do about the last failure, if anything.
    private(set) var action: Action?
    /// Ollama cloud models the server listed. They are never offered: they would send the text off this Mac.
    private(set) var hiddenCloudModels = 0

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let listModels: ModelLister
    @ObservationIgnored private let onSelectionChange: @MainActor () -> Void
    @ObservationIgnored private let locate: Locator
    @ObservationIgnored private var checkTask: Task<Void, Never>?

    /// - Parameters:
    ///   - state: where to start; previews and render tests pass a finished state.
    ///   - listModels: asks the server; defaults to `LocalServerBackend.listModels`.
    ///   - onSelectionChange: called after a model is picked; defaults to reloading `InferenceService.shared`.
    ///   - locate: finds the app on this Mac; defaults to `LocalServerConnection.installation(of:)`.
    init(
        provider: ProviderKind,
        preferences: Preferences? = nil,
        state: State = .unchecked,
        action: Action? = nil,
        listModels: ModelLister? = nil,
        onSelectionChange: (@MainActor () -> Void)? = nil,
        locate: Locator? = nil
    ) {
        self.provider = provider
        self.preferences = preferences ?? .shared
        self.state = state
        self.action = action
        self.locate = locate ?? { Self.installation(of: $0) }
        self.listModels = listModels ?? { provider, address in
            try await LocalServerBackend.listModels(provider: provider, address: address)
        }
        self.onSelectionChange = onSelectionChange ?? {
            Task { await InferenceService.shared.reload() }
        }
    }

    /// The models to choose from: only those on this Mac.
    var models: [LocalServerModel] {
        if case .connected(let models) = state { return models }
        return []
    }

    var selectedModel: String { preferences.serverModel(for: provider) }

    /// The picked model is not among the server's models any more (removed, unloaded, or a cloud model).
    var selectedModelIsMissing: Bool {
        guard case .connected(let models) = state, !selectedModel.isEmpty else { return false }
        return !models.contains { $0.name == selectedModel }
    }

    var address: String { preferences.serverAddress(for: provider) }

    var defaultAddress: String { LocalServerAddress.defaultAddress(for: provider) }

    /// Saves a new address and checks it. Unchanged addresses are left alone.
    func setAddress(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = trimmed == defaultAddress ? "" : trimmed
        guard stored != preferences.serverAddress(for: provider) else { return }
        preferences.setServerAddress(stored, for: provider)
        check()
        if preferences.provider == provider { onSelectionChange() }
    }

    /// Lists the server's models. Picks the first one when none is picked yet, so suggestions start right away.
    func check() {
        checkTask?.cancel()
        state = .checking
        action = nil
        let (provider, address, listModels) = (provider, address, listModels)
        checkTask = Task { [weak self] in
            let result: Result<[LocalServerModel], Error>
            do {
                result = .success(try await listModels(provider, address))
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            self.apply(result)
        }
    }

    /// Keeps asking a server that did not answer, for as long as the page is open: it may be started meanwhile.
    func keepTrying(every interval: Duration = .seconds(3)) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            await tryAgain()
        }
    }

    /// Asks a server that failed once more, without showing it. Only an answer changes what the page says.
    func tryAgain() async {
        guard case .failed = state, !Task.isCancelled else { return }
        let (failure, asked) = (state, address)
        guard let models = try? await listModels(provider, asked), !Task.isCancelled,
              state == failure, address == asked else { return }
        apply(.success(models))
    }

    /// Waits for the check in flight (tests).
    func waitForCheck() async {
        await checkTask?.value
    }

    func select(_ model: String) {
        guard model != selectedModel else { return }
        preferences.setServerModel(model, for: provider)
        if preferences.provider == provider { onSelectionChange() }
    }

    private func apply(_ result: Result<[LocalServerModel], Error>) {
        action = nil
        hiddenCloudModels = 0
        switch result {
        case .success(let listed):
            let models = listed.filter { !$0.isRemote }
            hiddenCloudModels = listed.count - models.count
            guard !models.isEmpty else {
                state = .noModels
                return
            }
            state = .connected(models)
            if selectedModel.isEmpty {
                // Nothing picked yet: start with the first model on this Mac. A pick that has gone missing is kept
                // (and shown as missing): changing it is the user's call.
                preferences.setServerModel(models[0].name, for: provider)
            }
            // The server may have been off when suggestions last tried it: try again now that it answers.
            if preferences.provider == provider { onSelectionChange() }
        case .failure(let error) where error is CancellationError:
            state = .unchecked
        case .failure(let error):
            var error = error
            if case .notRunning? = error as? LocalServerError {
                switch locate(provider) {
                case .app(let url):
                    action = .open(url)
                case .missing:
                    error = LocalServerError.notInstalled(provider)
                    action = Self.downloadPage(for: provider).map(Action.download)
                case .commandLine:
                    break
                }
            }
            state = .failed(error.localizedDescription)
        }
    }

    /// Opens the other app or its download page.
    func perform(_ action: Action) {
        switch action {
        case .open(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        case .download(let url):
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Finding the app

    static func downloadPage(for provider: ProviderKind) -> URL? {
        switch provider {
        case .ollama: return URL(string: "https://ollama.com/download")
        case .lmStudio: return URL(string: "https://lmstudio.ai")
        case .llama, .apple: return nil
        }
    }

    static func bundleIdentifiers(for provider: ProviderKind) -> [String] {
        switch provider {
        case .ollama: return ["com.electron.ollama", "com.ollama.ollama"]
        case .lmStudio: return ["ai.elementlabs.lmstudio"]
        case .llama, .apple: return []
        }
    }

    /// Looks for the app by bundle ID, then by name in the Applications folders, then (Ollama) for the
    /// command line tool.
    static func installation(of provider: ProviderKind, fileManager: FileManager = .default) -> Installation {
        for id in bundleIdentifiers(for: provider) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return .app(url) }
        }
        let appName = provider == .lmStudio ? "LM Studio.app" : "\(provider.serverName).app"
        let folders = [URL(fileURLWithPath: "/Applications"),
                       fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        for folder in folders {
            let url = folder.appendingPathComponent(appName)
            if fileManager.fileExists(atPath: url.path) { return .app(url) }
        }
        if provider == .ollama {
            for path in ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"] where fileManager.isExecutableFile(atPath: path) {
                return .commandLine
            }
        }
        return .missing
    }
}
