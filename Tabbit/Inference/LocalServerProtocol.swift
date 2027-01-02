import Foundation

// The two local server APIs Tabbit speaks: Ollama's own and LM Studio's OpenAI compatible one. Everything here is
// pure (requests in, parsed events out), so it is tested without a server.

/// What can go wrong with a local server, in words for the Models page and the rewrite panel.
/// The descriptions never contain typed text or prompts.
enum LocalServerError: LocalizedError, Equatable {
    /// The address could not be read as `http://host:port`.
    case invalidAddress(ProviderKind)
    /// The address names a host other than this Mac. Refused before anything is sent.
    case notLoopback
    /// Nothing answers at the address.
    case notRunning(ProviderKind)
    /// Nothing answers, and the app is not on this Mac either.
    case notInstalled(ProviderKind)
    case timedOut(ProviderKind)
    /// The server tried to send the request somewhere else. Tabbit never follows.
    case redirectRefused
    /// The server answers but lists no models.
    case noModels(ProviderKind)
    case noModelSelected(ProviderKind)
    /// The picked model is gone from the server's list.
    case modelMissing(ProviderKind, String)
    /// The server has models but none is loaded (LM Studio with just-in-time loading off).
    case modelNotLoaded(ProviderKind)
    /// The picked model runs somewhere else (an Ollama cloud model): the server would send the text off this Mac.
    case cloudModel(ProviderKind, String)
    /// The server lists the model but could not run it (too big for memory, a broken file). `message` is the
    /// server's own text: the request that failed carried a fixed prompt, nothing typed.
    case modelFailed(ProviderKind, String, message: String?)
    /// A thinking model used its whole answer on thinking and wrote nothing.
    case thinkingOnly(ProviderKind)
    /// The server answered with an error. `message` is the server's own text, kept only where no prompt was sent.
    case server(ProviderKind, status: Int, message: String?)
    /// The answer was not what this API sends.
    case badResponse(ProviderKind)

