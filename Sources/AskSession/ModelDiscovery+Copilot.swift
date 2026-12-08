package import AskAI
internal import Foundation

extension ModelDiscovery {
    static func resolveCopilot(
        _ providers: ProviderSettings,
        model: String?,
        environment: [String: String],
        allowNetwork: Bool,
        notices: [String],
        connection: ConnectionRecord? = nil,
        aliases: ModelAliases = .empty
    ) async throws -> (model: ResolvedModel, notices: [String]) {
        let catalog = copilot(environment: environment, connection: connection)
        let now = Date().timeIntervalSince1970
        let models =
            allowNetwork && model == nil ? try await catalog.models(now: now) : (try catalog.cached(now: now) ?? [])
        return (
            try providers.resolve(
                provider: connection?.name ?? CopilotProtocol.name,
                model: model,
                environment: environment,
                catalog: models,
                connection: connection,
                aliases: aliases
            ), notices
        )
    }

    package static func copilot(
        environment: [String: String],
        connection: ConnectionRecord? = nil
    ) -> CopilotCatalog {
        CopilotCatalog(
            file: NamedConnections.file(for: connection, environment: environment),
            transport: AemiHTTPTransport.shared,
            connection: connection
        )
    }
}
