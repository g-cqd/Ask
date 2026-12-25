/// Persisted trust grant and per-extension settings values stored at `~/.config/ask/extensions/grants.json` (`0600`).
public struct AskExtensionGrant: Codable, Equatable, Sendable {
    public var id: String
    /// SHA-256 hex digest of the extension executable at approval time (fail-closed if modified on disk).
    public var pinnedExecutableSHA256: String
    public var enabled: Bool
    public var grantedScopes: Set<AskExtensionScope>
    /// User-edited setting values keyed by `AskExtensionManifest.SettingField.key`.
    public var settings: [String: String]

    public init(
        id: String,
        pinnedExecutableSHA256: String,
        enabled: Bool,
        grantedScopes: Set<AskExtensionScope>,
        settings: [String: String] = [:]
    ) {
        self.id = id
        self.pinnedExecutableSHA256 = pinnedExecutableSHA256
        self.enabled = enabled
        self.grantedScopes = grantedScopes.union(AskExtensionScope.baselineSet)
        self.settings = settings
    }
}
