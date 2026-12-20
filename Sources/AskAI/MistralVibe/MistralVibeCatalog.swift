internal import Foundation

/// Cached model catalog for a Mistral Vibe OIDC subscription connection (`models-mistral-vibe.json`).
public struct MistralVibeCatalog: Sendable {
    private let file: CredentialFile
    private let cache: ModelCatalogFile
    private let client: MistralVibeClient
    private let connection: ConnectionRecord?

    public init(
        file: CredentialFile,
        transport: any HTTPTransport,
        connection: ConnectionRecord? = nil
    ) {
        self.file = file
        self.connection = connection
        cache = ModelCatalogFile(
            url: file.url.deletingLastPathComponent().appending(path: "models-mistral-vibe.json")
        )
        client = MistralVibeClient(file: file, transport: transport, connection: connection)
    }

    public func cached(now: Double) throws -> [CatalogModel]? {
        guard let credentials = try file.loadMistralVibe(connection: connection) else { return nil }
        return try cache.load(scope: Self.scope(for: credentials), now: now)
    }

    public func models(now: Double, refresh: Bool = false) async throws -> [CatalogModel] {
        if !refresh, let fresh = try cached(now: now) { return fresh }
        let listed = try await client.models(now: now)
        if let credentials = try file.loadMistralVibe(connection: connection) {
            // try?: catalog cache is best-effort; next request simply refreshes from the server
            try? cache.save(listed, scope: Self.scope(for: credentials), now: now)
        }
        return listed
    }

    private static func scope(for credentials: MistralVibeCredentials) -> ModelCatalogScope {
        ModelCatalogScope(
            provider: MistralVibeProtocol.name,
            accountID: "\(credentials.organizationID):\(credentials.workspaceID)",
            endpoint: URL.constant("\(MistralVibeProtocol.apiBaseURL)/models")
        )
    }
}
