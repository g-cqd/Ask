public import Foundation

/// Converts a neutral ``ModelRequest`` into a Responses API ``HTTPRequest`` and decodes SSE with ``ResponsesStreamDecoder``.
public struct ResponsesExchange: WireExchange {
    public typealias Decoder = ResponsesStreamDecoder

    public let url: URL
    public let apiKey: String?
    public let auth: ProviderAuthScheme
    public let headers: [String: String]
    public let dialect: ResponsesDialect

    /// An exchange targeting `baseURL/responses` with `apiKey`, `auth`, `headers`, and `dialect`.
    public init(
        baseURL: URL,
        apiKey: String? = nil,
        auth: ProviderAuthScheme = .bearer,
        headers: [String: String] = [:],
        dialect: ResponsesDialect = .standard
    ) {
        self.url = baseURL.appending(path: "responses")
        self.apiKey = apiKey
        self.auth = auth
        self.headers = headers
        self.dialect = dialect
    }

    public func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
        if let problem = request.thinking?.responsesProblem { throw problem }
        return ProviderEndpoint.makeRequest(
            url: url,
            apiKey: apiKey,
            auth: auth,
            headers: headers,
            body: ResponsesRequestEncoder.encode(request, dialect: dialect)
        )
    }
}
