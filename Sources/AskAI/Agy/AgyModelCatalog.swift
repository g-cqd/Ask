// @dl:disable structural-clone -- independent provider catalogs expose parallel cached/cachedModel APIs
public import Foundation

/// The Antigravity account's model list, kept in a cache bound to the project it was requested for.
///
/// A run reads the cache and never the network: the list is fetched by `ask models agy`, and a run that has none knows no window until
/// the provider's refusal says one. Reading never refreshes a token or repairs a file.
public struct AgyModelCatalog: Sendable {
    /// The endpoint the list comes from, which is also part of the cache's scope.
    public static let endpoint = URL.constant(
        "https://daily-cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels"
    )
    private let credentials: CredentialFile
    private let connection: ConnectionRecord?
    private let cache: ModelCatalogFile
    private let cloud: AgyCloudClient
    private let access: AgyAccess

    /// Discovery through `access`, with the cache in `cache` and the stored sign-in in `credentials` (in `connection`'s record when
    /// named).
    public init(
        credentials: CredentialFile,
        cache: ModelCatalogFile,
        cloud: AgyCloudClient,
        // @dl:accept -- parallel stored-property initializer across independent provider model catalogs
        access: AgyAccess,
        connection: ConnectionRecord? = nil
    ) {
        self.credentials = credentials
        self.connection = connection
        self.cache = cache
        self.cloud = cloud
        self.access = access
    }

    /// A cached list for the stored sign-in's project, without a network, a refresh or a write.
    /// - Parameters:
    ///   - now: wall time in seconds since 1970.
    ///   - allowStale: when true, accepts an expired scope-matched cache so known model limits survive 24h TTL boundaries.
    /// - Returns: nil when signed out, not yet onboarded, or without a matching cache.
    /// - Throws: a credential-file or cache error.
    public func cached(now: Double, allowStale: Bool = false) throws -> CatalogSnapshot? {
        guard let scope = try storedScope() else { return nil }
        return try cache.load(scope: scope, now: now, allowStale: allowStale).map { CatalogSnapshot(models: $0) }
    }

    /// One model of a cached list, decoding no other.
    /// - Parameters:
    ///   - id: the model's id, exactly as the server lists it.
    ///   - now: wall time in seconds since 1970.
    ///   - allowStale: when true, accepts an expired scope-matched cache so known model limits survive 24h TTL boundaries.
    /// - Returns: nil when there is no matching cache or it does not list `id`.
    /// - Throws: a credential-file or cache error.
    public func cachedModel(_ id: String, now: Double, allowStale: Bool = false) throws -> CatalogModel? {
        guard let scope = try storedScope() else { return nil }
        return try cache.model(id, scope: scope, now: now, allowStale: allowStale)
    }

    /// Downloads the list and keeps it.
    /// - Parameter now: wall time in seconds since 1970.
    /// - Returns: the models and the server's default, with a notice when the cache could not be written.
    /// - Throws: an ``AgyAccessError``, a ``ModelCatalogError`` or the transport's error; a failed download leaves the cache as it was.
    public func refreshed(now: Double) async throws -> AgyListing {
        let session = try await access.session(now: now)
        let list = try await cloud.models(accessToken: session.accessToken, project: session.projectID)
        var notices: [String] = []
        do { try cache.save(list.models, scope: scope(project: session.projectID), now: now) } catch {
            notices.append("Downloaded model catalog could not be cached: \(error)")
        }
        return AgyListing(
            snapshot: CatalogSnapshot(models: list.models, notices: notices),
            defaultModelID: list.defaultModelID
        )
    }

    private func storedScope() throws -> ModelCatalogScope? {
        guard let project = try credentials.loadAgy(connection: connection)?.projectID else { return nil }
        return scope(project: project)
    }

    private func scope(project: String) -> ModelCatalogScope {
        ModelCatalogScope(
            provider: ProviderSettings.agy,
            accountID: project,
            endpoint: Self.endpoint,
            connectionID: connection?.id
        )
    }
}
