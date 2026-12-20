package import AskAI
internal import Foundation

extension ModelDiscovery {
    struct CatalogResolveContext {
        let providers: ProviderSettings
        let model: String?
        let environment: [String: String]
        let allowNetwork: Bool
    }

    static func resolveCatalogAccount(
        selected: String,
        connection: ConnectionRecord? = nil,
        aliases: ModelAliases = .empty,
        context: CatalogResolveContext,
        notices: [String]
    ) async throws -> (model: ResolvedModel, notices: [String])? {
        if connection == nil, selected == ProviderSettings.basalt {
            return try resolveBasalt(
                context.providers,
                model: context.model,
                environment: context.environment,
                notices: notices
            )
        }
        if connection?.provider == .copilot || (connection == nil && selected == CopilotProtocol.name) {
            return try await resolveCopilot(
                context.providers,
                model: context.model,
                environment: context.environment,
                allowNetwork: context.allowNetwork,
                notices: notices,
                connection: connection,
                aliases: aliases
            )
        }
        if connection?.provider == .mistralVibe || (connection == nil && selected == MistralVibeProtocol.name) {
            return try await resolveMistralVibe(
                context.providers,
                model: context.model,
                environment: context.environment,
                allowNetwork: context.allowNetwork,
                notices: notices,
                connection: connection,
                aliases: aliases
            )
        }
        return nil
    }

    static func resolveMistralVibe(
        _ providers: ProviderSettings,
        model: String?,
        environment: [String: String],
        allowNetwork: Bool,
        notices: [String],
        connection: ConnectionRecord? = nil,
        aliases: ModelAliases = .empty
    ) async throws -> (model: ResolvedModel, notices: [String]) {
        let catalog = mistralVibe(environment: environment, connection: connection)
        let now = Date().timeIntervalSince1970
        let models =
            allowNetwork && model == nil ? try await catalog.models(now: now) : (try catalog.cached(now: now) ?? [])
        return (
            try providers.resolve(
                provider: connection?.name ?? MistralVibeProtocol.name,
                model: model,
                environment: environment,
                catalog: models,
                connection: connection,
                aliases: aliases
            ), notices
        )
    }

    package static func mistralVibe(
        environment: [String: String],
        connection: ConnectionRecord? = nil
    ) -> MistralVibeCatalog {
        MistralVibeCatalog(
            file: NamedConnections.file(for: connection, environment: environment),
            transport: AemiHTTPTransport.shared,
            connection: connection
        )
    }
}
