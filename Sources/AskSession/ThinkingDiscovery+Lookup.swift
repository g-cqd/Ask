internal import AskAI
internal import Foundation

extension ThinkingDiscovery {
    /// The control and freshly fetched catalog descriptor for a native model with no fresh cached descriptor:
    /// asks Anthropic or Antigravity for the list, filling the cache and returning the descriptor so the active
    /// loop can immediately adopt its `contextWindow`.
    static func lookupWithDescriptor(
        _ level: ThinkingLevel,
        model: ResolvedModel,
        environment: [String: String],
        maximumTokens: Int
    ) async throws -> (control: ThinkingControl?, descriptor: CatalogModel?) {
        // An Antigravity family: the account's list, downloaded now and cached for the next run, names its variants; a list that cannot
        // be had sends the family's own name, whose refusal then says so.
        if model.provider == .agy {
            let listing = try? await ModelDiscovery.agy(environment: environment, connection: model.connection)
                .refreshed(now: Date().timeIntervalSince1970)
            let base = AgyRequestEncoder.familyBase(of: model.model)
            let descriptor =
                listing?.snapshot.models.first { $0.id == model.model }
                ?? listing?.snapshot.models.first { $0.id == base }
            guard level != .providerDefault else {
                let control = try? ThinkingControl.select(
                    level,
                    model: model,
                    descriptor: descriptor,
                    maximumTokens: maximumTokens
                )
                return (control, descriptor)
            }
            let control = try ThinkingControl.select(
                level,
                model: model,
                descriptor: descriptor,
                maximumTokens: maximumTokens
            )
            return (control, descriptor)
        }
        let catalog = AnthropicModelDiscovery.catalog(environment: environment, connection: model.connection)
        // The provider's default asked for nothing: a list that cannot be had leaves it as it was, rather than failing the request.
        guard level != .providerDefault else {
            let snapshot = try? await catalog.models(now: Date().timeIntervalSince1970)
            let descriptor = snapshot?.models.first { $0.id == model.model }
            return (ThinkingControl.providerDefault(descriptor: descriptor), descriptor)
        }
        let snapshot = try await catalog.models(now: Date().timeIntervalSince1970)
        let descriptor = snapshot.models.first { $0.id == model.model }
        let control = try ThinkingControl.select(
            level,
            model: model,
            descriptor: descriptor,
            maximumTokens: maximumTokens
        )
        return (control, descriptor)
    }

    /// The control for a native model with no cached descriptor: asks Anthropic or Antigravity for the list, which also fills the cache.
    static func lookup(
        _ level: ThinkingLevel,
        model: ResolvedModel,
        environment: [String: String],
        maximumTokens: Int
    ) async throws -> ThinkingControl? {
        try await lookupWithDescriptor(
            level,
            model: model,
            environment: environment,
            maximumTokens: maximumTokens
        )
        .control
    }
}
