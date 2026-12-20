internal import AskAI
internal import AskAgentCore
internal import Foundation

/// Adapts an OpenAI-compatible client to the loop, optionally refreshing dynamic preset headers (such as `VibeVersions`).
struct OpenAICompatibleProvider: ModelProvider {
    private let streamBody: @Sendable (ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error>

    init(client: OpenAICompatibleClient) {
        self.streamBody = { request in client.stream(request) }
    }

    init(
        transport: any HTTPTransport,
        baseURL: URL,
        apiKey: String?,
        auth: ProviderAuthScheme = .bearer,
        headers: [String: String],
        compat: OpenAICompat = .default,
        vibeVersions: VibeVersions?
    ) {
        self.streamBody = { request in
            guard let vibeVersions, Self.usesDefaultVibeUserAgent(headers) else {
                return OpenAICompatibleClient(
                    transport: transport,
                    baseURL: baseURL,
                    apiKey: apiKey,
                    auth: auth,
                    headers: headers,
                    compat: compat
                )
                .stream(request)
            }
            return ModelStream.after {
                let version = await vibeVersions.current(now: Date().timeIntervalSince1970)
                let merged = Self.replacingUserAgent(in: headers, with: VibeVersions.clientUserAgent(version: version))
                return OpenAICompatibleClient(
                    transport: transport,
                    baseURL: baseURL,
                    apiKey: apiKey,
                    auth: auth,
                    headers: merged,
                    compat: compat
                )
                .stream(request)
            }
        }
    }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> { streamBody(request) }

    static func usesDefaultVibeUserAgent(_ headers: [String: String]) -> Bool {
        let userAgents = headers.filter { $0.key.lowercased() == "user-agent" }
        return userAgents.isEmpty || userAgents.values.allSatisfy { $0 == VibeSignIn.clientUserAgent }
    }

    static func replacingUserAgent(in headers: [String: String], with value: String) -> [String: String] {
        var next = headers.filter { $0.key.lowercased() != "user-agent" }
        next["user-agent"] = value
        return next
    }
}
