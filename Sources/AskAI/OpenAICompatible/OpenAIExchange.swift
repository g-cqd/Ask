public import Foundation

/// Converts a neutral ``ModelRequest`` into an OpenAI chat-completions ``HTTPRequest`` and decodes SSE with
/// ``OpenAIStreamDecoder``.
public struct OpenAIExchange: WireExchange {
    public typealias Decoder = OpenAIStreamDecoder

    public let url: URL
    public let apiKey: String?
    public let headers: [String: String]
    public let metadata: [String: String]?

    /// An exchange targeting `baseURL/chat/completions` with `apiKey`, `headers`, and optional request `metadata`.
    public init(
        baseURL: URL,
        apiKey: String? = nil,
        headers: [String: String] = [:],
        metadata: [String: String]? = nil
    ) {
        self.url = baseURL.appending(path: "chat/completions")
        self.apiKey = apiKey
        self.headers = headers
        self.metadata = metadata
    }

    public func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
        guard request.thinking == nil else { throw ThinkingError.unsupportedProtocol("OpenAI chat completions") }
        return ProviderEndpoint.makeRequest(
            url: url,
            apiKey: apiKey,
            headers: headers,
            body: OpenAIRequestEncoder.encode(request, metadata: metadata)
        )
    }
}
