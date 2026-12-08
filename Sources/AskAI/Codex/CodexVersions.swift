internal import AemiJSON
public import Foundation

/// The Codex CLI version sent in ChatGPT Codex headers and catalog queries, refreshed at most hourly from the public
/// npm package metadata and cached beside the credentials; falls back to ``known`` on any error or slow response.
public struct CodexVersions: Sendable {
    /// The newest Codex CLI version verified at build time (2026-12-08).
    public static let known = "0.174.0"

    /// The public npm registry manifest naming the latest `@openai/codex` release.
    // @dl:accept -- each provider version keeper binds its own endpoint and JSON field parser to RemoteVersion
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

    /// The versioned catalog URL for `version` (falling back to ``known`` if `version` is not a plain version string).
    public static func catalogURL(version: String) -> URL {
        let safe = version.isPlainVersion ? version : Self.known
        var components = URLComponents()
        components.scheme = "https"
        components.host = "chatgpt.com"
        components.path = "/backend-api/codex/models"
        components.queryItems = [URLQueryItem(name: "client_version", value: safe)]
        return components.url ?? URL.constant("https://chatgpt.com/backend-api/codex/models?client_version=0.174.0")
        // @dl:accept -- each provider version keeper exposes current(now:) and parseVersion over RemoteVersion
    }

    /// The version to send at `now`: cached while fresh, else newly read, else last known or ``known``.
    // @dl:accept -- each provider version keeper delegates current(now:) to RemoteVersion with its own fallback
    public func current(now: Double) async -> String { await remote.current(now: now, fallback: Self.known) }

    /// Extracts a plain `"version"` string from an npm package JSON body.
    static func parseVersion(in body: [UInt8]) -> String? {
        guard let version = (try? AemiJSON.parse(body))?.root["version"].string, version.isPlainVersion else {
            return nil
        }
        return version
    }
}
