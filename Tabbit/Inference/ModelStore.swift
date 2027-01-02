import AppKit
import Observation
import os

/// A model the user can pick on the Models page.
struct ModelEntry: Identifiable, Hashable {
    enum Vendor: String {
        case google, qwen, meta, apple, custom
        /// A model served by another app on this Mac (Ollama, LM Studio).
        case localServer
    }

    var id: String
    var name: String
    var vendor: Vendor
    var provider: ProviderKind
    var sizeBytes: Int64
    var fileName: String
    var downloadURL: URL?
    var recommended: Bool = false
    /// Only continues text: better at suggestions, but it can't follow an instruction, so Rewrite needs another model
    /// (`RewriteModel`).
    var isBase: Bool = false

    /// e.g. "3.1 GB · runs on this Mac with llama.cpp"
    var detail: String {
        let size = ModelCatalog.formattedSize(sizeBytes)
        if provider == .apple { return tr("Built into macOS 26 · no download") }
        if vendor == .custom { return tr("\(size) · your own GGUF file") }
        return isBase ? tr("\(size) · better suggestions, runs on this Mac") : tr("\(size) · runs on this Mac with llama.cpp")
    }
}

enum ModelInstallState: Equatable {
    case notInstalled
    case downloading(progress: Double)
    case installed
    case failed(String)
}

/// Catalog, downloads and the models folder. Public API is used by the Models settings page — keep it stable.
@MainActor
@Observable
final class ModelStore {
    static let shared = ModelStore()

    private(set) var catalog: [ModelEntry] = ModelCatalog.entries
    private(set) var states: [String: ModelInstallState] = [:]

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let onSelectionChange: @MainActor () -> Void
    @ObservationIgnored private let downloadConfiguration: URLSessionConfiguration
    @ObservationIgnored private lazy var downloader = ModelDownloader(configuration: downloadConfiguration) { [weak self] id, event in
        self?.handle(event, for: id)
    }
    @ObservationIgnored private var downloads: [String: ModelDownloader.Download] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    /// Selected once its download is done, so the model in use keeps suggesting until then.
    private(set) var selectsWhenDownloaded: String? {
        didSet { preferences.modelSelectedWhenDownloaded = selectsWhenDownloaded }
    }

    /// Room to leave on the disk beyond the model itself.
    private static let diskSpaceMargin: Int64 = 1_000_000_000

    /// - Parameter preferences: defaults to `Preferences.shared`.
    /// - Parameter onSelectionChange: called after the selected model changes or the selected model finishes
    ///   downloading. Defaults to reloading `InferenceService.shared`.
    init(
        preferences: Preferences? = nil,
        modelsFolder: URL = ModelStore.defaultModelsFolder,
        downloadConfiguration: URLSessionConfiguration = .default,
        onSelectionChange: (@MainActor () -> Void)? = nil
    ) {
        self.preferences = preferences ?? .shared
        folder = modelsFolder
        self.downloadConfiguration = downloadConfiguration
        self.onSelectionChange = onSelectionChange ?? {
            Task { await InferenceService.shared.reload() }
        }
    }

