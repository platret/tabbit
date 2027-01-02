import CryptoKit
import Foundation
import os

/// Downloads model files, and goes on where it stopped: also after a lost connection, a restart or a crash.
///
/// What has arrived is kept next to the destination under a hidden name, so the models folder never shows a half-written
/// `.gguf`. The catalog's addresses name one exact version of a file, so the rest always fits what is there already.
///
/// Events are delivered on the main actor.
///
/// `@unchecked Sendable`: mutable state is in `Download`, behind a lock. Files are only touched on the session's serial
/// queue, so a download that was stopped and started again never has two writers.
final class ModelDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Event: Equatable {
        case progress(Double)
        case finished
        case failed(String)
    }

    struct Request {
        var modelID: String
        var source: URL
        var destination: URL
        var expectedBytes: Int64

        /// Named after the address too: the rest of another version must not be added to it.
        var partialFile: URL {
            let version = SHA256.hash(data: Data(source.absoluteString.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            return destination.deletingLastPathComponent().appendingPathComponent("\(partialPrefix)\(version).part")
        }

        fileprivate var partialPrefix: String { ".\(destination.lastPathComponent)." }

        var partialBytes: Int64 {
            let attributes = try? FileManager.default.attributesOfItem(atPath: partialFile.path)
            return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
    }

    /// One running download.
    final class Download: @unchecked Sendable {
        fileprivate struct State {
            var task: URLSessionDataTask?
            var isCancelled = false
        }

        fileprivate let request: Request
        fileprivate let state = OSAllocatedUnfairLock(initialState: State())
        // Only touched on the session's queue.
        fileprivate var file: FileHandle?
        fileprivate var writtenBytes: Int64 = 0
        fileprivate var reportedProgress = 0.0
        fileprivate var problem: String?

        fileprivate init(_ request: Request) { self.request = request }
        fileprivate var isCancelled: Bool { state.withLock { $0.isCancelled } }
    }

    static var incompleteMessage: String { tr("The download was incomplete. Please try again.") }

    private let onEvent: @MainActor (String, Event) -> Void
    private let downloads = OSAllocatedUnfairLock<[Int: Download]>(initialState: [:])
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")
    private let configuration: URLSessionConfiguration
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private lazy var session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)

    init(configuration: URLSessionConfiguration = .default, onEvent: @escaping @MainActor (String, Event) -> Void) {
        // A model does not belong in the web cache too.
        configuration.urlCache = nil
        self.configuration = configuration
        self.onEvent = onEvent
        super.init()
        _ = session
    }

    /// Starts a download, or goes on with one that stopped.
    func start(_ request: Request) -> Download {
        let download = Download(request)
        queue.addOperation { [self] in begin(download) }
        return download
    }

    /// Stops a download. What has arrived stays for the next `start`.
    func cancel(_ download: Download) {
        let task = download.state.withLock { state in
            state.isCancelled = true
            return state.task
        }
        task?.cancel()
    }

    /// Deletes what has arrived of any version of the file. Waits for a download that is just being stopped.
    func removePartialFiles(of request: Request) {
        queue.addOperation { Self.removePartialFiles(of: request, except: nil) }
    }

    // MARK: - Work on the queue

    private func begin(_ download: Download) {
        guard !download.isCancelled else { return }
        let request = download.request
        do {
            try FileManager.default.createDirectory(
                at: request.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return deliver(download, .failed(tr("Could not save the model: \(error.localizedDescription)")))
        }
        Self.removePartialFiles(of: request, except: request.partialFile)
        var offset = request.partialBytes
        if request.expectedBytes > 0 {
            if offset == request.expectedBytes { return finish(download) }
            if offset > request.expectedBytes {
                try? FileManager.default.removeItem(at: request.partialFile)
                offset = 0
            }
        }
        download.writtenBytes = offset
        let task = session.dataTask(with: Self.urlRequest(request.source, from: offset))
        downloads.withLock { $0[task.taskIdentifier] = download }
        let isCancelled = download.state.withLock { state in
            state.task = task
            return state.isCancelled
        }
        isCancelled ? task.cancel() : task.resume()
    }

    private static func urlRequest(_ url: URL, from offset: Int64) -> URLRequest {
        var request = URLRequest(url: url)
        // A compressed answer would have other offsets than the file.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        return request
    }

    private func finish(_ download: Download) {
        if let message = Self.moveIntoPlace(download.request) {
            deliver(download, .failed(message))
        } else {
            deliver(download, .finished)
        }
    }

    // MARK: - URLSessionDataDelegate

    /// Hugging Face sends every download on to another server, which has to know where to start too.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var request = request
        for header in ["Range", "Accept-Encoding"] {
            request.setValue(task.originalRequest?.value(forHTTPHeaderField: header), forHTTPHeaderField: header)
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let download = downloads.withLock({ $0[dataTask.taskIdentifier] }), !download.isCancelled else {
            return completionHandler(.cancel)
        }
        do {
            try open(download, for: response)
            completionHandler(.allow)
        } catch {
            download.problem = (error as? Problem)?.message ?? tr("Could not save the model: \(error.localizedDescription)")
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let download = downloads.withLock({ $0[dataTask.taskIdentifier] }), !download.isCancelled, let file = download.file
        else { return }
        do {
            try file.write(contentsOf: data)
        } catch {
            download.problem = tr("Could not save the model: \(error.localizedDescription)")
            return dataTask.cancel()
        }
        download.writtenBytes += Int64(data.count)
        let expected = download.request.expectedBytes
        let total = expected > 0 ? expected : dataTask.countOfBytesExpectedToReceive
        guard total > 0 else { return }
        let progress = min(1, Double(download.writtenBytes) / Double(total))
        // Whole-permille steps are smooth enough and keep SwiftUI from redrawing thousands of times.
        guard progress - download.reportedProgress >= 0.001 else { return }
        download.reportedProgress = progress
        deliver(download, .progress(progress))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let download = downloads.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
        try? download.file?.close()
        download.file = nil
        guard !download.isCancelled else { return }
        if let message = download.problem ?? error?.localizedDescription {
            logger.error("Download of \(download.request.modelID, privacy: .public) failed: \(message, privacy: .public)")
            deliver(download, .failed(message))
        } else {
            finish(download)
        }
    }

    // MARK: - Files

    private struct Problem: Error { var message: String }

    /// Opens the partial file where the answer goes on: at its end, or at the start when the server sends everything again.
    private func open(_ download: Download, for response: URLResponse) throws {
        let request = download.request
        var offset: Int64 = 0
        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 206:
                offset = download.writtenBytes
                guard Self.rangeStart(http) == offset else { throw Problem(message: Self.incompleteMessage) }
            case 200..<300:
                break
            case 416:
                // The server has no more than what is here, so what is here is wrong.
                try? FileManager.default.removeItem(at: request.partialFile)
                throw Problem(message: Self.incompleteMessage)
            default:
                throw Problem(message: tr("The download failed (HTTP \(http.statusCode))."))
            }
        }
        if !FileManager.default.fileExists(atPath: request.partialFile.path) {
            guard FileManager.default.createFile(atPath: request.partialFile.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let file = try FileHandle(forWritingTo: request.partialFile)
        try file.truncate(atOffset: UInt64(offset))
        download.file = file
        download.writtenBytes = offset
        download.reportedProgress = 0
    }

    /// The first byte of a `Content-Range: bytes 100-199/200` answer.
    static func rangeStart(_ response: HTTPURLResponse) -> Int64? {
        guard let value = response.value(forHTTPHeaderField: "Content-Range"), value.hasPrefix("bytes ") else { return nil }
        return Int64(value.dropFirst(6).prefix { $0 != "-" })
    }

    /// Returns an error message, or nil when the file is in place. A file that is too short stays, to go on with.
    static func moveIntoPlace(_ request: Request) -> String? {
        let size = request.partialBytes
        if request.expectedBytes > 0, size != request.expectedBytes {
            if size > request.expectedBytes { try? FileManager.default.removeItem(at: request.partialFile) }
            return incompleteMessage
        }
        do {
            if FileManager.default.fileExists(atPath: request.destination.path) {
                try FileManager.default.removeItem(at: request.destination)
            }
            try FileManager.default.moveItem(at: request.partialFile, to: request.destination)
            return nil
        } catch {
            return tr("Could not save the model: \(error.localizedDescription)")
        }
    }

    private static func removePartialFiles(of request: Request, except kept: URL?) {
        let folder = request.destination.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(request.partialPrefix) && name.hasSuffix(".part") && name != kept?.lastPathComponent {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func deliver(_ download: Download, _ event: Event) {
        let onEvent = self.onEvent
        // The main queue keeps events in order, so a late progress report can never follow `.finished`.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard !download.isCancelled else { return }
                onEvent(download.request.modelID, event)
            }
        }
    }
}
