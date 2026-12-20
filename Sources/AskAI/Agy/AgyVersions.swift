public import Foundation

/// The `agy` version Cloud Code requests name, read from the Antigravity CLI's own update service at most once an hour, kept in a file
/// beside the credentials. A failed or slow check keeps the last version read, or ``known``, and is tried again after
/// five minutes; no check holds a request for more than two seconds.
///
/// The server grows the model list with the version a request names, so a version frozen at build time loses models as `agy` moves on
/// (see ``AgyCloud``). The update service's root page says `Antigravity CLI auto updater is running! Stable Version: <version>.`, the
/// address `agy` itself checks; it is a status page, not a documented interface, so anything that does not match is ignored.
public struct AgyVersions: Sendable {
    private let remote: RemoteVersion

    /// The newest `agy` when ask was built (2026-12-20), used until a check succeeds.
    public static let known = "1.6.1"

    /// The changelist `known` was built at, verified against the installed binary and mitmproxy capture.
    static let knownChangelist = 1_048_171_266

    /// The update service `agy` checks.
    static let service = URL.constant("https://antigravity-cli-auto-updater-974169037036.us-central1.run.app")

    /// A version kept at `cache`, read through `transport`, holding a request for at most `timeout` seconds.
    // @dl:accept -- provider version keepers share RemoteVersion init wiring with distinct endpoints and parsers
    public init(cache: URL, transport: any HTTPTransport, timeout: Double = 2) {
        remote = RemoteVersion(
            cache: cache,
            service: Self.service,
            transport: transport,
            limit: 4_096,
            timeout: timeout,
            headers: [
                ("accept", "text/html"), ("accept-encoding", "gzip"),
                // @dl:accept -- distinct provider headers share RemoteVersion init argument shape
                ("user-agent", AgyCloud.goClientUserAgent)
            ],
            extract: Self.stableVersion
        )
    }

    /// The version beside `file`'s credentials.
    public static func beside(_ file: CredentialFile, transport: any HTTPTransport) -> AgyVersions {
        AgyVersions(
            cache: file.url.deletingLastPathComponent().appending(path: "agy-cli-version.json"),
            transport: transport
        )
        // @dl:accept -- each provider version keeper exposes beside/current over RemoteVersion
    }

    /// The version to send at `now`: the kept one while it holds, else a newly read one.
    // @dl:accept -- each provider version keeper delegates current(now:) to RemoteVersion with its own fallback
    public func current(now: Double) async -> String {
        await remote.current(now: now, fallback: Self.known)
    }

    /// The version in the page's `Stable Version: <version>` words, when it is plain.
    static func stableVersion(in page: [UInt8]) -> String? {
        let text = String(decoding: page, as: UTF8.self)
        guard let marker = text.range(of: "Stable Version: ") else { return nil }
        let word = text[marker.upperBound...].prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        let version = String(word.hasSuffix(".") ? word.dropLast() : word)
        return version.isPlainVersion ? version : nil
    }
}
