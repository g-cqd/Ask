internal import AemiJSON
public import Foundation

/// Streams Anthropic Messages against a user-configured custom endpoint (e.g. LiteLLM Anthropic proxy,
/// Cloudflare AI Gateway, MiniMax/GLM/Kimi Anthropic-compatible endpoints) using `x-api-key`, `Bearer`,
/// or a custom header scheme plus optional extra headers.
public struct CustomAnthropicClient: Sendable {
    struct Exchange: WireExchange {
        typealias Decoder = AnthropicStreamDecoder

        let endpoint: URL
        let apiKey: String?
        let auth: ProviderAuthScheme
        let headers: [String: String]

        func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
            if let problem = request.thinking?.anthropicProblem(maximumTokens: request.maxTokens) { throw problem }
            var extra = headers
            if !extra.keys.contains(where: { $0.lowercased() == "anthropic-version" }) {
                extra["anthropic-version"] = "2023-06-01"
            }
            return ProviderEndpoint.makeRequest(
                url: endpoint,
                apiKey: apiKey,
                auth: auth,
                headers: extra,
                body: AnthropicRequestEncoder.encode(request)
            )
        }

        func succeeds(_ status: Int) -> Bool { status == 200 }
    }

    private let transport: any HTTPTransport
    private let endpoint: URL
    private let apiKey: String?
    private let auth: ProviderAuthScheme
    private let headers: [String: String]

    public init(
        transport: any HTTPTransport,
        baseURL: URL,
        apiKey: String?,
        auth: ProviderAuthScheme = .header("x-api-key"),
        headers: [String: String] = [:]
    ) {
        self.transport = transport
        let path = baseURL.path
        if path.hasSuffix("/v1/messages") || path.hasSuffix("/messages") {
            self.endpoint = baseURL
        } else if path.hasSuffix("/v1") {
            self.endpoint = baseURL.appending(path: "messages")
        } else {
            self.endpoint = baseURL.appending(path: "v1/messages")
        }
        self.apiKey = apiKey
        self.auth = auth
        self.headers = headers
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        ProviderStream.events(
            request,
            using: Exchange(endpoint: endpoint, apiKey: apiKey, auth: auth, headers: headers),
            over: transport
        )
    }
}
