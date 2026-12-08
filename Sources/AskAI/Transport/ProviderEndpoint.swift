public import Foundation

/// Where a provider's streaming requests go, and how they are authenticated: the part of a client that is the same
/// whatever the protocol. A client supplies the body its protocol encodes and the decoder that reads the answer.
struct ProviderEndpoint: Sendable {
    private let transport: any HTTPTransport
    private let url: URL
    private let apiKey: String?
    private let headers: [String: String]

    /// The endpoint `path` beneath `baseURL`.
    /// - Parameters:
    ///   - transport: what sends the requests.
    ///   - baseURL: the API root.
    ///   - path: the protocol's path beneath it.
    ///   - apiKey: sent as a bearer token when there is one.
    ///   - headers: extra headers the server asks for.
    init(transport: any HTTPTransport, baseURL: URL, path: String, apiKey: String?, headers: [String: String]) {
        self.init(transport: transport, url: baseURL.appending(path: path), apiKey: apiKey, headers: headers)
    }

    /// The endpoint at `url` exactly as given, for a protocol whose address has a query.
    /// - Parameters:
    ///   - transport: what sends the requests.
    ///   - url: the whole address.
    ///   - apiKey: sent as a bearer token when there is one.
    ///   - headers: extra headers the server asks for; one named like a default replaces it.
    init(transport: any HTTPTransport, url: URL, apiKey: String?, headers: [String: String]) {
        self.transport = transport
        self.url = url
        self.apiKey = apiKey
        self.headers = headers
    }

    /// Builds the wire ``HTTPRequest`` for `body`, applying defaults and replacing any header named in `headers`.
    static func makeRequest(
        url: URL,
        apiKey: String?,
        headers: [String: String],
        body: [UInt8]
    ) -> HTTPRequest {
        var fields: [(name: String, value: String)] = [
            ("content-type", "application/json"), ("accept", "text/event-stream"), ("accept-encoding", "gzip")
        ]
        if let apiKey, !apiKey.isEmpty { fields.append(("authorization", "Bearer \(apiKey)")) }
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            let lower = name.lowercased()
            fields.removeAll { $0.name.lowercased() == lower }
            fields.append((name: lower, value: value))
        }
        return HTTPRequest(url: url, method: "POST", headers: fields, body: body, allowsRedirects: false)
    }

    /// Sends `body` as a server-sent-events request and streams what `decoder` makes of the answer.
    func stream<Decoder: ModelEventDecoding>(_ body: [UInt8], decoder: Decoder.Type)
        -> AsyncThrowingStream<ModelEvent, any Error>
    {
        ProviderStream.events(
            Self.makeRequest(url: url, apiKey: apiKey, headers: headers, body: body),
            over: transport,
            decoder: decoder,
            succeeds: { (200 ... 299).contains($0) }
        )
    }
}