    var errorDescription: String? {
        switch self {
        case .invalidAddress(let provider):
            let example = LocalServerAddress.defaultAddress(for: provider)
            return tr("That address doesn't look right. Use something like \(example.isEmpty ? "http://localhost:11434" : example).")
        case .notLoopback:
            return tr("\(Brand.name) only talks to servers on this Mac. Use localhost, 127.0.0.1 or [::1].")
        case .notRunning(.lmStudio):
            return tr("LM Studio's server is off. Turn it on in LM Studio's Developer tab.")
        case .notRunning(let provider):
            return tr("\(provider.serverName) isn't running. Open \(provider.serverName) and try again.")
        case .notInstalled(let provider):
            return tr("\(provider.serverName) isn't on this Mac yet. Get it, add a model, then check again.")
        case .timedOut(let provider):
            return tr("\(provider.serverName) didn't answer in time. Check that it's running and try again.")
        case .redirectRefused:
            return tr("The server tried to send \(Brand.name) somewhere else, so \(Brand.name) stopped.")
        case .noModels(.lmStudio):
            return tr("No models loaded. Load or download one in LM Studio first.")
        case .noModels(let provider):
            return tr("No models yet. Download one in \(provider.serverName) first.")
        case .noModelSelected(let provider):
            return tr("Choose your \(provider.serverName) model on the Models page.")
        case .modelMissing(.lmStudio, let name):
            return tr("LM Studio doesn't offer \(Self.shortName(name)) right now. Load it in LM Studio or pick another model.")
        case .modelMissing(let provider, let name):
            return tr("\(provider.serverName) doesn't have \(Self.shortName(name)) any more. Pick another model.")
        case .modelNotLoaded(let provider):
            return tr("Load a model in \(provider.serverName) and try again.")
        case .cloudModel:
            return tr("This is a cloud model. \(Brand.name) only uses models on this Mac. Pick another one.")
        case .modelFailed(let provider, let name, let message):
            if let message, !message.isEmpty {
                return tr("\(provider.serverName) couldn't run \(Self.shortName(name)). It said: \(Self.shortMessage(message))")
            }
            return tr("\(provider.serverName) couldn't run \(Self.shortName(name)). Pick a smaller model or try again.")
        case .thinkingOnly:
            return tr("This model spent its whole answer thinking. Try again, or pick a model that doesn't think first.")
        case .server(let provider, let status, let message):
            if let message, !message.isEmpty {
                return tr("\(provider.serverName) said: \(Self.shortMessage(message))")
            }
            let code = status > 0 ? tr(" (error \(status))") : ""
            return tr("\(provider.serverName) couldn't answer\(code). Try again in a moment.")
        case .badResponse(let provider):
            return tr("\(provider.serverName) sent an answer \(Brand.name) can't read. Check that it's up to date.")
        }
    }

    /// True when nothing could be reached at all (logged quietly: expected while the other app is closed).
    var isUnreachable: Bool {
        switch self {
        case .notRunning, .notInstalled, .timedOut, .invalidAddress, .notLoopback, .redirectRefused: return true
        default: return false
        }
    }

    /// Whether the server answered, for the check-up's "Server" line. nil when it was never asked (the address
    /// was refused, or no model was picked), so the report never claims an answer that did not happen.
    var serverAnswered: Bool? {
        switch self {
        case .invalidAddress, .notLoopback, .noModelSelected: return nil
        case .notRunning, .notInstalled, .timedOut, .redirectRefused: return false
        default: return true
        }
    }

    /// How soon a failed load is worth trying again without the user doing anything: soon while the other app
    /// is simply not up yet, slowly when it answers but something else is wrong. nil when only a settings
    /// change can help (that reloads by itself).
    var retryDelay: RetryDelay? {
        switch self {
        case .notRunning, .notInstalled, .timedOut: return .soon
        case .noModels, .modelMissing, .modelNotLoaded, .modelFailed, .server, .badResponse, .thinkingOnly: return .later
        case .invalidAddress, .notLoopback, .noModelSelected, .cloudModel, .redirectRefused: return nil
        }
    }

    enum RetryDelay { case soon, later }

    private static func shortName(_ name: String) -> String {
        "\u{201C}" + String(name.prefix(60)) + "\u{201D}"
    }

    private static func shortMessage(_ message: String) -> String {
        let line = message.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > 140 ? String(line.prefix(140)) + "…" : line
    }
}

extension ProviderKind {
    /// The app's name as people know it, for messages.
    var serverName: String {
        switch self {
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .llama, .apple: return title
        }
    }
}

/// One model a server offers, for the picker on the Models page.
struct LocalServerModel: Equatable, Identifiable {
    var name: String
    /// e.g. "3.2B · Q4_K_M · 2.0 GB"; empty when the server says nothing more.
    var detail: String
    /// Runs on another computer (an Ollama cloud model): the server would send the text there. Never offered.
    var isRemote = false
    var id: String { name }
}

/// One parsed piece of a streamed answer.
enum LocalServerEvent: Equatable {
    case text(String)
    /// A thinking model's reasoning (Ollama's `thinking`, LM Studio's `reasoning_content`). Never shown.
    case thinking
    /// The server finished (Ollama's `done: true`, a `finish_reason`, or `data: [DONE]`).
    case done
    /// The server stopped at the token limit, in the middle of the answer. Only told apart from `done` for a chat
    /// answer: a suggestion ends there all the time.
    case cutOff
    /// An error inside the stream.
    case error(String)
}

/// Splits a byte stream into lines. A chunk may end anywhere, also inside a multi-byte UTF-8 character: bytes wait
/// until their line is complete, and a newline byte never occurs inside a UTF-8 sequence.
struct LineSplitter {
    private var buffer = Data()
    /// A line longer than this is dropped rather than held forever.
    var maxLineBytes = 1 << 20

    mutating func feed(_ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var line = buffer[buffer.startIndex..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            lines.append(String(decoding: line, as: UTF8.self))
            buffer = Data(buffer[buffer.index(after: newline)...])
        }
        if buffer.count > maxLineBytes { buffer.removeAll() }
        return lines
    }

    /// What is left when the stream ends without a final newline.
    mutating func finish() -> [String] {
        defer { buffer.removeAll() }
        guard !buffer.isEmpty else { return [] }
        var line = buffer
        if line.last == 0x0D { line = line.dropLast() }
        return [String(decoding: line, as: UTF8.self)]
    }
}

/// Requests and answers for one server kind.
enum LocalServerAPI {
    // MARK: Requests

