/// What Mistral Vibe OIDC sign-in stores: the OIDC ID token used as the Bearer credential, the rotating
/// refresh token, the proactive-refresh expiry timestamp (seconds since 1970), and the validated tenant IDs.
public struct MistralVibeCredentials: Codable, Sendable, Equatable {
    /// OIDC ID token sent as `Authorization: Bearer <idToken>` on `api.mistral.ai`.
    public var accessToken: String
    /// Rotating OIDC refresh token.
    public var refreshToken: String
    /// Proactive refresh deadline in seconds since 1970 (with safety margin applied).
    public var expiresAt: Double
    /// Discovered organization ID sent in `x-external-organization-id`.
    public var organizationID: String
    /// Discovered workspace ID sent in `x-external-workspace-id`.
    public var workspaceID: String
    /// OIDC subject (`sub`) for account placement and sharing checks.
    public var subject: String
    /// Optional email claim for display only.
    public var accountEmail: String?

    public init(
        accessToken: String,
        refreshToken: String,
        expiresAt: Double,
        organizationID: String,
        workspaceID: String,
        subject: String,
        accountEmail: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.organizationID = organizationID
        self.workspaceID = workspaceID
        self.subject = subject
        self.accountEmail = accountEmail
    }

    /// Whether the ID token should be refreshed at `now` (seconds since 1970).
    public func needsRefresh(now: Double) -> Bool { expiresAt <= now }

    /// Validates all stored fields before sending any credentialed request.
    public func validated() throws(SignInError) -> MistralVibeCredentials {
        guard TokenSanity.isToken(accessToken), TokenSanity.isToken(refreshToken),
            expiresAt.isFinite, expiresAt > 0,
            MistralVibeProtocol.isValidTenantID(organizationID),
            MistralVibeProtocol.isValidTenantID(workspaceID),
            !subject.isEmpty
        else { throw .invalidResponse("Mistral Vibe credentials") }
        return self
    }
}
