internal import AemiJSON
internal import Foundation
internal import Synchronization

/// Network client for Mistral Vibe OIDC discovery, code exchange, refresh, and workspace tenant lookup.
public struct MistralVibeAuthClient: Sendable {
    public struct Tenant: Sendable, Equatable {
        public let organizationID: String
        public let workspaceID: String
    }

    private struct DiscoveryPayload: Decodable {
        let issuer: String
        let authorization_endpoint: String
        let token_endpoint: String
    }

    private struct TokenPayload: Decodable {
        let id_token: String?
        let access_token: String?
        let refresh_token: String?
        let token_type: String?
        let expires_in: Double?
    }

    private struct WorkspacesPayload: Decodable {
        struct Entry: Decodable {
            let id: String?
            let organization_id: String?
        }
        let workspaces: [Entry]?
    }

    private final class EndpointCache: Sendable {
        let endpoints = Mutex<MistralVibeOAuth.Endpoints?>(nil)
    }

    private let transport: any HTTPTransport
    private let cache = EndpointCache()
    private static let bodyLimit = 64 << 10
    private static let workspacePageSize = 100
    private static let maxWorkspacePages = 10

    public init(transport: any HTTPTransport) { self.transport = transport }

    /// Discovers and validates the issuer's authorization and token endpoints (cached per client instance).
    public func discoverEndpoints() async throws(SignInError) -> MistralVibeOAuth.Endpoints {
        if let cached = cache.endpoints.withLock({ $0 }) { return cached }
        let request = HTTPRequest(
            url: URL.constant(MistralVibeProtocol.discoveryURL),
            method: "GET",
            headers: [("accept", "application/json"), ("accept-encoding", "gzip")],
            body: [],
            allowsRedirects: false
        )
        let payload = try await send(request, decoding: DiscoveryPayload.self, field: "OIDC discovery")
        guard payload.issuer == MistralVibeProtocol.issuer,
            let authURL = MistralVibeOAuth.validatedIssuerURL(payload.authorization_endpoint),
            let tokenURL = MistralVibeOAuth.validatedIssuerURL(payload.token_endpoint)
        else { throw .invalidResponse("OIDC discovery endpoints") }
        let resolved = MistralVibeOAuth.Endpoints(authorizationEndpoint: authURL, tokenEndpoint: tokenURL)
        cache.endpoints.withLock { $0 = resolved }
        return resolved
    }

    /// Exchanges an authorization code + PKCE verifier, validates the ID token, and discovers the workspace tenant.
    public func exchange(
        endpoints: MistralVibeOAuth.Endpoints,
        code: String,
        verifier: String,
        nonce: String,
        now: Double,
        wantedWorkspaceID: String? = nil
    ) async throws(SignInError) -> MistralVibeCredentials {
        let body = FormEncoding.query([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", MistralVibeProtocol.redirectURI),
            ("client_id", MistralVibeProtocol.clientID),
            ("code_verifier", verifier)
        ])
        let token = try await postToken(endpoints.tokenEndpoint, formBody: body)
        guard let idToken = token.id_token, TokenSanity.isToken(idToken),
            let refresh = token.refresh_token, TokenSanity.isToken(refresh)
        else { throw .invalidResponse("Mistral Vibe token response") }
        let verified = try MistralVibeOAuth.validateIDToken(idToken, expectedNonce: nonce, now: now)
        let tenant = try await discoverWorkspace(idToken: idToken, wantedWorkspaceID: wantedWorkspaceID)
        return MistralVibeCredentials(
            accessToken: idToken,
            refreshToken: refresh,
            expiresAt: verified.expiresAt,
            organizationID: tenant.organizationID,
            workspaceID: tenant.workspaceID,
            subject: verified.subject,
            accountEmail: verified.email
        )
    }

