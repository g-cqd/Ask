import AemiJSON
import AskCore
import Foundation
import Testing

@testable import AskAI

/// End-to-end local replay of sanitized `codex-cli 0.174.0` exchanges (OAuth token exchange + refresh, model catalog,
/// and multi-turn Responses streaming with effort switch and encrypted reasoning replay) with zero network traffic.
@Suite("Local proxy replay exercises the Codex connector without network traffic or ask leakage")
struct CodexLocalReplayTests {
    private static let tokenRoute = ReplayTransport.Route("POST", host: "auth.openai.com", path: "/oauth/token")
    private static let modelsRoute = ReplayTransport.Route(
        "GET",
        host: "chatgpt.com",
        path: "/backend-api/codex/models",
        query: "client_version=\(CodexOAuth.clientVersion)"
    )
    private static let responsesRoute = ReplayTransport.Route(
        "POST",
        host: "chatgpt.com",
        path: "/backend-api/codex/responses"
    )

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Codex")

    private static func fixture(_ name: String) throws -> String {
        String(decoding: try Data(contentsOf: fixtures.appending(path: name)), as: UTF8.self)
    }

    private static func syntheticTokenJSON() -> String {
        let header = Base64URL.encode(Array(#"{"alg":"none"}"#.utf8))
        let payload = Base64URL.encode(
            Array(#"{"https://api.openai.com/auth":{"chatgpt_account_id":"acct_replay_01"},"exp":1900000000}"#.utf8)
        )
        let jwt = "\(header).\(payload).sig"
        return #"{"access_token":"\#(jwt)","refresh_token":"rt_replay_01","expires_in":864000,"token_type":"Bearer"}"#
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

    @Test func `OAuth token exchange and refresh send no User-Agent and match codex-cli wire headers`() async throws {
        let tokenJSON = Self.syntheticTokenJSON()
        let transport = ReplayTransport([(Self.tokenRoute, [.json(tokenJSON), .json(tokenJSON)])])
        let auth = CodexAuthClient(transport: transport)
        let creds = try await auth.exchange(
            code: "code-replay-12345",
            verifier: "verifier-replay-12345",
            redirectURI: CodexOAuth.redirectURI,
            now: 1_000
        )
        #expect(creds.accountID == "acct_replay_01")
        let refreshed = try await auth.refresh(creds, now: 2_000)
        #expect(refreshed.refreshToken == "rt_replay_01")

        for recorded in transport.recorded {
            Self.assertNoAskLeak(recorded)
            #expect(recorded.header("user-agent") == nil)
            #expect(recorded.header("accept") == "*/*")
            #expect(recorded.header("accept-encoding") == "gzip")
            #expect(recorded.header("content-type") == "application/x-www-form-urlencoded")
        }
        #expect(transport.isFullyConsumed)
    }

    @Test func `model catalog and multi-turn Responses effort switch replay cleanly`() async throws {
        let transport = ReplayTransport([
            (Self.modelsRoute, [.json(try Self.fixture("models.json"))]),
            (
                Self.responsesRoute,
                [
                    .sse(try Self.fixture("stream-tool-call.sse"), chunkSize: 43),
                    .sse(try Self.fixture("stream-final-text.sse"), chunkSize: 37)
                ]
            )
        ])
        let creds = CodexCredentials(
            accessToken: "at_replay_01",
            refreshToken: "rt_replay_01",
            expiresAt: 1_900_000_000,
            accountID: "acct_replay_01"
        )
        let models = try await CodexCatalogClient(transport: transport).models(credentials: creds)
        #expect(models.contains { $0.id == "gpt-6-luna" })

        let client = ResponsesClient.codex(transport: transport, credentials: creds, session: "sess-replay-1")
        let tool = ToolDefinition(
            name: "read_file",
            description: "Read a file.",
            inputSchema: try JSONObject(
                validating: Array(#"{"type":"object","properties":{"path":{"type":"string"}}}"#.utf8)
            )
        )
        var history = [ModelMessage(role: .user, blocks: [.text("Read a.txt")])]
        let turn1 = try await Self.assemble(
            client.stream(
                ModelRequest(
                    model: "gpt-6-luna",
                    maxTokens: 32_768,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool],
                    thinking: .effort(.low)
                )
            )
        )
        #expect(turn1.stopReason == .toolUse)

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
            ModelMessage(role: .user, blocks: [.toolResult(id: "call_codex_1", content: "alpha", isError: false)])
        )

        let turn2 = try await Self.assemble(
            client.stream(
                ModelRequest(
                    model: "gpt-6-luna",
                    maxTokens: 32_768,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool],
                    thinking: .effort(.high)
                )
            )
        )
        #expect(turn2.stopReason == .endTurn)
        #expect(turn2.blocks == [.text("beta alpha")])

        let respReqs = transport.recorded(path: "/backend-api/codex/responses")
        #expect(try respReqs[0].jsonBody()["reasoning"]["effort"].string == "low")
        let turn2JSON = try respReqs[1].jsonBody()
        #expect(turn2JSON["reasoning"]["effort"].string == "high")
        #expect(respReqs[1].bodyText.contains("gAAAAABreplayEncryptedReasoning1"))

        for recorded in transport.recorded {
            Self.assertNoAskLeak(recorded)
            #expect(recorded.header("originator") == "codex_cli_rs")
            #expect(recorded.header("version") == CodexOAuth.clientVersion)
            #expect(recorded.header("user-agent") == CodexOAuth.userAgent)
            #expect(recorded.header("chatgpt-account-id") == "acct_replay_01")
        }
        #expect(transport.isFullyConsumed)
    }
}
