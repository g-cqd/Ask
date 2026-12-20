public import Foundation

/// Streams chat completions and lists models for a Mistral Vibe OIDC subscription connection.
///
/// Refreshes the ID token lazily through ``MistralVibeAccess``, sends the tenant headers
/// (`x-external-organization-id`, `x-external-workspace-id`), tracks the latest Vibe CLI version via
/// ``VibeVersions``, and attaches Vibe CLI attribution `metadata` to every completion body.
public struct MistralVibeClient: Sendable {
    private let transport: any HTTPTransport
    private let access: MistralVibeAccess
    private let versions: VibeVersions
    private let sessionID: String
    private let baseURL: URL
    private let now: @Sendable () -> Double

    public init(
        file: CredentialFile,
        transport: any HTTPTransport,
        versions: VibeVersions? = nil,
        connection: ConnectionRecord? = nil,
        sessionID: String = UUID().uuidString.lowercased(),
        baseURL: URL? = nil,
        now: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 }
    ) {
        self.transport = transport
        access = MistralVibeAccess(file: file, transport: transport, connection: connection)
        self.versions = versions ?? VibeVersions.beside(file, transport: transport)
        self.sessionID = sessionID
        self.baseURL = baseURL ?? URL.constant(MistralVibeProtocol.apiBaseURL)
        self.now = now
    }

    /// Streams `request` over Mistral's chat-completions endpoint with OIDC ID token, tenant headers, and Vibe metadata.
    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let timestamp = now()
                    let credentials = try await access.credentials(now: timestamp)
                    let version = await versions.current(now: timestamp)
                    let headers = Self.headers(for: credentials, version: version)
                    let metadata = MistralVibeAttribution.metadata(
                        sessionID: sessionID,
                        messages: request.messages,
                        version: version
                    )
                    let exchange = OpenAIExchange(
                        baseURL: baseURL,
                        apiKey: credentials.accessToken,
                        headers: headers,
                        metadata: metadata
                    )
                    for try await event in ProviderStream.events(request, using: exchange, over: transport) {
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Lists available models for the signed-in Mistral Vibe workspace.
    public func models(now: Double) async throws -> [CatalogModel] {
        let credentials = try await access.credentials(now: now)
        let version = await versions.current(now: now)
        let url = baseURL.appending(path: "models")
        let extraHeaders = Self.headers(for: credentials, version: version)
            .sorted { $0.key < $1.key }
            .map { (name: $0.key, value: $0.value) }
        let request = HTTPRequest(
            url: url,
            method: "GET",
            headers: [
                ("authorization", "Bearer \(credentials.accessToken)"),
                ("accept", "application/json"),
                ("accept-encoding", "gzip")
            ] + extraHeaders,
            body: [],
            allowsRedirects: false
        )
        let response = try await transport.collecting(request, limit: 2 << 20)
        guard (200 ..< 300).contains(response.status) else {
            throw ModelCatalogError.refused(status: response.status)
        }
        return try ModelListing(decoding: response.body).models
    }

    public static func headers(for credentials: MistralVibeCredentials, version: String) -> [String: String] {
        [
            "x-external-organization-id": credentials.organizationID,
            "x-external-workspace-id": credentials.workspaceID,
            "user-agent": VibeVersions.clientUserAgent(version: version)
        ]
    }
}
