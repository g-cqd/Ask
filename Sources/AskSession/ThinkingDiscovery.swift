internal import AskAI
internal import AskAgentCore
internal import Foundation

/// Resolve capabilities only when an explicit nondefault policy needs them. Provider control selection is in AskAI;
/// this adapter supplies the selected connection's metadata and says what is known, not what inference will accept.
/// Loading never uses the network: a native Claude model or an Antigravity model with no cached descriptor is looked up just before
/// its first request (``lookup(_:model:environment:maximumTokens:)``), because a startup round trip would delay the first frame.
enum ThinkingDiscovery {
    struct Result {
        var model: ResolvedModel
        var control: ThinkingControl?
        var status: String
        var notices: [String]
        /// The control still has to be looked up before the first request.
        var pending = false
    }

    static func resolve(_ level: ThinkingLevel, model: ResolvedModel, environment: [String: String]) throws -> Result {
        if level == .providerDefault {
            // A Claude model that always thinks is sent its default as adaptive thinking, so its summary can be asked for. Startup reads
            // the cache only; when it cannot be used (absent, a day old, or written under a subscription token since refreshed), the
            // model is looked up before the first request, as for a chosen level, or its thinking would stream empty (roadmap 0167).
            if model.provider == .agy { return try agyDefault(model, environment: environment) }
            guard model.provider == .anthropic else {
                return Result(model: model, control: nil, status: "provider defaults; no control sent", notices: [])
            }
            guard let descriptor = cachedMetadata(model, environment: environment).0 else {
                return Result(
                    model: model,
                    control: nil,
                    status: "provider default; looked up before the first request",
                    notices: [],
                    pending: true
                )
            }
            let control = ThinkingControl.providerDefault(descriptor: descriptor)
            return Result(
                model: model,
                control: control,
                status: control == nil
                    ? "provider defaults; no control sent" : "provider default (adaptive), its thinking shown",
                notices: []
            )
        }
        let (descriptor, notices) = cachedMetadata(model, environment: environment)
        if model.provider == .anthropic || model.provider == .agy, descriptor == nil {
            return Result(
                model: model,
                control: nil,
                status: "will be looked up before the first request",
                notices: notices,
                pending: true
            )
        }
        let chosen = withNativeLimits(model, descriptor: descriptor)
        let maximum = ContextBudget(
            contextWindow: chosen.contextWindow,
            maxOutputTokens: chosen.maxOutputTokens,
            requestedCompactAt: nil
        )
        .maximumTokens
        let control = try ThinkingControl.select(level, model: chosen, descriptor: descriptor, maximumTokens: maximum)
        let known = model.provider == .anthropic || descriptor?.reasoningLevels.isEmpty == false
        let policy = control.map(String.init(describing:)) ?? "no control needed"
        let status =
            known ? "catalog-selected: \(policy); server may still refuse" : "requested: \(policy); support unverified"
        return Result(model: chosen, control: control, status: status, notices: notices)
    }

    /// An Antigravity family with no level chosen is sent as its default variant, from the cached list; without one it is looked up
    /// before the first request, since its own name is no id the server takes.
    private static func agyDefault(_ model: ResolvedModel, environment: [String: String]) throws -> Result {
        guard let descriptor = cachedMetadata(model, environment: environment).0 else {
            return Result(
                model: model,
                control: nil,
                status: "provider default; looked up before the first request",
                notices: [],
                pending: true
            )
        }
        let control = try ThinkingControl.select(
            .providerDefault,
            model: model,
            descriptor: descriptor,
            maximumTokens: 0
        )
        return Result(
            model: model,
            control: control,
            status: control.map { "provider default: \($0)" } ?? "provider defaults; no control sent",
            notices: []
        )
    }

    /// The control for a native model with no cached descriptor: asks Anthropic for the list, which also fills the cache.
    /// - Parameters:
    ///   - level: the user's requested level.
    ///   - model: the selected native model and connection.
    ///   - environment: where credentials and the endpoint are read.
    ///   - maximumTokens: the request's output ceiling, which a legacy token budget must leave room within.
    /// - Returns: the control, or nil when the model needs none.
    /// - Throws: a catalog or authorization error, or a ``ThinkingError`` when the model lacks the level.
    static func lookup(
        _ level: ThinkingLevel,
        model: ResolvedModel,
        environment: [String: String],
        maximumTokens: Int
    ) async throws -> ThinkingControl? {
        // An Antigravity family: the account's list, downloaded now and cached for the next run, names its variants; a list that cannot
        // be had sends the family's own name, whose refusal then says so.
        if model.provider == .agy {
            let listing = try? await ModelDiscovery.agy(environment: environment, connection: model.connection)
                .refreshed(now: Date().timeIntervalSince1970)
            let descriptor = listing?.snapshot.models.first { $0.id == model.model }
            guard level != .providerDefault else {
                return try? ThinkingControl.select(
                    level,
                    model: model,
                    descriptor: descriptor,
                    maximumTokens: maximumTokens
                )
            }
            return try ThinkingControl.select(level, model: model, descriptor: descriptor, maximumTokens: maximumTokens)
        }
        let catalog = AnthropicModelDiscovery.catalog(environment: environment, connection: model.connection)
        // The provider's default asked for nothing: a list that cannot be had leaves it as it was, rather than failing the request.
        guard level != .providerDefault else {
            let snapshot = try? await catalog.models(now: Date().timeIntervalSince1970)
            return ThinkingControl.providerDefault(descriptor: snapshot?.models.first { $0.id == model.model })
        }
        let snapshot = try await catalog.models(now: Date().timeIntervalSince1970)
        return try ThinkingControl.select(
            level,
            model: model,
            descriptor: snapshot.models.first { $0.id == model.model },
            maximumTokens: maximumTokens
        )
    }