    nonisolated static var defaultModelsFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Brand.name, isDirectory: true).appendingPathComponent("models", isDirectory: true)
    }

    var selectedID: String {
        get { preferences.selectedModelID }
        set { preferences.selectedModelID = newValue }
    }

    var modelsFolder: URL { folder }

    func entry(for id: String) -> ModelEntry? {
        catalog.first { $0.id == id }
    }

    func state(for id: String) -> ModelInstallState { states[id] ?? .notInstalled }

    /// The name shown for a picked model, also when it is not on this Mac any more.
    func title(of choice: ModelChoice) -> String {
        guard !choice.provider.isLocalServer else { return choice.modelID }
        return (entry(for: choice.modelID) ?? ModelCatalog.entry(for: choice.modelID))?.name
            ?? choice.modelID.replacing(/^custom:/, with: "")
    }

    // MARK: - Downloads

    /// Starts a download, or goes on with one that stopped.
    func download(_ id: String) {
        guard let entry = entry(for: id), let request = downloadRequest(for: entry) else { return }
        if case .downloading = state(for: id) { return }

        let arrived = request.partialBytes
        guard Self.hasRoom(forDownloadOf: max(0, entry.sizeBytes - arrived), available: availableDiskSpace()) else {
            states[id] = .failed(tr("Not enough free disk space. \(entry.name) needs about \(ModelCatalog.formattedSize(entry.sizeBytes))."))
            return
        }

        states[id] = .downloading(progress: entry.sizeBytes > 0 ? min(1, Double(arrived) / Double(entry.sizeBytes)) : 0)
        downloads[id] = downloader.start(request)
        rememberDownloads()
        logger.info("Downloading \(id, privacy: .public), \(arrived) bytes are here already")
    }

    /// Part of the model is here from an earlier download, so the next one only gets the rest.
    func isPartlyDownloaded(_ id: String) -> Bool {
        guard let entry = entry(for: id), let request = downloadRequest(for: entry) else { return false }
        return request.partialBytes > 0
    }

    private func downloadRequest(for entry: ModelEntry) -> ModelDownloader.Request? {
        entry.downloadURL.map {
            .init(modelID: entry.id, source: $0, destination: folder.appendingPathComponent(entry.fileName), expectedBytes: entry.sizeBytes)
        }
    }

    /// Goes on with the downloads that were running when Tabbit quit. Call once at launch, after `refresh()`.
    func continueDownloads() {
        let selectsLater = preferences.modelSelectedWhenDownloaded
        for id in preferences.runningModelDownloads where state(for: id) != .installed { download(id) }
        rememberDownloads()
        selectsWhenDownloaded = selectsLater.flatMap { downloads[$0] == nil ? nil : $0 }
    }

    private func rememberDownloads() {
        preferences.runningModelDownloads = downloads.keys.sorted()
    }

    /// Downloads a model and switches to it when it is ready; at once when it is already there.
    func upgrade(to id: String) {
        guard state(for: id) != .installed else { return select(id) }
        selectsWhenDownloaded = id
        download(id)
    }

    /// A model picked in the tour. The one that works now keeps suggesting until the download is done, also when that is
    /// cancelled; with none yet, the new one is selected at once.
    func downloadPick(_ id: String, keepingCurrent: Bool) {
        if keepingCurrent { return upgrade(to: id) }
        download(id)
        select(id)
    }

    /// Stops a download. Starting it again later continues where it stopped.
    func cancelDownload(_ id: String) {
        guard let download = downloads.removeValue(forKey: id) else { return }
        if selectsWhenDownloaded == id { selectsWhenDownloaded = nil }
        states[id] = .notInstalled
        downloader.cancel(download)
        rememberDownloads()
    }

    private func handle(_ event: ModelDownloader.Event, for id: String) {
        guard downloads[id] != nil else { return }
        switch event {
        case .progress(let progress):
            states[id] = .downloading(progress: progress)
        case .finished:
            downloads[id] = nil
            rememberDownloads()
            states[id] = .installed
            logger.info("Downloaded \(id, privacy: .public)")
            if id == selectsWhenDownloaded {
                select(id)
            } else if id == selectedID {
                onSelectionChange()
            }
        case .failed(let message):
            downloads[id] = nil
            rememberDownloads()
            states[id] = .failed(message)
        }
    }

    /// Unknown free space does not block the download; the download itself will fail if the disk fills up.
    static func hasRoom(forDownloadOf bytes: Int64, available: Int64?) -> Bool {
        guard let available else { return true }
        return available >= bytes + diskSpaceMargin
    }

    private func availableDiskSpace() -> Int64? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: - Selection and files

    func select(_ id: String) {
        guard let entry = entry(for: id) else { return }
        selectsWhenDownloaded = nil
        selectedID = id
        preferences.provider = entry.provider
        onSelectionChange()
    }

    /// For the provider picker: switches provider and picks a sensible model for it.
    func selectProvider(_ provider: ProviderKind) {
        switch provider {
        case .apple:
            select(ModelCatalog.appleIntelligenceID)
        case .llama:
            if entry(for: selectedID)?.provider == .llama {
                if preferences.provider == .llama { return }
                // Coming back from Ollama or LM Studio: the GGUF pick waited here, keep it.
                if state(for: selectedID) == .installed { return select(selectedID) }
            }
            let installed = catalog.filter { $0.provider == .llama && state(for: $0.id) == .installed }
            select((installed.first(where: \.recommended) ?? installed.first)?.id ?? ModelCatalog.defaultModelID)
        case .ollama, .lmStudio:
            // The server providers keep their own model (`Preferences.serverModel`), so the GGUF pick stays put
            // for when the user comes back to the built-in model.
            guard preferences.provider != provider else { return }
            preferences.provider = provider
            onSelectionChange()
        }
    }

    func delete(_ id: String) {
        cancelDownload(id)
        if let entry = entry(for: id), let request = downloadRequest(for: entry) { downloader.removePartialFiles(of: request) }
        if let url = fileURL(for: id) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                states[id] = .failed(tr("Could not delete the model: \(error.localizedDescription)"))
                return
            }
        }
        if entry(for: id)?.vendor == .custom {
            catalog.removeAll { $0.id == id }
            states[id] = nil
        } else {
            states[id] = .notInstalled
        }
        if preferences.rewriteModel == ModelChoice(provider: .llama, modelID: id) { preferences.rewriteModel = nil }
        if id == selectedID { onSelectionChange() }
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// Re-scan the models folder (also picks up .gguf files the user copied in).
    func refresh() {
        let files = ggufFiles()
        var claimed = Set<String>()
        var newStates: [String: ModelInstallState] = [:]

        for entry in ModelCatalog.entries {
            switch entry.provider {
            case .apple:
                newStates[entry.id] = AppleIntelligence.unavailableReason.map(ModelInstallState.failed) ?? .installed
            case .llama, .ollama, .lmStudio:
                let file = Self.file(for: entry, in: files)
                if let file { claimed.insert(file.lastPathComponent) }
                switch state(for: entry.id) {
                case .downloading:
                    newStates[entry.id] = state(for: entry.id)
                case .failed where file == nil:
                    newStates[entry.id] = state(for: entry.id)
                default:
                    newStates[entry.id] = file == nil ? .notInstalled : .installed
                }
            }
        }

        let custom = files
            .filter { !claimed.contains($0.lastPathComponent) }
            .map { ModelCatalog.customEntry(fileName: $0.lastPathComponent, sizeBytes: Self.fileSize($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for entry in custom { newStates[entry.id] = .installed }

        let builtIn = ModelCatalog.entries.filter { $0.provider != .apple }
        let apple = ModelCatalog.entries.filter { $0.provider == .apple }
        catalog = builtIn + custom + apple
        states = newStates
    }

    /// The downloaded model that follows instructions best: Gemma 4 E2B, else the first other chat model of the catalog.
    /// Files the user copied in don't count, as nothing says what they can do.
    var installedChatModel: ModelEntry? {
        let chats = catalog.filter { $0.provider == .llama && $0.vendor != .custom && !$0.isBase && state(for: $0.id) == .installed }
        return chats.first { $0.id == ModelCatalog.rewriteModelID } ?? chats.first
    }

    /// The model file on disk, or nil when it is not downloaded (and always for Apple Intelligence).
    func fileURL(for id: String) -> URL? {
        guard let entry = entry(for: id) ?? ModelCatalog.entry(for: id), entry.provider == .llama else { return nil }
        return Self.file(for: entry, in: ggufFiles())
    }

    // MARK: - Folder scanning

    private func ggufFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        )) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "gguf" }
    }

    /// Matches the catalog file name, or the "<repo>__<file>" name other local-model apps save under.
    private static func file(for entry: ModelEntry, in files: [URL]) -> URL? {
        guard !entry.fileName.isEmpty else { return nil }
        return files.first { $0.lastPathComponent == entry.fileName }
            ?? files.first { $0.lastPathComponent.hasSuffix("__" + entry.fileName) }
    }

    private static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}
