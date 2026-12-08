public import Foundation

/// Converts a neutral ``ModelRequest`` into an Anthropic Messages ``HTTPRequest`` and decodes SSE with ``AnthropicStreamDecoder``.
public struct AnthropicExchange: WireExchange {
    public typealias Decoder = AnthropicStreamDecoder

    public let endpoint: URL
    public let auth: AnthropicClient.Auth
    public let version: String

    /// An exchange targeting `endpoint` under `auth`, naming `version` in `User-Agent`.
    public init(
        endpoint: URL = AnthropicClient.endpoint,
        auth: AnthropicClient.Auth,
        version: String = ClaudeVersions.known
    ) {
        self.endpoint = endpoint
        self.auth = auth
        self.version = version
    }

    public func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
        if let problem = request.thinking?.anthropicProblem(maximumTokens: request.maxTokens) { throw problem }
        return HTTPRequest(
            url: endpoint,
            method: "POST",
            headers: AnthropicClient.headers(for: auth, version: version),
            body: AnthropicRequestEncoder.encode(request),
            allowsRedirects: false
        )
    }

    public func succeeds(_ status: Int) -> Bool { status == 200 }
}
