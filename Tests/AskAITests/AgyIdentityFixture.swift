/// The identities `agy` 1.5.26 was captured sending (2026-12-08): its `User-Agent` on Cloud Code, with the version a test names and
/// the changelist ask pins, and Go's default on Google's other endpoints.
enum AgyIdentityFixture {
    static func cloudCode(version: String = "1.5.26") -> String {
        #if arch(arm64)
            let arch = "arm64"
        #else
            let arch = "amd64"
        #endif
        return "antigravity/cli/\(version) "
            + "(aidev_client; os_type=darwin; arch=\(arch); cl=1038183979; auth_method=consumer)"
    }

    static let goClient = "Go-http-client/2.0"
}