    static func listRequest(provider: ProviderKind, baseURL: URL) -> URLRequest {
        let path = provider == .lmStudio ? "v1/models" : "api/tags"
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Plain-text continuation of a raw prompt: no chat template, greedy, stops at a newline like the built-in model.
    static func completionRequest(
        provider: ProviderKind, baseURL: URL, model: String, prompt: String, maxTokens: Int,
        keepAlive: String = keepAlive
    ) -> URLRequest {
        let body: [String: Any]
        let path: String
        if provider == .lmStudio {
            path = "v1/completions"
            body = [
                "model": model, "prompt": prompt, "max_tokens": maxTokens, "stop": stopSequences,
                "stream": true, "temperature": 0,
            ]
        } else {
            path = "api/generate"
            body = [
                "model": model, "prompt": prompt, "raw": true, "stream": true, "keep_alive": keepAlive,
                "options": ["num_predict": maxTokens, "stop": stopSequences, "temperature": 0],
            ]
        }
        return post(baseURL.appendingPathComponent(path), body: body)
    }

    /// A chat turn with the server's own template, for rewriting.
    static func chatRequest(
        provider: ProviderKind, baseURL: URL, model: String, system: String, user: String, maxTokens: Int,
        keepAlive: String = keepAlive
    ) -> URLRequest {
        let messages = [["role": "system", "content": system], ["role": "user", "content": user]]
        let body: [String: Any]
        let path: String
        if provider == .lmStudio {
            path = "v1/chat/completions"
            body = ["model": model, "messages": messages, "max_tokens": maxTokens, "stream": true, "temperature": 0.3]
        } else {
            path = "api/chat"
            // `think: false` keeps thinking models (qwen3, deepseek-r1) from spending the whole budget on
            // thinking. Models that cannot think accept it too; only `true` is refused by them.
            body = [
                "model": model, "messages": messages, "stream": true, "keep_alive": keepAlive, "think": false,
                "options": ["num_predict": maxTokens, "temperature": 0.3],
            ]
        }
        return post(baseURL.appendingPathComponent(path), body: body)
    }

    /// The same stop as the built-in model: a suggestion never runs onto the next line.
    static let stopSequences = ["\n"]
    /// Keeps the model loaded between bursts of typing, so the next suggestion does not wait for a reload.
    static let keepAlive = "30m"
    /// For a model only Rewrite uses: about as long as `RewriteModel` keeps one of its own.
    static let rewriteKeepAlive = "3m"

    private static func post(_ url: URL, body: [String: Any]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    // MARK: Model lists

    static func parseModels(_ data: Data, provider: ProviderKind) throws -> [LocalServerModel] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalServerError.badResponse(provider)
        }
        if provider == .lmStudio {
            guard let entries = object["data"] as? [[String: Any]] else { throw LocalServerError.badResponse(provider) }
            return entries.compactMap { entry in
                guard let id = entry["id"] as? String, !id.isEmpty, !isEmbeddingModel(id) else { return nil }
                return LocalServerModel(name: id, detail: "")
            }
        }
        guard let entries = object["models"] as? [[String: Any]] else { throw LocalServerError.badResponse(provider) }
        return entries.compactMap { entry in
            guard let name = (entry["name"] as? String) ?? (entry["model"] as? String), !name.isEmpty else { return nil }
            let details = entry["details"] as? [String: Any]
            var parts: [String] = []
            if let size = details?["parameter_size"] as? String, !size.isEmpty { parts.append(size) }
            if let quantization = details?["quantization_level"] as? String, !quantization.isEmpty { parts.append(quantization) }
            if let bytes = (entry["size"] as? NSNumber)?.int64Value, bytes > 0 {
                parts.append(ModelCatalog.formattedSize(bytes))
            }
            return LocalServerModel(name: name, detail: parts.joined(separator: " · "), isRemote: isCloudModel(name: name, entry: entry))
        }
    }

    /// Ollama lists cloud models next to local ones and forwards their requests to the cloud. They carry
    /// `remote_host` / `remote_model` (also stubs made with `ollama create`); their names end in `cloud`.
    static func isCloudModel(name: String, entry: [String: Any]) -> Bool {
        for key in ["remote_host", "remote_model"] {
            if let value = entry[key] as? String, !value.isEmpty { return true }
        }
        let tag = name.split(separator: ":").last.map(String.init)?.lowercased() ?? ""
        return name.contains(":") && (tag == "cloud" || tag.hasSuffix("-cloud"))
    }

    /// LM Studio lists embedding models next to chat models; they cannot write text.
    private static func isEmbeddingModel(_ id: String) -> Bool {
        id.lowercased().contains("embed")
    }

    // MARK: Streams

