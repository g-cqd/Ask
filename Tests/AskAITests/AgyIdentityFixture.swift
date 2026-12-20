/// The identities `agy` 1.6.1 was captured sending (2026-12-20): its `User-Agent` on Cloud Code, with the version a test names and
/// the changelist ask pins, and Go's default on Google's other endpoints.
enum AgyIdentityFixture {
    static func cloudCode(version: String = "1.6.1") -> String {
        #if arch(arm64)
            let arch = "arm64"
        #else
            let arch = "amd64"
        #endif
        return "antigravity/cli/\(version) "
            + "(aidev_client; os_type=darwin; arch=\(arch); cl=1048171266; auth_method=consumer)"
    }

    static let goClient = "Go-http-client/2.0"
}
