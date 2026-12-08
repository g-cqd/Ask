internal import Foundation

/// Cloud Code's fixed address and the identities ask presents for Antigravity, the ones `agy` sends (ADR-0080, amended 2026-12-07).
///
/// The `antigravity/cli/<version>` prefix is the part the server reads: it grows the model list with the version it names
/// (probed 2026-11-12: 0.0.1 and 1.0.0 give 20 entries, 1.2.0 gives 23, 1.3.0 and every later one 27). ``AgyVersions`` keeps it current.
enum AgyCloud {
    static let baseURL = URL.constant("https://daily-cloudcode-pa.googleapis.com")

    /// The HTTP `User-Agent` header for a Cloud Code request naming `version` as the `agy` it follows. The changelist is
    /// the pinned one (``AgyVersions/knownChangelist``) whatever the version, since nothing ask reads publishes a newer one.
    static func userAgent(version: String) -> String {
        "antigravity/cli/\(version) (aidev_client; os_type=darwin; arch=\(architecture); "
            + "cl=\(AgyVersions.knownChangelist); auth_method=consumer)"
    }

    /// The `User-Agent` of Go's HTTP/2 client, which `agy` sends over TLS/ALPN to Google's sign-in endpoints and its update service.
    static let goClientUserAgent = "Go-http-client/2.0"

    /// This Mac's architecture as Go names it.
    private static var architecture: String {
        #if arch(arm64)
            "arm64"
        #else
            "amd64"
        #endif
    }
}
