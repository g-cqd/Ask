package import AskAI
internal import Foundation

/// Binds native discovery to the same endpoint and credential owner as Messages. This factory itself performs no reads.
package enum AnthropicModelDiscovery {
    package static func catalog(
        environment: [String: String],
        connection: ConnectionRecord? = nil
    ) -> AnthropicModelCatalog {
        let file = NamedConnections.file(for: connection, environment: environment)
        let transport = AemiHTTPTransport.shared
        let owner = AnthropicAuthorization(file: file, connection: connection, transport: transport)
        let endpoint = AnthropicClient.endpoint(environment: connection == nil ? environment : [:])
            .deletingLastPathComponent().appending(path: "models")
        return AnthropicModelCatalog(
            endpoint: endpoint,
            cache: ModelCatalogFile(url: file.url.deletingLastPathComponent().appending(path: "models-anthropic.json")),
            transport: transport,
            connectionID: connection?.id,
            versions: ClaudeVersions.beside(file, transport: transport),
            authorize: { now in try await owner.auth(environment: environment, now: now) },
            cachedAuthorization: { now in try owner.cached(environment: environment, now: now) }
        )
    }
}
