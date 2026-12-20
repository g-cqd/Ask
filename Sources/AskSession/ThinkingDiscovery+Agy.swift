internal import AskAI
internal import Foundation

extension ThinkingDiscovery {
    /// An Antigravity model's cached descriptor; a variant (`<family>-<effort>` or `<family>-tiered-<effort>`) with no
    /// levels of its own takes its family's, with its own effort as the default.
    static func cachedAgyModel(
        _ model: ResolvedModel,
        environment: [String: String],
        now: TimeInterval
    ) throws -> CatalogModel? {
        let catalog = ModelDiscovery.agy(environment: environment, connection: model.connection)
        let direct = try catalog.cachedModel(model.model, now: now)
        if let direct, !direct.reasoningLevels.isEmpty { return direct }
        var base = AgyRequestEncoder.familyBase(of: model.model)
        guard base != model.model else { return direct }
        let suffix = String(model.model.dropFirst(base.count + 1))
        if base.hasSuffix("-tiered") { base = String(base.dropLast("-tiered".count)) }
        guard let family = try catalog.cachedModel(base, now: now), !family.reasoningLevels.isEmpty else {
            return direct
        }
        return CatalogModel(
            id: model.model,
            contextWindow: direct?.contextWindow ?? family.contextWindow,
            maxOutputTokens: direct?.maxOutputTokens ?? family.maxOutputTokens,
            reasoningLevels: family.reasoningLevels,
            defaultReasoningLevel: family.reasoningLevels.contains(suffix) ? suffix : family.defaultReasoningLevel,
            supportsThinking: true,
            thinkingModes: family.thinkingModes.isEmpty ? [.adaptive] : family.thinkingModes,
            api: direct?.api,
            acceptsImages: direct?.acceptsImages,
            imageLimits: direct?.imageLimits,
            unsuitable: direct?.unsuitable
        )
    }
}
