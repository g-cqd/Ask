internal import Foundation

/// Dispatches only models from this account's catalog. No policy enablement, protocol guessing or automatic 401 replay.
public struct CopilotClient: Sendable {
    private let catalog: CopilotCatalog
    private let transport: any HTTPTransport
    private let session = UUID().uuidString
    private let interaction = CopilotInteraction()
    public init(file: CredentialFile, transport: any HTTPTransport, connection: ConnectionRecord? = nil) {
        catalog = CopilotCatalog(file: file, transport: transport, connection: connection)
        self.transport = transport
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        .producing { yield in
            let now = Date().timeIntervalSince1970
            let models = try await catalog.models(now: now)
            guard let model = models.first(where: { $0.id == request.model }), let path = model.api else {
                throw SignInError.invalidResponse(
                    "Model is not in the Copilot account catalog; refresh with ask models copilot-vscode"
                )
            }
            let credential = try await catalog.access.credentials(now: now)
            let url = try CopilotProtocol.endpoint(credential.apiURL).appending(path: String(path.dropFirst()))
            let last = request.messages.last
            let userInitiated =
                last?.role == .user
                && last?.blocks
                    .contains(where: {
                        switch $0 {
                            case .text, .image: return true
                            default: return false
                        }
                    }) == true
            var headers = CopilotProtocol.chatHeaders(
                credential,
                session: session,
                interaction: interaction.id(startingNew: userInitiated),
                userInitiated: userInitiated,
                version: await catalog.versions.current(now: now)
            )
            // VS Code sends this whenever a message holds an image and the model takes images.
            if request.messages.contains(where: \.holdsImages) { headers.append(("copilot-vision-request", "true")) }
            let body = try Self.body(for: request, path: path)
            let http = HTTPRequest(url: url, method: "POST", headers: headers, body: body, allowsRedirects: false)
            let guarded = CopilotTransport(inner: transport, url: url)
            switch path {
                case "/responses":
                    for try await event in ProviderStream.events(
                        http,
                        over: guarded,
                        decoder: ResponsesStreamDecoder.self,
                        succeeds: { $0 == 200 }
                    ) { yield(event) }
                case "/v1/messages":
                    var http = http
                    http.headers.append(("anthropic-version", "2023-06-01"))
                    for try await event in ProviderStream.events(
                        http,
                        over: guarded,
                        decoder: AnthropicStreamDecoder.self,
                        succeeds: { $0 == 200 }
                    ) { yield(event) }
                default:
                    for try await event in ProviderStream.events(
                        http,
                        over: guarded,
                        decoder: OpenAIStreamDecoder.self,
                        succeeds: { $0 == 200 }
                    ) { yield(event) }
            }
        }
    }

    /// The request's body in the protocol `path` speaks, after refusing a thinking setting that protocol cannot carry.
    private static func body(for request: ModelRequest, path: String) throws -> [UInt8] {
        if path == "/responses", let problem = request.thinking?.responsesProblem { throw problem }
        if path == "/v1/messages",
            let problem = request.thinking?.anthropicProblem(maximumTokens: request.maxTokens)
        {
            throw problem
        }
        if path == "/chat/completions", request.thinking != nil {
            throw ThinkingError.unsupportedProtocol("OpenAI chat completions")
        }
        switch path {
            case "/responses": return ResponsesRequestEncoder.encode(request, dialect: .standard)
            case "/v1/messages": return AnthropicRequestEncoder.encode(request)
            default: return OpenAIRequestEncoder.encode(request)
        }
    }
}
