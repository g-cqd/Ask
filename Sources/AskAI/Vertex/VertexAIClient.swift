public import Foundation

/// Google Vertex AI client supporting both Vertex Gemini (`publishers/google/models/{model}:streamGenerateContent?alt=sse`)
/// and Vertex Anthropic (`publishers/anthropic/models/{model}:streamRawPredict`), authenticated via an OAuth/ADC bearer token.
public struct VertexAIClient: Sendable {
    private struct GeminiExchange: WireExchange {
        typealias Decoder = AgyStreamDecoder

        let region: String
        let project: String
        let baseURL: URL
        let bearerToken: String?
        let headers: [String: String]

        func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
            guard ProviderSettings.isValidCloudRegion(region), VertexAIClient.isValidProjectID(project) else {
                throw HTTPTransportError.failed("Vertex AI requires a valid region and project id")
            }
            let root = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let safeModel = request.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? request.model
            let raw =
                "\(root)/projects/\(project)/locations/\(region)/publishers/google/models/\(safeModel):streamGenerateContent?alt=sse"
            guard let url = URL(string: raw) else { throw HTTPTransportError.failed("invalid Vertex Gemini URL") }
            let envelope = try AgyRequestEncoder.encode(request, project: project, requestID: "vertex")
            let inner = try GoogleGenerativeAIClient.Exchange.unwrapInnerRequest(envelope)
            return ProviderEndpoint.makeRequest(
                url: url,
                apiKey: bearerToken,
                auth: .bearer,
                headers: headers,
                body: inner
            )
        }

        func succeeds(_ status: Int) -> Bool { (200 ... 299).contains(status) }
    }

    private struct AnthropicExchange: WireExchange {
        typealias Decoder = AnthropicStreamDecoder

        let region: String
        let project: String
        let baseURL: URL
        let bearerToken: String?
        let headers: [String: String]

        func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
            guard ProviderSettings.isValidCloudRegion(region), VertexAIClient.isValidProjectID(project) else {
                throw HTTPTransportError.failed("Vertex AI requires a valid region and project id")
            }
            if let problem = request.thinking?.anthropicProblem(maximumTokens: request.maxTokens) { throw problem }
            let root = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let safeModel = request.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? request.model
            let raw =
                "\(root)/projects/\(project)/locations/\(region)/publishers/anthropic/models/\(safeModel):streamRawPredict"
            guard let url = URL(string: raw) else { throw HTTPTransportError.failed("invalid Vertex Anthropic URL") }
            var body = AnthropicRequestEncoder.encode(request)
            if body.last == UInt8(ascii: "}") {
                body.removeLast()
                body.append(contentsOf: #","anthropic_version":"vertex-2023-10-16"}"#.utf8)
            }
            return ProviderEndpoint.makeRequest(
                url: url,
                apiKey: bearerToken,
                auth: .bearer,
                headers: headers,
                body: body
            )
        }

        func succeeds(_ status: Int) -> Bool { status == 200 }
    }

    private let transport: any HTTPTransport
    private let region: String
    private let project: String
    private let baseURL: URL
    private let bearerToken: String?
    private let dialect: ResolvedModel.VertexDialect
    private let headers: [String: String]

    public init(
        transport: any HTTPTransport,
        region: String,
        project: String,
        baseURL: URL,
        bearerToken: String?,
        dialect: ResolvedModel.VertexDialect,
        headers: [String: String] = [:]
    ) {
        self.transport = transport
        self.region = region
        self.project = project
        self.baseURL = baseURL
        self.bearerToken = bearerToken
        self.dialect = dialect
        self.headers = headers
    }

    public static func isValidProjectID(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 128 else { return false }
        return value.utf8.allSatisfy { b in
            (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 46 || b == 58
        }
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        switch dialect {
            case .gemini:
                ProviderStream.events(
                    request,
                    using: GeminiExchange(
                        region: region,
                        project: project,
                        baseURL: baseURL,
                        bearerToken: bearerToken,
                        headers: headers
                    ),
                    over: transport
                )
            case .anthropic:
                ProviderStream.events(
                    request,
                    using: AnthropicExchange(
                        region: region,
                        project: project,
                        baseURL: baseURL,
                        bearerToken: bearerToken,
                        headers: headers
                    ),
                    over: transport
                )
        }
    }
}
