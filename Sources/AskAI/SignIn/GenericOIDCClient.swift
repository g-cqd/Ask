internal import AemiJSON
public import Foundation

/// Reusable RFC 8414 OIDC / OAuth 2.0 connector supporting Authorization Code + PKCE (`S256`),
/// OAuth 2.0 Device Authorization Grant (RFC 8628), and Client Credentials for arbitrary corporate
/// LLM gateways (Okta, Entra ID, Keycloak, LiteLLM, Portkey, Kong AI Gateway).
public struct GenericOIDCClient: Sendable {
    public struct Endpoints: Sendable, Equatable {
        public let issuer: String
        public let authorizationEndpoint: URL?
        public let tokenEndpoint: URL
        public let deviceAuthorizationEndpoint: URL?
    }

    private struct DiscoveryDoc: Decodable {
        let issuer: String
        let authorization_endpoint: String?
        let token_endpoint: String
        let device_authorization_endpoint: String?
    }

    let transport: any HTTPTransport
    static let bodyLimit = 64 << 10
    static let safetyMarginSeconds: Double = 300

    public init(transport: any HTTPTransport) { self.transport = transport }

    /// Validates that `raw` is an `https://` URL on `issuer`'s exact origin with no userinfo/query/fragment or encoded traversal.
    public static func validatedEndpoint(_ raw: String, issuer: String) -> URL? {
        let lower = raw.lowercased()
        guard !lower.contains("%2e"), !lower.contains("%2f"), !lower.contains("%5c") else { return nil }
        guard let url = URL(string: raw),
            let expected = URL(string: issuer),
            expected.scheme?.lowercased() == "https",
            url.scheme?.lowercased() == "https",
            url.host?.lowercased() == expected.host?.lowercased(),
            url.port == expected.port,
            url.user == nil, url.password == nil,
            url.query == nil, url.fragment == nil
        else { return nil }
        return url
    }

    public func discover(issuer: String) async throws(SignInError) -> Endpoints {
        let trimmed = issuer.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let discoveryURL = URL(string: "\(trimmed)/.well-known/openid-configuration"),
            discoveryURL.scheme?.lowercased() == "https",
            discoveryURL.user == nil, discoveryURL.password == nil
        else { throw .untrustedURL("issuer") }
        let request = HTTPRequest(
            url: discoveryURL,
            method: "GET",
            headers: [("accept", "application/json"), ("accept-encoding", "gzip")],
            body: [],
            allowsRedirects: false
        )
        let doc = try await send(request, decoding: DiscoveryDoc.self, field: "OIDC discovery")
        let normalizedDocIssuer = doc.issuer.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard normalizedDocIssuer == trimmed,
            let tokenEndpoint = Self.validatedEndpoint(doc.token_endpoint, issuer: trimmed)
        else { throw .invalidResponse("OIDC discovery") }
        let authEndpoint = try doc.authorization_endpoint.map { raw throws(SignInError) -> URL in
            guard let url = Self.validatedEndpoint(raw, issuer: trimmed) else {
                throw .invalidResponse("authorization_endpoint")
            }
            return url
        }
        let deviceEndpoint = try doc.device_authorization_endpoint.map { raw throws(SignInError) -> URL in
            guard let url = Self.validatedEndpoint(raw, issuer: trimmed) else {
                throw .invalidResponse("device_authorization_endpoint")
            }
            return url
        }
        return Endpoints(
            issuer: trimmed,
            authorizationEndpoint: authEndpoint,
            tokenEndpoint: tokenEndpoint,
            deviceAuthorizationEndpoint: deviceEndpoint
        )
    }

    public func authorizeURL(
        config: GenericOIDCConfig,
        endpoints: Endpoints,
        state: String,
        nonce: String,
        challenge: String
    ) throws(SignInError) -> URL {
        guard let authEndpoint = endpoints.authorizationEndpoint,
            var components = URLComponents(url: authEndpoint, resolvingAgainstBaseURL: false)
        else { throw .invalidResponse("authorization_endpoint") }
        var items = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI),
            URLQueryItem(name: "scope", value: config.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        if let audience = config.audience, !audience.isEmpty {
            items.append(URLQueryItem(name: "audience", value: audience))
        }
        components.queryItems = items
        guard let url = components.url else { throw .invalidResponse("authorize URL") }
        return url
    }

    func send<T: Decodable>(_ request: HTTPRequest, decoding type: T.Type, field: String)
        async throws(SignInError) -> T
    {
        do {
            try Task.checkCancellation()
            let response = try await transport.collecting(request, limit: Self.bodyLimit)
            guard (200 ..< 300).contains(response.status) else {
                throw SignInError.rejected(status: response.status)
            }
            do { return try AemiJSON.JSONDecoder().decode(type, from: response.body) } catch {
                throw SignInError.invalidResponse(field)
            }
        } catch let error as SignInError { throw error } catch is CancellationError { throw .cancelled } catch {
            throw .transport("OIDC network request failed")
        }
    }
}
