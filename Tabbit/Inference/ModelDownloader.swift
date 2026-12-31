import Foundation
import os

/// Downloads model files with `URLSessionDownloadTask`s and moves finished files into place.
///
/// Events are delivered on the main actor. The file is moved inside the delegate callback (URLSession deletes
/// it afterwards): first next to the destination under a hidden name, then renamed, so the models folder never
/// shows a half-written `.gguf`.
///
/// `@unchecked Sendable`: mutable state lives in `jobs`, behind a lock.
final class ModelDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Equatable {
        case progress(Double)
        case finished
        case failed(String, resumeData: Data?)
    }

    struct Request {
        var modelID: String
        var source: URL
        var destination: URL
        var expectedBytes: Int64
    }

    private struct Job {
        var request: Request
        var lastReportedProgress = 0.0
        var moveError: String?
        var isCancelled = false
    }

    private let onEvent: @MainActor (String, Event) -> Void
    private let jobs = OSAllocatedUnfairLock<[Int: Job]>(initialState: [:])
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")
    private lazy var session: URLSession = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return URLSession(configuration: .default, delegate: self, delegateQueue: queue)
    }()

    init(onEvent: @escaping @MainActor (String, Event) -> Void) {
        self.onEvent = onEvent
    }

    /// Starts (or, with `resumeData`, continues) a download. Returns the task so it can be cancelled.
    func start(_ request: Request, resumeData: Data?) -> URLSessionDownloadTask {
        let task = resumeData.map { session.downloadTask(withResumeData: Self.fromPermanentAddress($0)) }
            ?? session.downloadTask(with: request.source)
        jobs.withLock { $0[task.taskIdentifier] = Job(request: request) }
        task.resume()
        return task
    }

    /// Hugging Face answers with a signed address that expires, and URLSession goes on from that one: a day later it gets
    /// "403". This points the resume data back at the address the download started from, which hands out a fresh one.
    /// The format is URLSession's own, so anything unexpected in it leaves the data as it is.
    static func fromPermanentAddress(_ resumeData: Data) -> Data {
        let root = "NSKeyedArchiveRootObjectKey"
        let classes = [NSDictionary.self, NSString.self, NSData.self, NSNumber.self, NSDate.self, NSURL.self, HTTPURLResponse.self]
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: resumeData),
              let info = unarchiver.decodeObject(of: classes, forKey: root) as? NSDictionary,
              let original = info["NSURLSessionResumeOriginalRequest"],
              let changed = info.mutableCopy() as? NSMutableDictionary else { return resumeData }
        changed["NSURLSessionResumeCurrentRequest"] = original
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.encode(changed, forKey: root)
        archiver.finishEncoding()
        return archiver.error == nil ? archiver.encodedData : resumeData
    }

    /// Stops a download and hands back the data needed to resume it later.
    func cancel(_ task: URLSessionDownloadTask) async -> Data? {
        jobs.withLock { $0[task.taskIdentifier]?.isCancelled = true }
        return await withCheckedContinuation { continuation in
            task.cancel { continuation.resume(returning: $0) }
        }
    }

    /// The same for a quitting app, which has no time to come back to: waits, two seconds at most.
    func cancelAndWait(_ task: URLSessionDownloadTask) -> Data? {
        jobs.withLock { $0[task.taskIdentifier]?.isCancelled = true }
        let answer = OSAllocatedUnfairLock<Data?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        // Called on the session's own queue, never on the waiting main thread.
        task.cancel { data in
            answer.withLock { $0 = data }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
        return answer.withLock { $0 }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        let report: (String, Double)? = jobs.withLock { jobs in
            guard var job = jobs[downloadTask.taskIdentifier], !job.isCancelled else { return nil }
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : job.request.expectedBytes
            guard total > 0 else { return nil }
            let progress = min(1, Double(totalBytesWritten) / Double(total))
            // Whole-permille steps are smooth enough and keep SwiftUI from redrawing thousands of times.
            guard progress - job.lastReportedProgress >= 0.001 else { return nil }
            job.lastReportedProgress = progress
            jobs[downloadTask.taskIdentifier] = job
            return (job.request.modelID, progress)
        }
        if let (id, progress) = report { deliver(id, .progress(progress)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let request = jobs.withLock({ $0[downloadTask.taskIdentifier]?.request }) else { return }
        let error = Self.validateAndMove(location, response: downloadTask.response, to: request)
        jobs.withLock { $0[downloadTask.taskIdentifier]?.moveError = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let job = jobs.withLock({ $0.removeValue(forKey: task.taskIdentifier) }), !job.isCancelled else { return }
        let id = job.request.modelID
        if let error {
            let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            logger.error("Download of \(id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            deliver(id, .failed(error.localizedDescription, resumeData: resumeData))
        } else if let moveError = job.moveError {
            deliver(id, .failed(moveError, resumeData: nil))
        } else {
            deliver(id, .finished)
        }
    }

    // MARK: - Helpers

    private func deliver(_ id: String, _ event: Event) {
        let onEvent = self.onEvent
        // The main queue keeps events in order, so a late progress report can never follow `.finished`.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { onEvent(id, event) }
        }
    }

    /// Returns an error message, or nil when the file is in place.
    static func validateAndMove(_ location: URL, response: URLResponse?, to request: Request) -> String? {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return "The download failed (HTTP \(http.statusCode))."
        }
        let fileManager = FileManager.default
        let size = (try? location.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        if request.expectedBytes > 0, size != request.expectedBytes {
            return "The download was incomplete. Please try again."
        }
        let destination = request.destination
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent("." + destination.lastPathComponent + ".download")
        do {
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fileManager.removeItem(at: staging)
            try fileManager.moveItem(at: location, to: staging)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: staging, to: destination)
            return nil
        } catch {
            try? fileManager.removeItem(at: staging)
            return "Could not save the model: \(error.localizedDescription)"
        }
    }
}
