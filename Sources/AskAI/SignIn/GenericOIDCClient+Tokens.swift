internal import AemiJSON
internal import Foundation

extension GenericOIDCClient {
    private struct TokenDoc: Decodable {
        let access_token: String?
        let id_token: String?
        let refresh_token: String?
        let token_type: String?
        let expires_in: Double?
    }

    public func exchangeCode(
        config: GenericOIDCConfig,
        endpoints: Endpoints,
        code: String,
        verifier: String,
        now: Double
    ) async throws(SignInError) -> GenericOIDCCredentials {
        var params = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", config.redirectURI),
            ("client_id", config.clientID),
            ("code_verifier", verifier)
        ]
        if let secret = config.clientSecret, !secret.isEmpty { params.append(("client_secret", secret)) }
        return try await tokenCall(config: config, endpoints: endpoints, params: params, priorRefresh: nil, now: now)
    }

    public func clientCredentials(
        config: GenericOIDCConfig,
        endpoints: Endpoints,
        now: Double
    ) async throws(SignInError) -> GenericOIDCCredentials {
        guard let secret = config.clientSecret, !secret.isEmpty else {
            throw .invalidResponse("client_secret required for client-credentials flow")
        }
        var params = [
            ("grant_type", "client_credentials"),
            ("client_id", config.clientID),
            ("client_secret", secret),
            ("scope", config.scopes)
        ]
        if let audience = config.audience, !audience.isEmpty { params.append(("audience", audience)) }
        return try await tokenCall(config: config, endpoints: endpoints, params: params, priorRefresh: nil, now: now)
    }

    public func refresh(
        config: GenericOIDCConfig,
        endpoints: Endpoints,
        credentials: GenericOIDCCredentials,
        now: Double
    ) async throws(SignInError) -> GenericOIDCCredentials {
        guard credentials.issuer == endpoints.issuer, credentials.clientID == config.clientID,
            let refreshToken = credentials.refreshToken, TokenSanity.isToken(refreshToken)
        else { throw .invalidResponse("refresh token mismatch") }
        var params = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", config.clientID)
        ]
        if let secret = config.clientSecret, !secret.isEmpty { params.append(("client_secret", secret)) }
        return try await tokenCall(
            config: config,
            endpoints: endpoints,
            params: params,
            priorRefresh: refreshToken,
            now: now
        )
    }

    private func tokenCall(
        config: GenericOIDCConfig,
        endpoints: Endpoints,
        params: [(String, String)],
        priorRefresh: String?,
        now: Double
    ) async throws(SignInError) -> GenericOIDCCredentials {
        let req = HTTPRequest(
            url: endpoints.tokenEndpoint,
            method: "POST",
            headers: [
                ("content-type", "application/x-www-form-urlencoded"),
                ("accept", "application/json"),
                ("accept-encoding", "gzip")
            ],
            body: Array(FormEncoding.query(params).utf8),
            allowsRedirects: false
        )
        let doc = try await send(req, decoding: TokenDoc.self, field: "OIDC token")
        if let type = doc.token_type, type.lowercased() != "bearer" {
            throw .invalidResponse("OIDC token_type")
        }
        let chosen = config.tokenField == .idToken ? doc.id_token : doc.access_token
        guard let token = chosen, TokenSanity.isToken(token),
            let expiresIn = doc.expires_in, expiresIn.isFinite, expiresIn > 0, expiresIn <= 31_536_000
        else { throw .invalidResponse("OIDC token") }
        let nextRefresh: String?
        if let rotated = doc.refresh_token {
            guard TokenSanity.isToken(rotated) else { throw .invalidResponse("OIDC refresh_token") }
            nextRefresh = rotated
        } else {
            nextRefresh = priorRefresh
        }
        let margin = min(Self.safetyMarginSeconds, expiresIn * 0.1)
        return GenericOIDCCredentials(
            issuer: endpoints.issuer,
            clientID: config.clientID,
            token: token,
            refreshToken: nextRefresh,
            expiresAt: now + expiresIn - margin
        )
    }
}
