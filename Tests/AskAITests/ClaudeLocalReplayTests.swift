import AemiJSON
import Foundation
import Testing

@testable import AskAI

/// End-to-end local replay of sanitized Claude Code `2.1.332` exchanges (OAuth token exchange + refresh, model catalog,
/// and multi-turn Sonnet → Opus streaming with effort and parallel tool calls) with zero network traffic.
@Suite("Local proxy replay exercises the Claude connector without network traffic or ask leakage")
struct ClaudeLocalReplayTests {
    private static let tokenRoute = ReplayTransport.Route("POST", host: "platform.claude.com", path: "/v1/oauth/token")
    private static let modelsRoute = ReplayTransport.Route(
        "GET",
        host: "api.anthropic.com",
        path: "/v1/models",
        query: "limit=1000"
    )
    private static let messagesRoute = ReplayTransport.Route("POST", host: "api.anthropic.com", path: "/v1/messages")

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Claude")

    private static func fixture(_ name: String) throws -> String {
        String(decoding: try Data(contentsOf: fixtures.appending(path: name)), as: UTF8.self)
    }

    private static func assertNoAskLeak(_ recorded: ReplayTransport.Recorded) {
        #expect(!recorded.request.allowsRedirects)
        #expect(!recorded.request.url.absoluteString.lowercased().contains("ask"))
        for header in recorded.request.headers {
            #expect(!header.value.lowercased().contains("ask"), "header \(header.name) leaked ask")
        }
        #expect(!recorded.bodyText.lowercased().contains("\"ask\""))
    }

    private static func assemble(_ stream: AsyncThrowingStream<ModelEvent, any Error>) async throws -> AssembledResponse
    {
        var assembler = ResponseAssembler()
        for try await event in stream { try assembler.apply(event) }
        return try assembler.finish()
    }

    @Test func `OAuth token exchange and refresh match observed Claude Code wire headers`() async throws {
        let tokenJSON = try Self.fixture("oauth-token.json")
        let transport = ReplayTransport([(Self.tokenRoute, [.json(tokenJSON), .json(tokenJSON)])])
        let auth = ClaudeAuthClient(transport: transport)
        let pending = PendingSignIn(
            pkce: PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            state: "0123abcd0123abcd0123abcd0123abcd"
        )
        let creds = try await auth.complete(
            pending,
            pasted: "AbCdEfGhIjKlMnOpQrStUvWx#0123abcd0123abcd0123abcd0123abcd",
            now: 1_000
        )
        #expect(creds.accessToken == "sk-ant-oat01-replay-access-token")
        #expect(creds.accountEmail == "replay@example.test")

        let refreshed = try await auth.refresh(creds, now: 30_000)
        #expect(refreshed.refreshToken == "sk-ant-ort01-replay-refresh-token")

        for recorded in transport.recorded {
            Self.assertNoAskLeak(recorded)
            #expect(recorded.header("user-agent") == ClaudeOAuth.tokenUserAgent)
            #expect(recorded.header("accept") == "application/json, text/plain, */*")
            #expect(recorded.header("accept-encoding") == "gzip")
            #expect(recorded.header("content-type") == "application/json")
        }
        #expect(transport.isFullyConsumed)
    }

    @Test func `model catalog and multi-turn Sonnet to Opus effort switch replay cleanly`() async throws {
        let transport = ReplayTransport([
            (Self.modelsRoute, [.json(try Self.fixture("models.json"))]),
            (
                Self.messagesRoute,
                [
                    .sse(try Self.fixture("stream-sonnet-parallel.sse"), chunkSize: 47),
                    .sse(try Self.fixture("stream-opus-text.sse"), chunkSize: 31)
                ]
            )
        ])
        let auth = AnthropicClient.Auth.subscription(accessToken: "sk-ant-oat01-replay-access-token")
        let catalog = try await AnthropicCatalogClient(transport: transport).models(auth: auth)
        #expect(catalog.models.map(\.id) == ["claude-opus-5-5", "claude-sonnet-5-5"])

        let client = AnthropicClient(transport: transport)
        let tool = ToolDefinition(
            name: "read_file",
            description: "Read a file.",
            inputSchema: try JSONObject(
                validating: Array(#"{"type":"object","properties":{"path":{"type":"string"}}}"#.utf8)
            )
        )
        var history = [ModelMessage(role: .user, blocks: [.text("Read a.txt and b.txt in parallel.")])]
        let turn1 = try await Self.assemble(
            client.stream(
                ModelRequest(
                    model: "claude-sonnet-5-5",
                    maxTokens: 64_000,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool],
                    thinking: .effort(.medium)
                ),
                auth: auth
            )
        )
        #expect(turn1.stopReason == .toolUse)
        let callIDs = turn1.blocks.compactMap { if case .toolCall(let id, _, _) = $0 { id } else { nil } }
        #expect(callIDs == ["toolu_replay_a", "toolu_replay_b"])

        let blocks: [RequestBlock] = turn1.blocks.compactMap { block in
            switch block {
                case .text(let value): .text(value)
                case .thinking(let text, let signature): .thinking(text: text, signature: signature)
                case .redactedThinking(let data): .redactedThinking(data: data)
                case .toolCall(let id, let name, let input): .toolCall(id: id, name: name, input: input)
                case .unrecognized: nil
            }
        }
        history.append(ModelMessage(role: .assistant, blocks: blocks))
        history.append(
            ModelMessage(
                role: .user,
                blocks: [
                    .toolResult(id: "toolu_replay_a", content: "alpha", isError: false),
                    .toolResult(id: "toolu_replay_b", content: "beta", isError: false)
                ]
            )
        )

        let turn2 = try await Self.assemble(
            client.stream(
                ModelRequest(
                    model: "claude-opus-5-5",
                    maxTokens: 128_000,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool],
                    thinking: .effort(.high)
                ),
                auth: auth
            )
        )
        #expect(turn2.stopReason == .endTurn)
        #expect(turn2.blocks == [.text("beta alpha")])

        let msgRequests = transport.recorded(path: "/v1/messages")
        let req1 = try msgRequests[0].jsonBody()
        #expect(req1["model"].string == "claude-sonnet-5-5")
        #expect(req1["thinking"]["type"].string == "adaptive")
        #expect(req1["output_config"]["effort"].string == "medium")
        let req2 = try msgRequests[1].jsonBody()
        #expect(req2["model"].string == "claude-opus-5-5")
        #expect(req2["output_config"]["effort"].string == "high")

        for recorded in transport.recorded {
            Self.assertNoAskLeak(recorded)
            #expect(recorded.header("user-agent") == ClaudeOAuth.cliUserAgent)
            #expect(recorded.header("x-app") == "cli")
            #expect(recorded.header("anthropic-version") == "2023-06-01")
            #expect(recorded.header("accept-encoding") == "gzip")
        }
        #expect(transport.isFullyConsumed)
    }
}
