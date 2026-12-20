/// Optional authentication descriptor for a configured provider entry in `providers.json`
/// (`"auth": { "type": "header", "header": "x-api-key" }`).
public struct ProviderAuthEntry: Decodable, Sendable, Equatable {
    public let type: String?
    public let header: String?
    public let query: String?
}