    /// The model's catalog entry: the cached one, else one downloaded now. For a list the person is looking at, which may wait; a run's start
    /// never does (``resolve(_:model:environment:)`` reads the cache only).
    static func descriptor(for model: ResolvedModel, environment: [String: String]) async -> CatalogModel? {
        if let cached = cachedMetadata(model, environment: environment).0 { return cached }
        let now = Date().timeIntervalSince1970
        let snapshot: CatalogSnapshot?
        switch model.provider {
            case .anthropic:
                snapshot =
                    try? await AnthropicModelDiscovery.catalog(environment: environment, connection: model.connection)
                    .models(now: now)
            case .codex:
                snapshot = try? await ModelDiscovery.codex(environment: environment, connection: model.connection)
                    .models(now: now)
            case .openAIResponses:
                snapshot = try? await ProviderModelDiscovery.catalog(for: model, environment: environment)?
                    .models(now: now)
            case .copilot:
                snapshot =
                    (try? await ModelDiscovery.copilot(environment: environment, connection: model.connection)
                    .models(now: now))
                    .map { CatalogSnapshot(models: $0) }
            case .agy:
                snapshot = try? await ModelDiscovery.agy(environment: environment, connection: model.connection)
                    .refreshed(now: now).snapshot
            case .openAICompatible, .apple:
                snapshot = nil
        }
        return snapshot?.models.first { $0.id == model.model }
    }

    private static func cachedMetadata(_ model: ResolvedModel, environment: [String: String]) -> (
        CatalogModel?, [String]
    ) {
        let now = Date().timeIntervalSince1970
        do {
            switch model.provider {
                case .anthropic:
                    return (
                        try AnthropicModelDiscovery.catalog(environment: environment, connection: model.connection)
                            .cachedModel(model.model, now: now), []
                    )
                case .codex:
                    let snapshot = try ModelDiscovery.codex(environment: environment, connection: model.connection)
                        .cached(now: now)
                    return (snapshot?.models.first { $0.id == model.model }, [])
                case .openAIResponses:
                    return (
                        try ProviderModelDiscovery.catalog(for: model, environment: environment)?
                            .cachedModel(model.model, now: now), []
                    )
                case .copilot:
                    return (
                        try ModelDiscovery.copilot(environment: environment, connection: model.connection)
                            .cached(now: now)?
                            .first { $0.id == model.model }, []
                    )
                case .agy:
                    return (try cachedAgyModel(model, environment: environment, now: now), [])
                case .openAICompatible, .apple: return (nil, [])
            }
        } catch { return (nil, ["Thinking catalog not used: \(error)"]) }
    }

    /// A Claude model with the limits `descriptor` states. Retain the user's alias limits field by field; thinking-always-on
    /// models share `max_tokens` between thinking and visible output, so honor the model's full catalog limit (bounded by the
    /// context window in ``ContextBudget``) instead of clamping to 16 KiB.
    static func withNativeLimits(_ model: ResolvedModel, descriptor: CatalogModel?) -> ResolvedModel {
        guard model.provider == .anthropic, let descriptor else { return model }
        var chosen = model
        chosen.contextWindow = model.contextWindow ?? descriptor.contextWindow
        chosen.maxOutputTokens = model.maxOutputTokens ?? descriptor.maxOutputTokens
        return chosen
    }
}

extension ThinkingDiscovery {
    /// An Antigravity model's cached descriptor; a variant (`<family>-<effort>`) with no levels of its own takes its family's, with its
    /// own effort as the default.
    fileprivate static func cachedAgyModel(
        _ model: ResolvedModel,
        environment: [String: String],
        now: TimeInterval
    ) throws -> CatalogModel? {
        let catalog = ModelDiscovery.agy(environment: environment, connection: model.connection)
        let direct = try catalog.cachedModel(model.model, now: now)
        if let direct, !direct.reasoningLevels.isEmpty { return direct }
        let base = AgyRequestEncoder.familyBase(of: model.model)
        guard base != model.model, let family = try catalog.cachedModel(base, now: now), !family.reasoningLevels.isEmpty
        else { return direct }
        let suffix = String(model.model.dropFirst(base.count + 1))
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
