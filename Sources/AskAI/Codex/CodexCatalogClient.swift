internal import AemiJSON
public import Foundation

/// Reads the account's Codex model list, not a static catalog shared by unrelated accounts.
public struct CodexCatalogClient: Sendable {
    /// The default versioned catalog endpoint (also part of the cache's authority key).
    public static let endpoint = CodexVersions.catalogURL(version: CodexVersions.known)
    private let transport: any HTTPTransport
    private let versions: CodexVersions?

    /// A client sending through `transport`, optionally reading live versions from `versions`.
    public init(transport: any HTTPTransport, versions: CodexVersions? = nil) {
        self.transport = transport
        self.versions = versions
    }

    /// The listed text models, in the server's priority order.
    public func models(credentials: CodexCredentials, now: Double = Date().timeIntervalSince1970) async throws
        -> [CatalogModel]
    {
        let version = await versions?.current(now: now) ?? CodexVersions.known
        var request = HTTPRequest.account(
            "GET",
            CodexVersions.catalogURL(version: version),
            userAgent: CodexVersions.userAgent(version: version),
            accept: "*/*",
            acceptEncoding: "gzip"
        )
        request.headers += [
            ("version", version),
            ("authorization", "Bearer " + credentials.accessToken),
            ("chatgpt-account-id", credentials.accountID),
            ("originator", CodexOAuth.originator)
        ]
        let reply = try await transport.collecting(request, limit: 2 << 20)
        guard reply.status == 200 else { throw ModelCatalogError.refused(status: reply.status) }
        let catalog: Response
        do { catalog = try AemiJSON.JSONDecoder().decode(Response.self, from: reply.body) } catch {
            throw ModelCatalogError.invalidResponse
        }
        var seen = Set<String>()
        let models = catalog.models.enumerated()
            .sorted {
                $0.element.priority == $1.element.priority
                    ? $0.offset < $1.offset : $0.element.priority < $1.element.priority
            }
            .compactMap { entry -> CatalogModel? in
                guard let model = entry.element.model, seen.insert(model.id).inserted else { return nil }
                return model
            }
        guard models.contains(where: { $0.unsuitable == nil }) else { throw ModelCatalogError.noModels }
        return models
    }

    private struct Response: Decodable {
        let models: [CodexCatalogEntry]
    }
}
