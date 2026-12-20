/// Stored credentials minted by ``GenericOIDCClient``, isolated by `(issuer, clientID)`.
public struct GenericOIDCCredentials: Codable, Sendable, Equatable {
    public let issuer: String
    public let clientID: String
    public let token: String
    public let refreshToken: String?
    public let expiresAt: Double

    public func needsRefresh(now: Double) -> Bool { expiresAt <= now }
}
