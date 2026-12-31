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
    /// e.g. "3.1 GB · runs on this Mac with llama.cpp"
    var detail: String
    var sizeBytes: Int64
    var fileName: String
    var downloadURL: URL?
    var recommended: Bool = false
    /// Only continues text: better at suggestions, but it can't follow an instruction, so Rewrite needs another model
    /// (`RewriteModel`).
    var isBase: Bool = false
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
    @ObservationIgnored private lazy var downloader = ModelDownloader { [weak self] id, event in
        self?.handle(event, for: id)
    }
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var resumeData: [String: Data] = [:]
    /// What to go on with after a quit.
    @ObservationIgnored private let pending: PendingDownloads
    @ObservationIgnored private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    /// Selected once its download is done, so the model in use keeps suggesting until then.
    private(set) var selectsWhenDownloaded: String?

    /// Room to leave on the disk beyond the model itself.
    private static let diskSpaceMargin: Int64 = 1_000_000_000

    /// - Parameter preferences: defaults to `Preferences.shared`.
    /// - Parameter onSelectionChange: called after the selected model changes or the selected model finishes
    ///   downloading. Defaults to reloading `InferenceService.shared`.
    init(
        preferences: Preferences? = nil,
        modelsFolder: URL = ModelStore.defaultModelsFolder,
        onSelectionChange: (@MainActor () -> Void)? = nil
    ) {
        self.preferences = preferences ?? .shared
        folder = modelsFolder
        pending = PendingDownloads(modelsFolder: modelsFolder)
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

    // MARK: - Downloads

    func download(_ id: String) {
        guard let entry = entry(for: id), let source = entry.downloadURL else { return }
        if case .downloading = state(for: id) { return }

        guard Self.hasRoom(forDownloadOf: entry.sizeBytes, available: availableDiskSpace()) else {
            states[id] = .failed("Not enough free disk space. \(entry.name) needs about \(ModelCatalog.formattedSize(entry.sizeBytes)).")
            return
        }

        let request = ModelDownloader.Request(
            modelID: id,
            source: source,
            destination: folder.appendingPathComponent(entry.fileName),
            expectedBytes: entry.sizeBytes
        )
        states[id] = .downloading(progress: 0)
        tasks[id] = downloader.start(request, resumeData: resumeData.removeValue(forKey: id))
        remember(id, resumeData: nil)
        logger.info("Downloading \(id, privacy: .public)")
    }

    /// Downloads a model and switches to it when it is ready; at once when it is already there.
    func upgrade(to id: String) {
        guard state(for: id) != .installed else { return select(id) }
        selectsWhenDownloaded = id
        download(id)
    }

    /// Stops a download. Starting it again later continues where it stopped.
    func cancelDownload(_ id: String) {
        guard let task = tasks.removeValue(forKey: id) else { return }
        if selectsWhenDownloaded == id { selectsWhenDownloaded = nil }
        states[id] = .notInstalled
        pending.remove(id)
        Task {
            if let data = await downloader.cancel(task) {
                resumeData[id] = data
            }
        }
    }

    /// Quitting: stops every download and writes down where each one was, for `continueInterruptedDownloads`. Waits for
    /// URLSession, which answers within milliseconds.
    func suspendDownloads() {
        for (id, task) in tasks {
            remember(id, resumeData: downloader.cancelAndWait(task))
        }
        tasks.removeAll()
    }

    /// Launching: goes on with the downloads a quit or a crash interrupted. Cancelled ones stay cancelled.
    func continueInterruptedDownloads() {
        for entry in pending.all() where tasks[entry.modelID] == nil {
            guard self.entry(for: entry.modelID)?.downloadURL != nil, state(for: entry.modelID) != .installed else {
                pending.remove(entry.modelID)
                continue
            }
            if entry.selectsWhenDownloaded { selectsWhenDownloaded = entry.modelID }
            resumeData[entry.modelID] = entry.resumeData
            download(entry.modelID)
        }
    }

    private func remember(_ id: String, resumeData: Data?) {
        pending.save(.init(modelID: id, selectsWhenDownloaded: selectsWhenDownloaded == id, resumeData: resumeData))
    }

    private func handle(_ event: ModelDownloader.Event, for id: String) {
        guard tasks[id] != nil else { return }
        switch event {
        case .progress(let progress):
            states[id] = .downloading(progress: progress)
        case .finished:
            tasks[id] = nil
            pending.remove(id)
            states[id] = .installed
            logger.info("Downloaded \(id, privacy: .public)")
            if id == selectsWhenDownloaded {
                select(id)
            } else if id == selectedID {
                onSelectionChange()
            }
        case .failed(let message, let data):
            tasks[id] = nil
            // With nothing to go on from, a relaunch would start the same failing download again.
            if let data {
                resumeData[id] = data
                remember(id, resumeData: data)
            } else {
                pending.remove(id)
            }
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
        case .mlx, .ollama, .lmStudio:
            // The server providers keep their own model (`Preferences.serverModel`), so the GGUF pick stays put
            // for when the user comes back to the built-in model.
            guard preferences.provider != provider else { return }
            preferences.provider = provider
            onSelectionChange()
        }
    }

    func delete(_ id: String) {
        cancelDownload(id)
        resumeData[id] = nil
        pending.remove(id)
        if let url = fileURL(for: id) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                states[id] = .failed("Could not delete the model: \(error.localizedDescription)")
                return
            }
        }
        if entry(for: id)?.vendor == .custom {
            catalog.removeAll { $0.id == id }
            states[id] = nil
        } else {
            states[id] = .notInstalled
        }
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
            case .llama, .mlx, .ollama, .lmStudio:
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
