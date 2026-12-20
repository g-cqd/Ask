public import Foundation

/// Converts a neutral ``ModelRequest`` into an OpenAI chat-completions ``HTTPRequest`` and decodes SSE with
/// ``OpenAIStreamDecoder``.
public struct OpenAIExchange: WireExchange {
    public typealias Decoder = OpenAIStreamDecoder

    public let url: URL
    public let apiKey: String?
    public let auth: ProviderAuthScheme
    public let headers: [String: String]
    public let compat: OpenAICompat
    public let metadata: [String: String]?

    /// An exchange targeting `baseURL/chat/completions` with `apiKey`, `auth`, `headers`, `compat`, and optional request `metadata`.
    public init(
        baseURL: URL,
        apiKey: String? = nil,
        auth: ProviderAuthScheme = .bearer,
        headers: [String: String] = [:],
        compat: OpenAICompat = .default,
        metadata: [String: String]? = nil
    ) {
        self.url = baseURL.appending(path: "chat/completions")
        self.apiKey = apiKey
        self.auth = auth
        self.headers = headers
        self.compat = compat
        self.metadata = metadata
    }

    public func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
        guard request.thinking == nil else { throw ThinkingError.unsupportedProtocol("OpenAI chat completions") }
        return ProviderEndpoint.makeRequest(
            url: url,
            apiKey: apiKey,
            auth: auth,
            headers: headers,
            body: OpenAIRequestEncoder.encode(request, compat: compat, metadata: metadata)
        )
    }
}
