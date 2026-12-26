internal import AskAI
internal import AskAgentCore
internal import AskApple
internal import Foundation

// Each provider's window and reply limits for the model just resolved; apart from ModelDiscovery.swift to keep
// each file under the 250-line ceiling and the type body under 200 lines.
extension ModelDiscovery {
    static func withAppleLimits(_ initial: ResolvedModel, notices: [String]) -> (
        model: ResolvedModel, notices: [String]
    ) {
        var chosen = initial
        chosen.contextWindow = AppleModel.fallbackContextWindow
        chosen.maxOutputTokens = AppleModel.maximumOutputTokens
        return (chosen, notices)
    }

    /// The named connection `selected` names, if it names one: the built-in providers never do, and anything else is looked up in the registry.
    static func registered(_ selected: String, environment: [String: String]) throws -> (
        ConnectionRecord?, [String]
    ) {
        let builtIn = ProviderSettings.reservedNames
        guard !builtIn.contains(selected) else { return (nil, []) }
        let listing = try NamedConnections.registry(environment: environment).list()
        return (listing.records.first { $0.name == selected.lowercased() }, listing.notices)
    }

    /// An explicit Codex model can use the account's cached limits without discovering or changing its choice.
    static func withCodexLimits(
        _ initial: ResolvedModel,
        environment: [String: String],
        resolve: ([CatalogModel]) throws -> ResolvedModel,
        notices: [String]
    ) -> (model: ResolvedModel, notices: [String]) {
        do {
            guard
                let cached = try codex(environment: environment, connection: initial.connection)
                    .cached(now: Date().timeIntervalSince1970, allowStale: true)
            else {
                return (initial, notices + announcement(initial))
            }
            let chosen = try resolve(cached.models)
            return (chosen, notices + cached.notices + announcement(chosen))
        } catch { return (initial, notices + ["Model catalog not used for the explicit model: \(error)"]) }
    }

    /// The run's model with the limits its provider's cached list states, when there is a fresh one: `listed` reads the run's own
    /// entry of an OpenAI-compatible provider's or Antigravity's list. Never a network: the list is fetched by `ask models NAME`, and a
    /// run that has none simply knows no window until the provider's refusal says one. Only the run's own model is decoded: the list
    /// can hold hundreds, and decoding them all cost 2 ms of the start (diary 57).
    static func withListedLimits(
        _ initial: ResolvedModel,
        resolve: ([CatalogModel]) throws -> ResolvedModel,
        notices: [String],
        listed lookup: () throws -> CatalogModel?
    ) throws -> (model: ResolvedModel, notices: [String]) {
        let listed: CatalogModel?
        do { listed = try lookup() } catch {
            return (initial, notices + ["Model list not used: \(error)"] + announcement(initial))
        }
        guard let listed else { return (initial, notices + announcement(initial)) }
        let chosen = try resolve([listed])
        return (chosen, notices + announcement(chosen))
    }

    /// The Claude model with the window and reply limit the cached `v1/models` list states, when there is a fresh one for the current
    /// sign-in. Never a network and no refresh: one small file, and only this model's entry decoded. Without it the status line showed
    /// `?` and the context budget had no window unless a thinking level was set (roadmap 0147).
    static func withAnthropicLimits(
        _ initial: ResolvedModel,
        environment: [String: String],
        notices: [String]
    ) -> (model: ResolvedModel, notices: [String]) {
        let listed: CatalogModel?
        do {
            listed = try AnthropicModelDiscovery.catalog(environment: environment, connection: initial.connection)
                .cachedModel(initial.model, now: Date().timeIntervalSince1970, allowStale: true)
        } catch { return (initial, notices + ["Model list not used: \(error)"] + announcement(initial)) }
        let chosen = ThinkingDiscovery.withNativeLimits(initial, descriptor: listed)
        return (chosen, notices + announcement(chosen))
    }

    /// Says which server model an alias stood for, so a run never hides what it sent.
    static func announcement(_ resolved: ResolvedModel) -> [String] {
        guard let alias = resolved.alias, let connection = resolved.connection else { return [] }
        return [detail("Using \(connection.name)/\(alias), which is \(resolved.model).")]
    }

    /// The closure that resolves the selection against a catalog, reading stored keys only when it needs them.
    static func resolver(
        _ providers: ProviderSettings,
        provider: String?,
        model: String?,
        environment: [String: String],
        connection: ConnectionRecord?,
        aliases: ModelAliases
    ) -> ([CatalogModel]) throws -> ResolvedModel {
        { catalog in
            try providers.resolve(
                provider: provider,
                model: model,
                environment: environment,
                catalog: catalog,
                connection: connection,
                aliases: aliases,
                storedKeys: { () throws(CredentialFileError) in
                    try CredentialFile.standard(environment: environment).loadKeys().mapValues(\.key)
                }
            )
        }
    }

    /// The resolved model with the limits its provider states.
    static func withProviderLimits(
        _ initial: ResolvedModel,
        environment: [String: String],
        resolve: ([CatalogModel]) throws -> ResolvedModel,
        notices: [String]
    ) throws -> (model: ResolvedModel, notices: [String]) {
        switch initial.provider {
            case .anthropic: withAnthropicLimits(initial, environment: environment, notices: notices)
            case .apple: withAppleLimits(initial, notices: notices)
            case .basalt: (initial, notices)
            case .agy:
                try withListedLimits(initial, resolve: resolve, notices: notices) {
                    let catalog = agy(environment: environment, connection: initial.connection)
                    let now = Date().timeIntervalSince1970
                    if let direct = try catalog.cachedModel(initial.model, now: now, allowStale: true) {
                        return direct
                    }
                    let base = AgyRequestEncoder.familyBase(of: initial.model)
                    guard base != initial.model,
                        let family = try catalog.cachedModel(base, now: now, allowStale: true)
                    else { return nil }
                    return CatalogModel(
                        id: initial.model,
                        contextWindow: family.contextWindow,
                        maxOutputTokens: family.maxOutputTokens
                    )
                }
            case .codex: withCodexLimits(initial, environment: environment, resolve: resolve, notices: notices)
            default:
                try withListedLimits(initial, resolve: resolve, notices: notices) {
                    try ProviderModelDiscovery.catalog(for: initial, environment: environment)?
                        .cachedModel(initial.model, now: Date().timeIntervalSince1970, allowStale: true)
                }
        }
    }
}
