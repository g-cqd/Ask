internal import AemiJSON
public import Foundation

/// Pure OIDC URL building, callback parsing, and ID token payload validation for Mistral Vibe.
public enum MistralVibeOAuth {
    /// Discovered endpoints constrained to the `https://auth.mistral.ai` issuer origin.
    public struct Endpoints: Sendable, Equatable {
        public let authorizationEndpoint: URL
        public let tokenEndpoint: URL

        public init(authorizationEndpoint: URL, tokenEndpoint: URL) {
            self.authorizationEndpoint = authorizationEndpoint
            self.tokenEndpoint = tokenEndpoint
        }
    }

    /// Validated claims extracted from the OIDC ID token.
    public struct VerifiedIDToken: Sendable, Equatable {
        public let expiresAt: Double
        public let subject: String
        public let email: String?
    }

    /// Maximum proactive refresh safety margin (5 minutes).
    private static let safetyMarginSeconds: Double = 300
    /// Upper sanity bound on Unix timestamps (year 2200).
    private static let maxUnixSeconds: Double = 7_258_118_400

    /// Validates a discovered endpoint URL: HTTPS, exact issuer origin, no credentials/query/fragment, no encoded traversal.
    public static func validatedIssuerURL(_ raw: String) -> URL? {
        let lower = raw.lowercased()
        guard !lower.contains("%2e"), !lower.contains("%2f"), !lower.contains("%5c") else { return nil }
        guard let url = URL(string: raw),
            let expected = URL(string: MistralVibeProtocol.issuer),
            url.scheme?.lowercased() == "https",
            url.host?.lowercased() == expected.host?.lowercased(),
            url.port == expected.port,
            url.user == nil, url.password == nil,
            url.query == nil, url.fragment == nil
        else { return nil }
        return url
    }

    /// Builds the browser authorization URL with PKCE S256, `state`, `nonce`, and `audience`.
    public static func authorizeURL(
        endpoints: Endpoints,
        state: String,
        nonce: String,
        challenge: String
    ) -> URL? {
        var components = URLComponents(url: endpoints.authorizationEndpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: MistralVibeProtocol.clientID),
            URLQueryItem(name: "redirect_uri", value: MistralVibeProtocol.redirectURI),
            URLQueryItem(name: "scope", value: MistralVibeProtocol.scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "audience", value: MistralVibeProtocol.audience)
        ]
        return components?.url
    }

    /// Parses a pasted `http://127.0.0.1:8766/callback?code=...&state=...` redirect URL.
    /// Rejects duplicate `code`/`state` parameters, `error` params, foreign origins, or state mismatches.
    public static func authorizationCode(fromPasted text: String, expectedState: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 4096, !expectedState.isEmpty else { return nil }
        guard let url = URL(string: trimmed),
            url.scheme?.lowercased() == "http",
            url.host == "127.0.0.1",
            url.port == Int(MistralVibeProtocol.callbackPort),
            url.path == MistralVibeProtocol.callbackPath,
            url.user == nil, url.password == nil, url.fragment == nil,
            let query = url.query
        else { return nil }
        guard let items = QueryString.items(in: query) else { return nil }
        if items.contains(where: { $0.name == "error" }) { return nil }
        guard let code = QueryString.value(of: "code", in: items),
            let state = QueryString.value(of: "state", in: items),
            TokenSanity.isToken(code), state == expectedState
        else { return nil }
        return code
    }

    /// Validates ID token claims (`iss`, `aud`, optional `nonce`, future `exp`, non-empty `sub`) and applies
    /// the proactive refresh safety margin (`min(5 min, 10% remaining)`).
    public static func validateIDToken(
        _ token: String,
        expectedNonce: String?,
        now: Double
    ) throws(SignInError) -> VerifiedIDToken {
        guard let bytes = JWTPayload.bytes(of: token),
            let doc = try? AemiJSON.parse(bytes)
        else { throw .invalidResponse("OIDC ID token") }
        let root = doc.root
        guard root["iss"].string == MistralVibeProtocol.issuer else {
            throw .invalidResponse("OIDC ID token issuer")
        }
        let audienceMatches: Bool
        if let single = root["aud"].string {
            audienceMatches = single == MistralVibeProtocol.clientID
        } else if let list = root["aud"].array {
            audienceMatches = list.contains { $0.string == MistralVibeProtocol.clientID }
        } else {
            audienceMatches = false
        }
        guard audienceMatches else { throw .invalidResponse("OIDC ID token audience") }
        if let expectedNonce, root["nonce"].string != expectedNonce {
            throw .invalidResponse("OIDC ID token nonce")
        }
        guard let exp = root["exp"].double, exp.isFinite, exp > 0, exp <= maxUnixSeconds,
            now.isFinite, now >= 0, exp > now
        else { throw .invalidResponse("OIDC ID token expiry") }
        guard let sub = root["sub"].string, !sub.isEmpty, sub.utf8.count <= 256 else {
            throw .invalidResponse("OIDC ID token subject")
        }
        let remaining = exp - now
        let safeExpiresAt = exp - min(safetyMarginSeconds, remaining * 0.1)
        let email = root["email"].string
            .flatMap { value in
                value.utf8.count <= 254 && !value.utf8.contains { $0 < 32 || $0 == 127 } ? value : nil
            }
        return VerifiedIDToken(expiresAt: safeExpiresAt, subject: sub, email: email)
    }
}
