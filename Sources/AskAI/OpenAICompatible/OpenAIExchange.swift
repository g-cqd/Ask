public import Foundation

/// Converts a neutral ``ModelRequest`` into an OpenAI chat-completions ``HTTPRequest`` and decodes SSE with
/// ``OpenAIStreamDecoder``.
public struct OpenAIExchange: WireExchange {
    public typealias Decoder = OpenAIStreamDecoder

    public let url: URL
    public let apiKey: String?
    public let headers: [String: String]

    /// An exchange targeting `baseURL/chat/completions` with `apiKey` and `headers`.
    public init(baseURL: URL, apiKey: String? = nil, headers: [String: String] = [:]) {
        self.url = baseURL.appending(path: "chat/completions")
        self.apiKey = apiKey
        self.headers = headers
    }

    public func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
        guard request.thinking == nil else { throw ThinkingError.unsupportedProtocol("OpenAI chat completions") }
        return ProviderEndpoint.makeRequest(
            url: url,
            apiKey: apiKey,
            headers: headers,
            body: OpenAIRequestEncoder.encode(request)
        )
    }
}
