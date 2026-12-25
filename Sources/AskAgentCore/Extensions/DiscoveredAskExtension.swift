public import Foundation

/// Discovered extension on disk paired with its validated manifest, canonical executable URL, and live SHA-256.
public struct DiscoveredAskExtension: Equatable, Sendable {
    public var manifest: AskExtensionManifest
    public var directoryURL: URL
    public var executableURL: URL
    public var executableSHA256: String

    public var id: String { manifest.id }

    public init(
        manifest: AskExtensionManifest,
        directoryURL: URL,
        executableURL: URL,
        executableSHA256: String
    ) {
        self.manifest = manifest
        self.directoryURL = directoryURL
        self.executableURL = executableURL
        self.executableSHA256 = executableSHA256
    }
}
