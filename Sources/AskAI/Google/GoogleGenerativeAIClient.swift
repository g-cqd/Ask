internal import AemiJSON
public import Foundation

/// Native Google Gemini Developer API (`google-generative-ai`) client.
///
/// Targets `{baseURL}/models/{model}:streamGenerateContent?alt=sse` (default
/// `https://generativelanguage.googleapis.com/v1beta`) with `x-goog-api-key` (or bearer/custom auth),
/// reusing Ask's Gemini content/tool-schema encoder, thought-signature round-trip handling, and
/// SSE stream decoder without Cloud Code consumer envelopes or headers.
public struct GoogleGenerativeAIClient: Sendable {
    public static let defaultBaseURLString = "https://generativelanguage.googleapis.com/v1beta"

    public struct Exchange: WireExchange {
        public typealias Decoder = AgyStreamDecoder

        public let baseURL: URL
        public let apiKey: String?
        public let auth: ProviderAuthScheme
        public let headers: [String: String]

        public init(
            baseURL: URL? = nil,
            apiKey: String?,
            auth: ProviderAuthScheme = .header("x-goog-api-key"),
            headers: [String: String] = [:]
        ) {
            self.baseURL = baseURL ?? URL.constant(GoogleGenerativeAIClient.defaultBaseURLString)
            self.apiKey = apiKey
            self.auth = auth
            self.headers = headers
        }

        public func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
            let safeModel = request.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? request.model
            let rawURL =
                "\(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/models/\(safeModel):streamGenerateContent?alt=sse"
            guard let url = URL(string: rawURL) else {
                throw HTTPTransportError.failed("invalid Gemini model URL")
            }
            let envelopeBytes = try AgyRequestEncoder.encode(request, project: "public", requestID: "public")
            let innerBytes = try Self.unwrapInnerRequest(envelopeBytes)
            return ProviderEndpoint.makeRequest(
                url: url,
                apiKey: apiKey,
                auth: auth,
                headers: headers,
                body: innerBytes
            )
        }

        public func succeeds(_ status: Int) -> Bool { (200 ... 299).contains(status) }

        /// Extracts the standard Gemini `request` object using `AemiJSON` while dropping Cloud Code-only `labels` / `sessionId`.
        static func unwrapInnerRequest(_ envelopeBytes: [UInt8]) throws -> [UInt8] {
            let doc = try AemiJSON.parse(envelopeBytes)
            let inner = doc.root["request"]
            guard inner.isObject else { throw HTTPTransportError.failed("invalid Gemini request envelope") }
            var writer = JSONStreamWriter()
            writer.object { writer in
                inner.forEachMember { key, value in
                    guard key != "labels", key != "sessionId" else { return }
                    writer.key(String(key))
                    writeJSON(value, into: &writer)
                }
            }
            return writer.finish()
        }

        private static func writeJSON(_ value: JSON, into writer: inout JSONStreamWriter) {
            if value.isNull {
                writer.null()
            } else if let b = value.bool {
                writer.bool(b)
            } else if let i = value.int {
                writer.raw(Array(String(i).utf8))
            } else if let d = value.double {
                writer.number(d)
            } else if let s = value.string {
                writer.string(s)
            } else if let arr = value.array {
                writer.array { w in
                    for item in arr { writeJSON(item, into: &w) }
                }
            } else if value.isObject {
                writer.object { w in
                    value.forEachMember { k, v in
                        w.key(String(k))
                        writeJSON(v, into: &w)
                    }
                }
            }
        }
    }

    private let transport: any HTTPTransport
    private let baseURL: URL
    private let apiKey: String?
    private let auth: ProviderAuthScheme
    private let headers: [String: String]

    public init(
        transport: any HTTPTransport,
        baseURL: URL? = nil,
        apiKey: String?,
        auth: ProviderAuthScheme = .header("x-goog-api-key"),
        headers: [String: String] = [:]
    ) {
        self.transport = transport
        self.baseURL = baseURL ?? URL.constant(Self.defaultBaseURLString)
        self.apiKey = apiKey
        self.auth = auth
        self.headers = headers
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        ProviderStream.events(
            request,
            using: Exchange(baseURL: baseURL, apiKey: apiKey, auth: auth, headers: headers),
            over: transport
        )
    }
}
