internal import Foundation
internal import Testing

@testable import AskAI

/// Regression tests for Wave 0 security hardening findings (M1, M2, M5, L1):
/// - Cross-origin redirects strip non-Bearer auth headers (`x-api-key`, `api-key`, `x-goog-api-key`, `cf-aig-authorization`)
/// - Custom headers reject CR/LF/NUL injection and framing headers (`host`, `content-length`, `transfer-encoding`)
/// - `ProviderFile.addEndpoint` refuses `mistral-vibe` as a reserved built-in provider
/// - `SpettroSignIn` refuses `browser_url` pointing outside `spettro.app`
@Suite("Security hardening for transport redirects, custom headers, reserved names, and Spettro origin")
struct SecurityHardeningWave0Tests {
    @Test func `cross-origin redirects strip every API-key and gateway auth header`() throws {
        let req = HTTPRequest(
            url: URL.constant("https://gateway.example/v1/chat"),
            method: "GET",
            headers: [
                ("authorization", "Bearer s1"),
                ("x-api-key", "s2"),
                ("api-key", "s3"),
                ("x-goog-api-key", "s4"),
                ("cf-aig-authorization", "Bearer s5"),
                ("cookie", "sid=s6"),
                ("x-request-id", "keep-me")
            ],
            body: [],
            allowsRedirects: true
        )
        let next = try #require(
            try AemiHTTPTransport.redirectTarget(
                from: req,
                status: 302,
                headers: ["location": "https://other.example/next"]
            )
        )
        #expect(next.headers.map(\.name) == ["x-request-id"])
    }

    @Test func `ProviderEndpoint drops CRLF-injected and forbidden framing headers`() {
        let req = ProviderEndpoint.makeRequest(
            url: URL.constant("https://api.example/v1/chat/completions"),
            apiKey: "key",
            headers: [
                "x-safe": "ok",
                "x-bad": "val\r\nX-Injected: 1",
                "host": "evil.example",
                "transfer-encoding": "chunked",
                "content-length": "0"
            ],
            body: Array("{}".utf8)
        )
        let names = Set(req.headers.map { $0.name.lowercased() })
        #expect(names.contains("x-safe"))
        #expect(!names.contains("x-bad"))
        #expect(!names.contains("host"))
        #expect(!names.contains("transfer-encoding"))
        #expect(!names.contains("content-length"))
    }

    @Test func `ProviderFile refuses mistral-vibe as a reserved built-in provider`() {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "ask-reserved-\(UUID().uuidString).json").path
        #expect(throws: ProviderFile.Failure.reservedName("mistral-vibe")) {
            _ = try ProviderFile.addEndpoint(name: "mistral-vibe", baseURL: "https://example.test/v1", at: path)
        }
    }

    @Test func `SpettroSignIn rejects browser_url outside spettro.app`() async throws {
        let transport = SequencedTransport([
            .json(200, #"{"browser_url":"https://phishing.example/approve"}"#)
        ])
        let signIn = try SpettroSignIn(transport: transport)
        await #expect(throws: SignInError.untrustedURL("browser_url")) {
            _ = try await signIn.start()
        }
    }
}