    /// Parses one line of a streamed answer. `chat` selects the chat answer shape (`message.content`,
    /// `choices[].delta.content`) over plain completion (`response`, `choices[].text`). Returns nil for lines that
    /// carry nothing (SSE comments, `event:` lines, blank keep-alive lines).
    static func parseStreamLine(_ line: String, provider: ProviderKind, chat: Bool) -> [LocalServerEvent]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let json: String
        if provider == .lmStudio {
            // Server-sent events: only `data:` lines matter.
            guard trimmed.hasPrefix("data:") else {
                // A plain JSON line (some servers answer errors without SSE framing).
                guard trimmed.hasPrefix("{") else { return nil }
                return parseJSONLine(trimmed, provider: provider, chat: chat)
            }
            json = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if json == "[DONE]" { return [.done] }
        } else {
            json = trimmed
        }
        return parseJSONLine(json, provider: provider, chat: chat)
    }

    private static func parseJSONLine(_ json: String, provider: ProviderKind, chat: Bool) -> [LocalServerEvent]? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            return [.error("")]
        }
        if let message = errorMessage(in: object) { return [.error(message)] }
        var events: [LocalServerEvent] = []
        if provider == .lmStudio {
            let choice = (object["choices"] as? [[String: Any]])?.first
            let delta = choice?["delta"] as? [String: Any]
            if chat, ["reasoning_content", "reasoning"].contains(where: { !((delta?[$0] as? String) ?? "").isEmpty }) {
                events.append(.thinking)
            }
            let text = chat ? delta?["content"] as? String : choice?["text"] as? String
            if let text, !text.isEmpty { events.append(.text(text)) }
            if let reason = choice?["finish_reason"], !(reason is NSNull) {
                events.append(chat && reason as? String == "length" ? .cutOff : .done)
            }
        } else {
            let message = object["message"] as? [String: Any]
            let thinking = chat ? message?["thinking"] as? String : object["thinking"] as? String
            if let thinking, !thinking.isEmpty { events.append(.thinking) }
            let text = chat ? message?["content"] as? String : object["response"] as? String
            if let text, !text.isEmpty { events.append(.text(text)) }
            if object["done"] as? Bool == true {
                events.append(chat && object["done_reason"] as? String == "length" ? .cutOff : .done)
            }
        }
        return events
    }

    /// `{"error": "..."}` (Ollama, older LM Studio) or `{"error": {"message": "..."}}` (OpenAI style).
    static func errorMessage(in object: [String: Any]) -> String? {
        if let text = object["error"] as? String { return text }
        if let nested = object["error"] as? [String: Any] { return (nested["message"] as? String) ?? "" }
        return nil
    }

    /// The error message of a whole (non-streamed) error body, if it has one.
    static func errorMessage(inBody data: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return errorMessage(in: object)
        }
        // An error body may also arrive as one SSE `data:` line.
        let text = String(decoding: data.prefix(4096), as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("data:") {
            let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
               let message = errorMessage(in: object) {
                return message
            }
        }
        return nil
    }

    /// Maps an HTTP error to a plain message. A missing model has its own message; otherwise the server's text is
    /// kept only when `keepServerText` (requests that carried no prompt), so typed text can never be echoed into
    /// the UI or a log.
    static func error(
        status: Int, body: Data, provider: ProviderKind, model: String?, keepServerText: Bool
    ) -> LocalServerError {
        let message = errorMessage(inBody: body)
        if message.map(isModelNotLoaded) ?? false { return .modelNotLoaded(provider) }
        if let model, !model.isEmpty, status == 404 || (message.map(isModelNotFound) ?? false) {
            return .modelMissing(provider, model)
        }
        return .server(provider, status: status, message: keepServerText ? message : nil)
    }

    /// The error text of a streamed answer, mapped the same way (it came from a request with a prompt).
    /// `keepServerText`: only for requests whose prompt holds nothing typed (the model check in `prepare()`).
    static func streamError(_ message: String, provider: ProviderKind, model: String, keepServerText: Bool = false) -> LocalServerError {
        if isModelNotLoaded(message) { return .modelNotLoaded(provider) }
        if isModelNotFound(message) { return .modelMissing(provider, model) }
        if message.isEmpty { return .badResponse(provider) }
        return .server(provider, status: 0, message: keepServerText ? message : nil)
    }

    private static func isModelNotFound(_ message: String) -> Bool {
        let text = message.lowercased()
        return text.contains("not found") && text.contains("model") || text.contains("model_not_found")
    }

    /// LM Studio with just-in-time loading off: it has the model on disk but nothing in memory.
    private static func isModelNotLoaded(_ message: String) -> Bool {
        let text = message.lowercased()
        return text.contains("no models loaded") || text.contains("model is not loaded") || text.contains("model not loaded")
    }
}
