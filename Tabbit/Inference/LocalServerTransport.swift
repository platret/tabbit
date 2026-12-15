import Foundation
import os

/// Sends one request to a local model server and streams the answer's body as it arrives.
///
/// Implementations must refuse any URL that `LocalServerAddress.isAllowed` rejects and must never follow a
/// redirect. Ending the stream early (the consumer stops iterating or its task is cancelled) cancels the request.
protocol LocalServerTransport: AnyObject, Sendable {
    /// Streams the body of a 2xx answer in chunks. Fails with `LocalServerHTTPStatus` for other answers,
    /// `LocalServerError.notLoopback` / `.redirectRefused` for refused requests, or the `URLError` of the connection.
    /// - Parameter timeout: longest wait for the next bytes before the request fails.
    func stream(_ request: URLRequest, timeout: TimeInterval) -> AsyncThrowingStream<Data, Error>
}

/// A non-2xx answer: its status and the start of its body (servers explain errors there).
struct LocalServerHTTPStatus: Error, Equatable {
    var status: Int
    var body: Data
}

/// The real transport: one ephemeral `URLSession` that keeps no cookies, cache or credentials, ignores system
/// proxies (a proxy would be another host) and refuses redirects.
///
/// `@unchecked Sendable`: `streams` is behind its lock; the session is immutable after `init`.
final class URLSessionLocalServerTransport: NSObject, LocalServerTransport, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = URLSessionLocalServerTransport()

    /// The most bytes kept of an error body.
    private static let maxErrorBody = 64 * 1024

    private struct Stream {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation
        var status: Int?
        var errorBody = Data()
        var refusal: LocalServerError?
    }

    private let streams = OSAllocatedUnfairLock<[Int: Stream]>(initialState: [:])
    private var session: URLSession!
    private let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Inference")

    override init() {
        super.init()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "app.tabbit.Tabbit.local-server"
        session = URLSession(configuration: Self.configuration, delegate: self, delegateQueue: queue)
    }

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        // Never through a proxy: it would see the request on another host.
        configuration.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
            "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0,
        ]
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        configuration.httpMaximumConnectionsPerHost = 4
        return configuration
    }

    func stream(_ request: URLRequest, timeout: TimeInterval) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            guard let url = request.url, LocalServerAddress.isAllowed(url) else {
                logger.error("Refused a request to a host that is not this Mac")
                continuation.finish(throwing: LocalServerError.notLoopback)
                return
            }
            var request = request
            request.timeoutInterval = timeout
            request.httpShouldHandleCookies = false
            let task = session.dataTask(with: request)
            let id = task.taskIdentifier
            streams.withLock { $0[id] = Stream(continuation: continuation) }
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                self?.streams.withLock { _ = $0.removeValue(forKey: id) }
            }
            task.resume()
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        logger.error("Refused a redirect from the local server")
        streams.withLock { $0[task.taskIdentifier]?.refusal = .redirectRefused }
        completionHandler(nil)
        task.cancel()
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let allowed = response.url.map(LocalServerAddress.isAllowed) ?? false
        streams.withLock {
            guard $0[dataTask.taskIdentifier] != nil else { return }
            $0[dataTask.taskIdentifier]?.status = status
            if !allowed { $0[dataTask.taskIdentifier]?.refusal = .notLoopback }
            if (300..<400).contains(status) { $0[dataTask.taskIdentifier]?.refusal = .redirectRefused }
        }
        if !allowed || (300..<400).contains(status) {
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let continuation: AsyncThrowingStream<Data, Error>.Continuation? = streams.withLock { streams in
            guard var stream = streams[dataTask.taskIdentifier] else { return nil }
            if let status = stream.status, (200..<300).contains(status) { return stream.continuation }
            let room = Self.maxErrorBody - stream.errorBody.count
            if room > 0 { stream.errorBody.append(data.prefix(room)) }
            streams[dataTask.taskIdentifier] = stream
            return nil
        }
        continuation?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let stream = streams.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let refusal = stream.refusal {
            stream.continuation.finish(throwing: refusal)
        } else if let error {
            if (error as? URLError)?.code == .cancelled {
                stream.continuation.finish(throwing: CancellationError())
            } else {
                stream.continuation.finish(throwing: error)
            }
        } else if let status = stream.status, !(200..<300).contains(status) {
            stream.continuation.finish(throwing: LocalServerHTTPStatus(status: status, body: stream.errorBody))
        } else {
            stream.continuation.finish()
        }
    }
}
