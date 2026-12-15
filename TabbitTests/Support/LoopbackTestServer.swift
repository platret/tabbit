import Foundation
import Network
import os

/// A tiny HTTP/1.1 server on 127.0.0.1 and a random port, for tests that need a real local server (Ollama and
/// LM Studio stand-ins). Answers every request with `respond`, streaming the body as chunked transfer encoding so
/// tests can split it anywhere.
final class LoopbackTestServer: @unchecked Sendable {
    struct Request {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    struct Response {
        var status = 200
        var headers: [String: String] = [:]
        var chunks: [Data] = []
        /// Pause before each chunk.
        var chunkDelay: TimeInterval = 0
        /// Keep the connection open after the chunks, as a server still generating would.
        var holdOpen = false

        static func json(_ text: String, status: Int = 200) -> Response {
            Response(status: status, headers: ["Content-Type": "application/json"], chunks: [Data(text.utf8)])
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackTestServer")
    private let state = OSAllocatedUnfairLock(initialState: State())
    private var connections: [NWConnection] = []

    private struct State {
        var requests: [Request] = []
        var closedWhileOpen = 0
        var respond: (@Sendable (Request) -> Response)?
    }

    private(set) var port: UInt16 = 0

    var requests: [Request] { state.withLock { $0.requests } }
    /// Connections the client closed while the server was still holding them open (a cancelled request).
    var clientDisconnects: Int { state.withLock { $0.closedWhileOpen } }

    init(respond: @escaping @Sendable (Request) -> Response) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
        state.withLock { $0.respond = respond }
    }

    func setResponder(_ respond: @escaping @Sendable (Request) -> Response) {
        state.withLock { $0.respond = respond }
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.port = self?.listener.port?.rawValue ?? 0
                    if resumed.withLock({ let was = $0; $0 = true; return !was }) { continuation.resume() }
                case .failed(let error):
                    if resumed.withLock({ let was = $0; $0 = true; return !was }) { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        queue.sync { connections.forEach { $0.cancel() } }
    }

    var baseAddress: String { "http://127.0.0.1:\(port)" }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                self.state.withLock { $0.requests.append(request) }
                let respond = self.state.withLock { $0.respond }
                self.send(respond?(request) ?? Response(status: 500), on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer: buffer)
            }
        }
    }

    private func send(_ response: Response, on connection: NWConnection) {
        var head = "HTTP/1.1 \(response.status) \(Self.reason(response.status))\r\n"
        var headers = response.headers
        headers["Transfer-Encoding"] = "chunked"
        headers["Connection"] = "close"
        for (key, value) in headers { head += "\(key): \(value)\r\n" }
        head += "\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })

        var delay: TimeInterval = 0
        for chunk in response.chunks where !chunk.isEmpty {
            delay += response.chunkDelay
            var framed = Data(String(chunk.count, radix: 16).utf8)
            framed.append(Data("\r\n".utf8))
            framed.append(chunk)
            framed.append(Data("\r\n".utf8))
            queue.asyncAfter(deadline: .now() + delay) {
                connection.send(content: framed, completion: .contentProcessed { _ in })
            }
        }
        queue.asyncAfter(deadline: .now() + delay + 0.01) { [weak self] in
            if response.holdOpen {
                self?.watchForClose(connection)
            } else {
                connection.send(content: Data("0\r\n\r\n".utf8), isComplete: true, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    /// Waits for the client to go away (it cancelled the request).
    private func watchForClose(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] _, _, isComplete, error in
            if isComplete || error != nil {
                self?.state.withLock { $0.closedWhileOpen += 1 }
                connection.cancel()
            } else {
                self?.watchForClose(connection)
            }
        }
    }

    private static func parse(_ buffer: Data) -> Request? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = buffer[headerEnd.upperBound...]
        guard body.count >= length else { return nil }
        return Request(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers, body: Data(body.prefix(length)))
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 302: return "Found"
        case 404: return "Not Found"
        case 500: return "Internal Server Error"
        default: return "Status"
        }
    }
}
