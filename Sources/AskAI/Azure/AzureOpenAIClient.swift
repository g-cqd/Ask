public import Foundation

/// Azure AI Foundry / Azure OpenAI client supporting both deployment chat completions
/// (`{baseURL}/openai/deployments/{model}/chat/completions?api-version=...`) and Responses API
/// (`{baseURL}/openai/v1/responses?api-version=...`), with `api-key` header or Entra ID Bearer auth.
public struct AzureOpenAIClient: Sendable {
    private struct CompletionsExchange: WireExchange {
        typealias Decoder = OpenAIStreamDecoder

        let baseURL: URL
        let apiKey: String?
        let auth: ProviderAuthScheme
        let apiVersion: String
        let headers: [String: String]
        let compat: OpenAICompat

        func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
            guard request.thinking == nil else {
                throw ThinkingError.unsupportedProtocol("Azure OpenAI chat completions")
            }
            let url = try AzureOpenAIClient.deploymentURL(
                baseURL: baseURL,
                deployment: request.model,
                apiVersion: apiVersion,
                responses: false
            )
            return ProviderEndpoint.makeRequest(
                url: url,
                apiKey: apiKey,
                auth: auth,
                headers: headers,
                body: OpenAIRequestEncoder.encode(request, compat: compat)
            )
        }
    }

    private struct ResponsesExchange: WireExchange {
        typealias Decoder = ResponsesStreamDecoder

        let baseURL: URL
        let apiKey: String?
        let auth: ProviderAuthScheme
        let apiVersion: String
        let headers: [String: String]

        func makeRequest(_ request: ModelRequest) throws -> HTTPRequest {
            if let problem = request.thinking?.responsesProblem { throw problem }
            let url = try AzureOpenAIClient.deploymentURL(
                baseURL: baseURL,
                deployment: request.model,
                apiVersion: apiVersion,
                responses: true
            )
            return ProviderEndpoint.makeRequest(
                url: url,
                apiKey: apiKey,
                auth: auth,
                headers: headers,
                body: ResponsesRequestEncoder.encode(request, dialect: .standard)
            )
        }
    }

    private let transport: any HTTPTransport
    private let baseURL: URL
    private let apiKey: String?
    private let auth: ProviderAuthScheme
    private let apiVersion: String
    private let responses: Bool
    private let headers: [String: String]
    private let compat: OpenAICompat

    public init(
        transport: any HTTPTransport,
        baseURL: URL,
        apiKey: String?,
        auth: ProviderAuthScheme = .header("api-key"),
        apiVersion: String = "2024-10-21",
        responses: Bool = false,
        headers: [String: String] = [:],
        compat: OpenAICompat = .default
    ) {
        self.transport = transport
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.auth = auth
        self.apiVersion = apiVersion
        self.responses = responses
        self.headers = headers
        self.compat = compat
    }

    /// Validates an Azure `api-version` string (`YYYY-MM-DD[-preview]`).
    public static func isValidAPIVersion(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 32 else { return false }
        return value.utf8.allSatisfy { b in (b >= 48 && b <= 57) || (b >= 97 && b <= 122) || b == 45 }
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        if responses {
            return ProviderStream.events(
                request,
                using: ResponsesExchange(
                    baseURL: baseURL,
                    apiKey: apiKey,
                    auth: auth,
                    apiVersion: apiVersion,
                    headers: headers
                ),
                over: transport
            )
        }
        return ProviderStream.events(
            request,
            using: CompletionsExchange(
                baseURL: baseURL,
                apiKey: apiKey,
                auth: auth,
                apiVersion: apiVersion,
                headers: headers,
                compat: compat
            ),
            over: transport
        )
    }

    static func deploymentURL(baseURL: URL, deployment: String, apiVersion: String, responses: Bool) throws -> URL {
        guard isValidAPIVersion(apiVersion) else {
            throw HTTPTransportError.failed("invalid Azure api-version")
        }
        let root = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let safeDeployment = deployment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? deployment
        let path: String
        if responses {
            path = root.hasSuffix("/openai/v1") ? "\(root)/responses" : "\(root)/openai/v1/responses"
        } else {
            path = "\(root)/openai/deployments/\(safeDeployment)/chat/completions"
        }
        guard var components = URLComponents(string: path) else {
            throw HTTPTransportError.failed("invalid Azure OpenAI URL")
        }
        var query = components.queryItems ?? []
        query.append(URLQueryItem(name: "api-version", value: apiVersion))
        components.queryItems = query
        guard let url = components.url else { throw HTTPTransportError.failed("invalid Azure OpenAI URL") }
        return url
    }
}
