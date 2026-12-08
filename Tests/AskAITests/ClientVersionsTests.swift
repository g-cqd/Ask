import Foundation
import Testing

@testable import AskAI

/// Dynamic client version keeping for Claude Code, Codex, and Mistral Vibe: bounded hourly caching, 5-minute failure
/// backoff, strict plain-version validation against hostile inputs, and wire header propagation.
@Suite("Dynamic client version feeds update outbound headers safely and stay cached hourly")
struct ClientVersionsTests {
    private static func tempCache(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "ask-client-versions-\(UUID().uuidString)")
            .appending(path: name)
    }

    @Test func `ClaudeVersions reads plain text, caches hourly, and rejects hostile values`() async {
        let cache = Self.tempCache("claude.json")
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }

        let transport = ReplayTransport([
            (
                ReplayTransport.Route(
                    "GET",
                    host: "storage.googleapis.com",
                    path: "/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest"
                ),
                [.body(status: 200, chunks: [Array("2.2.0\n".utf8)])]
            )
        ])
        let versions = ClaudeVersions(cache: cache, transport: transport)
        #expect(await versions.current(now: 10_000) == "2.2.0")
        // Second call within an hour uses the disk cache without hitting the transport.
        #expect(await versions.current(now: 10_500) == "2.2.0")
        #expect(transport.recorded.count == 1)
        #expect(!transport.recorded[0].request.allowsRedirects)

        for hostile in ["", "2.2.0\r\nX-Injected: 1", "<html>2.2.0</html>", "v2.2.0", "2.2.0-beta;rm"] {
            #expect(ClaudeVersions.parseVersion(in: Array(hostile.utf8)) == nil)
        }
    }

    @Test func `CodexVersions reads npm JSON, propagates into catalog and responses headers, and backs off on error`()
        async throws
    {
        let cache = Self.tempCache("codex.json")
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }

        let npmRoute = ReplayTransport.Route("GET", host: "registry.npmjs.org", path: "/@openai/codex/latest")
        let failTransport = ReplayTransport([(npmRoute, [.json("{}", status: 503)])])
        let failing = CodexVersions(cache: cache, transport: failTransport)
        #expect(await failing.current(now: 1_000) == CodexVersions.known)
        // Within 5-minute backoff window, does not re-query.
        #expect(await failing.current(now: 1_100) == CodexVersions.known)
        #expect(failTransport.recorded.count == 1)

        // After 5-minute retry window, fetches 0.175.0 and propagates to catalog + Responses headers.
        let catalogRoute = ReplayTransport.Route(
            "GET",
            host: "chatgpt.com",
            path: "/backend-api/codex/models",
            query: "client_version=0.175.0"
        )
        let transport = ReplayTransport([
            (npmRoute, [.json(#"{"name":"@openai/codex","version":"0.175.0"}"#)]),
            (catalogRoute, [.json(#"{"models":[{"slug":"gpt-6-luna"}]}"#)])
        ])
        let versions = CodexVersions(cache: cache, transport: transport)
        let current = await versions.current(now: 1_400)
        #expect(current == "0.175.0")

        let creds = CodexCredentials(accessToken: "at", refreshToken: "rt", expiresAt: 9_999, accountID: "acct_1")
        _ = try await CodexCatalogClient(transport: transport, versions: versions).models(credentials: creds)
        let catalogReq = try #require(transport.recorded(path: "/backend-api/codex/models").first)
        #expect(catalogReq.header("version") == "0.175.0")
        #expect(catalogReq.header("user-agent") == CodexVersions.userAgent(version: "0.175.0"))
        #expect(transport.isFullyConsumed)
    }

    @Test func `VibeVersions reads Homebrew formula JSON and rejects malformed payloads`() async {
        let cache = Self.tempCache("vibe.json")
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }

        let brewRoute = ReplayTransport.Route("GET", host: "formulae.brew.sh", path: "/api/formula/mistral-vibe.json")
        let transport = ReplayTransport([
            (brewRoute, [.json(#"{"name":"mistral-vibe","versions":{"stable":"3.2.1"}}"#)])
        ]
        )
        let versions = VibeVersions(cache: cache, transport: transport)
        let current = await versions.current(now: 20_000)
        #expect(current == "3.2.1")
        #expect(VibeVersions.clientUserAgent(version: current) == "mistral-client-python/Mistral-Vibe/3.2.1")
        #expect(VibeVersions.parseVersion(in: Array(#"{"versions":{"stable":"bad version"}}"#.utf8)) == nil)
        #expect(transport.isFullyConsumed)
    }
}
