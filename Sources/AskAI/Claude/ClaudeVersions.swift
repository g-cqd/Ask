public import Foundation

/// The Claude Code CLI version sent in Anthropic headers, refreshed at most hourly from the public release feed and
/// cached beside the credentials; falls back to ``known`` on any error or slow response.
// @dl:accept -- each provider version keeper exposes its own public type, endpoint, parser, and cache filename
public struct ClaudeVersions: Sendable {
    /// The newest Claude Code version verified at build time (2026-12-08).
    public static let known = "2.1.339"

    /// The public plain-text release feed naming the latest Claude Code version.
    static let service = URL.constant(
        "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest"
    )

    private let remote: RemoteVersion

    /// A version kept at `cache`, checked through `transport` within `timeout` seconds.
    public init(cache: URL, transport: any HTTPTransport, timeout: Double = 2) {
        remote = RemoteVersion(
            cache: cache,
            service: Self.service,
            transport: transport,
            limit: 128,
            timeout: timeout,
            extract: Self.parseVersion
        )
    }

    /// The version cache beside `file`'s credentials.
    // @dl:accept -- each provider version keeper names its own cache file beside credentials.json
    public static func beside(_ file: CredentialFile, transport: any HTTPTransport) -> ClaudeVersions {
        ClaudeVersions(
            cache: file.url.deletingLastPathComponent().appending(path: "claude-cli-version.json"),
            transport: transport
        )
    }

    /// The `User-Agent` header for Anthropic API requests naming `version`.
    public static func userAgent(version: String) -> String { "claude-cli/\(version) (external, cli)" }

    /// The version to send at `now`: cached while fresh, else newly read, else last known or ``known``.
    public func current(now: Double) async -> String { await remote.current(now: now, fallback: Self.known) }

    /// Extracts a plain version from the release feed's single-line plain-text body.
    static func parseVersion(in body: [UInt8]) -> String? {
        let trimmed = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isPlainVersion ? trimmed : nil
    }
}
