import Foundation

/// The downloads Tabbit should go on with after it was quit: one small file per model in a hidden folder next to the
/// models. A file is written when a download starts and goes away when it is done, cancelled, or cannot go on.
struct PendingDownloads {
    struct Entry: Codable, Equatable {
        var modelID: String
        /// Switch to the model once it is there (`ModelStore.upgrade`).
        var selectsWhenDownloaded: Bool
        /// Where URLSession goes on. nil after a crash: the download then starts from the beginning.
        var resumeData: Data?
    }

    let folder: URL

    init(modelsFolder: URL) {
        folder = modelsFolder.appendingPathComponent(".downloads", isDirectory: true)
    }

    func save(_ entry: Entry) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? PropertyListEncoder().encode(entry).write(to: file(for: entry.modelID), options: .atomic)
    }

    func remove(_ modelID: String) {
        try? FileManager.default.removeItem(at: file(for: modelID))
    }

    /// Files that cannot be read are skipped.
    func all() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? PropertyListDecoder().decode(Entry.self, from: data)
        }
    }

    private func file(for modelID: String) -> URL {
        folder.appendingPathComponent(modelID).appendingPathExtension("plist")
    }
}
