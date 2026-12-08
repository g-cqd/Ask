internal import AemiJSON
public import Foundation

/// The Codex CLI version sent in ChatGPT Codex headers and catalog queries, refreshed at most hourly from the public
/// npm package metadata and cached beside the credentials; falls back to ``known`` on any error or slow response.
public struct CodexVersions: Sendable {
    /// The newest Codex CLI version verified at build time (2026-12-08).
    public static let known = "0.174.0"

    /// The public npm registry manifest naming the latest `@openai/codex` release.
    static let service = URL.constant("https://registry.npmjs.org/@openai/codex/latest")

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
    public static func beside(_ file: CredentialFile, transport: any HTTPTransport) -> CodexVersions {
        CodexVersions(
            cache: file.url.deletingLastPathComponent().appending(path: "codex-cli-version.json"),
            transport: transport
        )
    }

    /// The `User-Agent` header for Codex requests naming `version`.
    public static func userAgent(version: String) -> String {
        #if arch(arm64)
            let arch = "arm64"
        #else
            let arch = "amd64"
        #endif
        return "\(CodexOAuth.originator)/\(version) (Mac OS; \(arch))"
    }

    /// The versioned catalog URL for `version`.
    public static func catalogURL(version: String) -> URL {
        URL.constant("https://chatgpt.com/backend-api/codex/models?client_version=\(version)")
    }

    /// The version to send at `now`: cached while fresh, else newly read, else last known or ``known``.
    public func current(now: Double) async -> String { await remote.current(now: now, fallback: Self.known) }

    /// Extracts a plain `"version"` string from an npm package JSON body.
    static func parseVersion(in body: [UInt8]) -> String? {
        guard let version = (try? AemiJSON.parse(body))?.root["version"].string, version.isPlainVersion else {
            return nil
        }
        return version
    }
}