    /// Refreshes a stored Mistral Vibe OIDC session, adopting a rotated refresh token when returned.
    public func refresh(
        _ credentials: MistralVibeCredentials,
        now: Double
    ) async throws(SignInError) -> MistralVibeCredentials {
        let valid = try credentials.validated()
        let endpoints = try await discoverEndpoints()
        let body = FormEncoding.query([
            ("grant_type", "refresh_token"),
            ("refresh_token", valid.refreshToken),
            ("client_id", MistralVibeProtocol.clientID)
        ])
        let token = try await postToken(endpoints.tokenEndpoint, formBody: body)
        guard let idToken = token.id_token, TokenSanity.isToken(idToken) else {
            throw .invalidResponse("Mistral Vibe refresh response")
        }
        let nextRefresh: String
        if let rotated = token.refresh_token {
            guard TokenSanity.isToken(rotated) else { throw .invalidResponse("Mistral Vibe refresh token") }
            nextRefresh = rotated
        } else {
            nextRefresh = valid.refreshToken
        }
        let verified = try MistralVibeOAuth.validateIDToken(idToken, expectedNonce: nil, now: now)
        return MistralVibeCredentials(
            accessToken: idToken,
            refreshToken: nextRefresh,
            expiresAt: verified.expiresAt,
            organizationID: valid.organizationID,
            workspaceID: valid.workspaceID,
            subject: verified.subject,
            accountEmail: verified.email ?? valid.accountEmail
        )
    }

    /// Discovers the organization and workspace the ID token acts in.
    public func discoverWorkspace(
        idToken: String,
        wantedWorkspaceID: String? = nil
    ) async throws(SignInError) -> Tenant {
        if let wantedWorkspaceID, !MistralVibeProtocol.isValidTenantID(wantedWorkspaceID) {
            throw .invalidResponse("VIBE_CLI_OIDC_WORKSPACE_ID")
        }
        for page in 0 ..< Self.maxWorkspacePages {
            let offset = page * Self.workspacePageSize
            guard
                let url = URL(
                    string: "\(MistralVibeProtocol.workspacesURL)?limit=\(Self.workspacePageSize)&offset=\(offset)"
                )
            else { throw .invalidResponse("workspaces URL") }
            let request = HTTPRequest(
                url: url,
                method: "GET",
                headers: [
                    ("authorization", "Bearer \(idToken)"),
                    ("accept", "application/json"),
                    ("accept-encoding", "gzip")
                ],
                body: [],
                allowsRedirects: false
            )
            let payload = try await send(request, decoding: WorkspacesPayload.self, field: "workspaces")
            guard let list = payload.workspaces else { throw .invalidResponse("workspaces") }
            for entry in list {
                guard let id = entry.id, let org = entry.organization_id,
                    MistralVibeProtocol.isValidTenantID(id),
                    MistralVibeProtocol.isValidTenantID(org)
                else { continue }
                if wantedWorkspaceID == nil || id == wantedWorkspaceID {
                    return Tenant(organizationID: org, workspaceID: id)
                }
            }
            if list.count < Self.workspacePageSize { break }
        }
        throw .invalidResponse("no accessible Mistral workspace found")
    }

    private func postToken(_ url: URL, formBody: String) async throws(SignInError) -> TokenPayload {
        let request = HTTPRequest(
            url: url,
            method: "POST",
            headers: [
                ("content-type", "application/x-www-form-urlencoded"),
                ("accept", "application/json"),
                ("accept-encoding", "gzip")
            ],
            body: Array(formBody.utf8),
            allowsRedirects: false
        )
        let token = try await send(request, decoding: TokenPayload.self, field: "OIDC token")
        if let type = token.token_type, type.lowercased() != "bearer" {
            throw .invalidResponse("OIDC token_type")
        }
        guard let access = token.access_token, TokenSanity.isToken(access),
            let expiresIn = token.expires_in, expiresIn.isFinite, expiresIn > 0
        else { throw .invalidResponse("OIDC token") }
        return token
    }

    private func send<T: Decodable>(_ request: HTTPRequest, decoding type: T.Type, field: String)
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
            throw .transport("Mistral Vibe network request failed")
        }
    }
}
