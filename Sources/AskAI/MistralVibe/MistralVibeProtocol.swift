/// Protocol constants for Mistral Vibe's OIDC subscription connection (`mistral-vibe`), aligned with
/// `mistral-vibe 3.2.1` (`vibe/setup/auth/_oidc_config.py`, `_oidc_client.py`, `_oidc_tenant.py`).
public enum MistralVibeProtocol {
    /// The provider / sign-in identifier.
    public static let name = "mistral-vibe"
    /// OIDC issuer origin.
    public static let issuer = "https://auth.mistral.ai"
    /// Discovery manifest address.
    public static let discoveryURL = "\(issuer)/.well-known/openid-configuration"
    /// Vibe CLI's public OIDC client registration (PKCE, no client secret).
    public static let clientID = "829da7e7-628f-4795-829a-8cca609c76d4"
    /// Target API audience and default inference base URL.
    public static let audience = "https://api.mistral.ai"
    /// Inference API base URL (chat completions + model catalog).
    public static let apiBaseURL = "https://api.mistral.ai/v1"
    /// Workspace discovery endpoint.
    public static let workspacesURL = "https://api.mistral.ai/v1/users/me/workspaces"
    /// Loopback redirect address Vibe CLI registers.
    public static let callbackPort: UInt16 = 8766
    public static let callbackPath = "/callback"
    public static let redirectURI = "http://127.0.0.1:\(callbackPort)\(callbackPath)"
    /// Scopes requested for refreshable Vibe CLI sessions.
    public static let scope = "openid offline_access email profile"

    /// Strict tenant identifier allowlist so untrusted responses can never inject header characters.
    public static func isValidTenantID(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 128 else { return false }
        return value.utf8.allSatisfy { b in
            (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 46 || b == 95
        }
    }
}
