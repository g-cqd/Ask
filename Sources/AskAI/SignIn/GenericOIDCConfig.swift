/// Configuration for a reusable RFC 8414 OIDC / OAuth 2.0 gateway connector.
public struct GenericOIDCConfig: Codable, Sendable, Equatable {
    public enum Flow: String, Codable, Sendable, Equatable {
        case pkce
        case device
        case clientCredentials = "client-credentials"
    }

    public enum TokenField: String, Codable, Sendable, Equatable {
        case accessToken = "access_token"
        case idToken = "id_token"
    }

    public let issuer: String
    public let clientID: String
    public let clientSecret: String?
    public let scopes: String
    public let audience: String?
    public let flow: Flow
    public let callbackPort: UInt16
    public let callbackPath: String
    public let tokenField: TokenField

    public init(
        issuer: String,
        clientID: String,
        clientSecret: String? = nil,
        scopes: String = "openid offline_access",
        audience: String? = nil,
        flow: Flow = .pkce,
        callbackPort: UInt16 = 8765,
        callbackPath: String = "/callback",
        tokenField: TokenField = .accessToken
    ) {
        self.issuer = issuer
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.scopes = scopes
        self.audience = audience
        self.flow = flow
        self.callbackPort = callbackPort
        self.callbackPath = callbackPath
        self.tokenField = tokenField
    }

    public var redirectURI: String { "http://127.0.0.1:\(callbackPort)\(callbackPath)" }
}
