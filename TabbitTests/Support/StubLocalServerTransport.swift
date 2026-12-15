import Foundation
import os
@testable import Tabbit

/// Answers local server requests from a script instead of the network, and records what was asked and when a
/// stream ended.
final class StubLocalServerTransport: LocalServerTransport, @unchecked Sendable {
    struct Script {
        var chunks: [Data] = []
        /// Thrown after the chunks.
        var error: Error?
        /// Keep the stream open after the chunks until it is cancelled.
        var hang = false
        /// Yielded after a hang ends, even when cancelled: they must never reach the caller.
        var lateChunks: [Data] = []

        /// Chunks cut from `text` at every `size` bytes, so lines and UTF-8 characters are split.
        static func split(_ text: String, every size: Int) -> Script {
            let bytes = Array(text.utf8)
            let chunks = stride(from: 0, to: bytes.count, by: size).map { Data(bytes[$0..<min($0 + size, bytes.count)]) }
            return Script(chunks: chunks)
        }
    }

    private struct State {
        var scripts: [Script] = []
        var fallback = Script()
        var requests: [URLRequest] = []
        var terminations = 0
        var lateYields = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(scripts: [Script] = [], fallback: Script = Script()) {
        state.withLock {
            $0.scripts = scripts
            $0.fallback = fallback
        }
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }
    /// Streams that ended (finished, failed or cancelled).
    var terminations: Int { state.withLock { $0.terminations } }
    /// Late chunks the stub tried to send after a cancelled hang.
    var lateYields: Int { state.withLock { $0.lateYields } }

    func requestBody(_ index: Int) -> [String: Any] {
        guard let data = requests[index].httpBody,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    func stream(_ request: URLRequest, timeout: TimeInterval) -> AsyncThrowingStream<Data, Error> {
        let script = state.withLock { state -> Script in
            state.requests.append(request)
            return state.scripts.isEmpty ? state.fallback : state.scripts.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            let producer = Task { [state] in
                for chunk in script.chunks {
                    continuation.yield(chunk)
                    await Task.yield()
                }
                if script.hang {
                    try? await Task.sleep(for: .seconds(10))
                    for chunk in script.lateChunks {
                        state.withLock { $0.lateYields += 1 }
                        continuation.yield(chunk)
                    }
                }
                if let error = script.error {
                    continuation.finish(throwing: error)
                } else {
                    continuation.finish()
                }
            }
            continuation.onTermination = { [state] _ in
                state.withLock { $0.terminations += 1 }
                if script.hang, !script.lateChunks.isEmpty {
                    // Let the late chunks go out after the hang is interrupted, to prove nothing reaches the caller.
                    Task {
                        try? await Task.sleep(for: .milliseconds(20))
                        producer.cancel()
                    }
                } else {
                    producer.cancel()
                }
            }
        }
    }
}

extension StubLocalServerTransport.Script {
    /// Ollama NDJSON lines for these pieces, ending with `done: true`.
    static func ollama(_ pieces: [String], chat: Bool = false) -> Self {
        var text = ""
        for piece in pieces {
            let object: [String: Any] = chat ? ["message": ["role": "assistant", "content": piece], "done": false]
                                             : ["response": piece, "done": false]
            text += String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n"
        }
        text += chat ? #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}"# + "\n"
                     : #"{"response":"","done":true,"done_reason":"stop"}"# + "\n"
        return Self(chunks: [Data(text.utf8)])
    }

    /// LM Studio SSE events for these pieces, ending with `data: [DONE]`.
    static func lmStudio(_ pieces: [String], chat: Bool = false) -> Self {
        var text = ""
        for piece in pieces {
            let choice: [String: Any] = chat ? ["index": 0, "delta": ["content": piece], "finish_reason": NSNull()]
                                             : ["index": 0, "text": piece, "finish_reason": NSNull()]
            let object: [String: Any] = ["choices": [choice]]
            text += "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n\n"
        }
        text += "data: [DONE]\n\n"
        return Self(chunks: [Data(text.utf8)])
    }
}
