import Foundation

/// Where a local model server (Ollama, LM Studio) listens, and the rule that keeps typed text on this Mac:
/// only loopback hosts are ever contacted.
///
/// The check is strict on purpose. The host must be exactly `localhost`, `127.0.0.1` or `::1` (`[::1]` in a URL),
/// with no user name or password, so lookalikes such as `localhost.example.com`, `127.0.0.1.nip.io` or
/// `user@example.com` are refused. Every request is checked again right before it is sent
/// (`LocalServerTransport`), and redirects are refused there too.
enum LocalServerAddress {
    /// Hosts that always mean this Mac. Compared after lower-casing and removing IPv6 brackets.
    static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]

    /// Paths that may follow the port and are dropped: the API's own prefixes, added again per request.
    static let acceptedPaths: Set<String> = ["", "/", "/v1", "/v1/", "/api", "/api/"]

    static func defaultAddress(for provider: ProviderKind) -> String {
        switch provider {
        case .ollama: return "http://localhost:11434"
        case .lmStudio: return "http://localhost:1234"
        case .llama, .mlx, .apple: return ""
        }
    }

    /// The server's base URL from what the user typed; empty means the provider's default.
    /// A bare `localhost:11434` gets `http://` in front.
    static func baseURL(from typed: String, provider: ProviderKind) throws -> URL {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = defaultAddress(for: provider) }
        if !text.contains("://") { text = "http://" + text }
        guard let components = URLComponents(string: text) else { throw LocalServerError.invalidAddress(provider) }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw LocalServerError.invalidAddress(provider)
        }
        guard components.user == nil, components.password == nil else { throw LocalServerError.notLoopback }
        guard let host = components.host, !host.isEmpty else { throw LocalServerError.invalidAddress(provider) }
        guard isLoopbackHost(host) else { throw LocalServerError.notLoopback }
        if let port = components.port, !(1...65_535).contains(port) { throw LocalServerError.invalidAddress(provider) }
        guard components.query == nil, components.fragment == nil else { throw LocalServerError.invalidAddress(provider) }
        // The base URL people copy from the other app's docs (`…:1234/v1`, `…:11434/api`) means the same server.
        guard acceptedPaths.contains(components.path.lowercased()) else { throw LocalServerError.invalidAddress(provider) }

        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = normalizedHost(host) == "::1" ? "[::1]" : normalizedHost(host)
        clean.port = components.port
        guard let url = clean.url, isAllowed(url) else { throw LocalServerError.invalidAddress(provider) }
        return url
    }

    /// The rule every outgoing request must pass: http(s), a loopback host, no user name or password.
    static func isAllowed(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              let host = components.host, isLoopbackHost(host) else { return false }
        // Foundation's own reading of the host must agree, so no parser difference can slip another host through.
        guard let foundationHost = url.host, isLoopbackHost(foundationHost) else { return false }
        return true
    }

    static func isLoopbackHost(_ host: String) -> Bool {
        loopbackHosts.contains(normalizedHost(host))
    }

    private static func normalizedHost(_ host: String) -> String {
        var host = host.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        return host
    }
}
