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

    @Test
    func
        `ClaudeVersions reads plain text, propagates into Anthropic catalog without Content-Type, and rejects hostile values`()
        async throws
    {
        let cache = Self.tempCache("claude.json")
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }

        let latestRoute = ReplayTransport.Route(
            "GET",
            host: "storage.googleapis.com",
            path: "/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest"
        )
        let modelsRoute = ReplayTransport.Route(
            "GET",
            host: "api.anthropic.com",
            path: "/v1/models",
            query: "limit=1000"
        )
        let transport = ReplayTransport([
            (latestRoute, [.body(status: 200, chunks: [Array("2.2.0\n".utf8)])]),
            (
                modelsRoute,
                [.json(#"{"data":[{"id":"claude-sonnet-5-5","display_name":"Sonnet 5.5"}],"has_more":false}"#)]
            )
        ])
        let versions = ClaudeVersions(cache: cache, transport: transport)
        #expect(await versions.current(now: 10_000) == "2.2.0")
        #expect(await versions.current(now: 10_500) == "2.2.0")

        _ = try await AnthropicCatalogClient(transport: transport, versions: versions)
            .models(auth: .subscription(accessToken: "sk-ant-oat01-test"), now: 10_500)
        let modelsReq = try #require(transport.recorded(path: "/v1/models").first)
        #expect(modelsReq.header("user-agent") == "claude-cli/2.2.0 (external, cli)")
        #expect(modelsReq.header("content-type") == nil)
        #expect(transport.recorded(path: latestRoute.path).count == 1)
        #expect(!transport.recorded[0].request.allowsRedirects)
        #expect(transport.isFullyConsumed)

        for hostile in ["", "2.2.0\r\nX-Injected: 1", "<html>2.2.0</html>", "v2.2.0", "2.2.0-beta;rm"] {
            #expect(ClaudeVersions.parseVersion(in: Array(hostile.utf8)) == nil)
        }
    }

    @Test func `CodexVersions reads npm JSON, propagates into catalog and responses headers, and backs off on error`()
        async throws
    {
        let cache = Self.tempCache("codex.json")
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }

        let now = Date().timeIntervalSince1970
        let npmRoute = ReplayTransport.Route("GET", host: "registry.npmjs.org", path: "/@openai/codex/latest")
        let failTransport = ReplayTransport([(npmRoute, [.json("{}", status: 503)])])
        let failing = CodexVersions(cache: cache, transport: failTransport)
        #expect(await failing.current(now: now - 500) == CodexVersions.known)
        #expect(await failing.current(now: now - 400) == CodexVersions.known)
        #expect(failTransport.recorded.count == 1)

        let catalogRoute = ReplayTransport.Route(
            "GET",
            host: "chatgpt.com",
            path: "/backend-api/codex/models",
            query: "client_version=0.175.0"
        )
        let responsesRoute = ReplayTransport.Route("POST", host: "chatgpt.com", path: "/backend-api/codex/responses")
        let sse = "data: {\"type\":\"response.completed\",\"response\":{\"id\":\"r1\",\"status\":\"completed\"}}\n\n"
        let transport = ReplayTransport([
            (npmRoute, [.json(#"{"name":"@openai/codex","version":"0.175.0"}"#)]),
            (catalogRoute, [.json(#"{"models":[{"slug":"gpt-6-luna"}]}"#)]),
            (responsesRoute, [.sse(sse)])
        ])
        let versions = CodexVersions(cache: cache, transport: transport)
        let current = await versions.current(now: now)
        #expect(current == "0.175.0")

        let creds = CodexCredentials(accessToken: "at", refreshToken: "rt", expiresAt: now + 3_600, accountID: "acct_1")
        _ = try await CodexCatalogClient(transport: transport, versions: versions).models(credentials: creds)
        let catalogReq = try #require(transport.recorded(path: "/backend-api/codex/models").first)
        #expect(catalogReq.header("version") == "0.175.0")
        #expect(catalogReq.header("user-agent") == CodexVersions.userAgent(version: "0.175.0"))

        let client = ResponsesClient.codex(
            transport: transport,
            credentials: creds,
            session: "sess-1",
            version: current
        )
        for try await _ in client.stream(
            ModelRequest(
                model: "gpt-6-luna",
                maxTokens: 100,
                systemPrompt: [],
                messages: [ModelMessage(role: .user, blocks: [.text("hi")])],
                tools: []
            )
        ) {}
        let respReq = try #require(transport.recorded(path: "/backend-api/codex/responses").first)
        #expect(respReq.header("version") == "0.175.0")
        #expect(respReq.header("user-agent") == CodexVersions.userAgent(version: "0.175.0"))
        #expect(transport.recorded(path: "/@openai/codex/latest").count == 1)
        #expect(transport.isFullyConsumed)

        // Malformed versions safely fall back to known instead of crashing.
        #expect(CodexVersions.catalogURL(version: "bad version\r\n").query?.contains(CodexVersions.known) == true)
    }

    @Test func `VibeVersions reads Homebrew formula JSON and rejects malformed payloads`() async {
        let cache = Self.tempCache("vibe.json")
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }

        let brewRoute = ReplayTransport.Route("GET", host: "formulae.brew.sh", path: "/api/formula/mistral-vibe.json")
        let transport = ReplayTransport([
            (brewRoute, [.json(#"{"name":"mistral-vibe","versions":{"stable":"3.2.1"}}"#)])
        ])
        let versions = VibeVersions(cache: cache, transport: transport)
        let current = await versions.current(now: 20_000)
        #expect(current == "3.2.1")
        #expect(VibeVersions.clientUserAgent(version: current) == "mistral-client-python/Mistral-Vibe/3.2.1")
        #expect(VibeVersions.parseVersion(in: Array(#"{"versions":{"stable":"bad version"}}"#.utf8)) == nil)
        #expect(transport.isFullyConsumed)
    }
}
