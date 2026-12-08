internal import AemiJSON
public import Foundation

/// The Mistral Vibe CLI version sent in Mistral headers, refreshed at most hourly from the public Homebrew formula
/// manifest and cached beside the credentials; falls back to ``known`` on any error or slow response.
public struct VibeVersions: Sendable {
    /// The newest Mistral Vibe version verified at build time (2026-12-08).
    public static let known = "3.1.2"

    /// The public Homebrew formula manifest naming the latest stable `mistral-vibe` release (~5 KB).
    static let service = URL.constant("https://formulae.brew.sh/api/formula/mistral-vibe.json")

    private let remote: RemoteVersion

    /// A version kept at `cache`, checked through `transport` within `timeout` seconds.
    public init(cache: URL, transport: any HTTPTransport, timeout: Double = 2) {
        remote = RemoteVersion(
            cache: cache,
            service: Self.service,
            transport: transport,
            limit: 65_536,
            timeout: timeout,
            headers: [("accept", "application/json"), ("accept-encoding", "gzip")],
            extract: Self.parseVersion
        )
    }

    /// The version cache beside `file`'s credentials.
    public static func beside(_ file: CredentialFile, transport: any HTTPTransport) -> VibeVersions {
        VibeVersions(
            cache: file.url.deletingLastPathComponent().appending(path: "vibe-cli-version.json"),
            transport: transport
        )
    }

    /// The `User-Agent` header for Mistral API requests naming `version`.
    public static func clientUserAgent(version: String) -> String {
        "mistral-client-python/Mistral-Vibe/\(version)"
    }

    /// The version to send at `now`: cached while fresh, else newly read, else last known or ``known``.
    public func current(now: Double) async -> String { await remote.current(now: now, fallback: Self.known) }

    /// Extracts a plain `versions.stable` string from a Homebrew formula JSON body.
    static func parseVersion(in body: [UInt8]) -> String? {
        guard let version = (try? AemiJSON.parse(body))?.root["versions"]["stable"].string, version.isPlainVersion
        else {
            return nil
        }
        return version
    }
}
