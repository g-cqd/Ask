import AemiJSON
import Foundation
import Testing

@testable import AskAI

/// End-to-end local replay of sanitized VS Code `1.149.0` / Copilot Chat `0.77.0` exchanges (GitHub token exchange,
/// `/models` catalog, `/responses` multi-turn tool loop, and `/v1/messages` streaming) with zero network traffic.
@Suite("Local proxy replay exercises the Copilot connector without network traffic or ask leakage")
struct CopilotLocalReplayTests {
    private static let tokenRoute = ReplayTransport.Route(
        "GET",
        host: "api.github.com",
        path: "/copilot_internal/v2/token"
    )
    private static let modelsRoute = ReplayTransport.Route("GET", host: "api.githubcopilot.com", path: "/models")
    private static let responsesRoute = ReplayTransport.Route("POST", host: "api.githubcopilot.com", path: "/responses")
    private static let messagesRoute = ReplayTransport.Route(
        "POST",
        host: "api.githubcopilot.com",
        path: "/v1/messages"
    )

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures")

    private static func fixture(_ relative: String) throws -> String {
        String(decoding: try Data(contentsOf: fixtures.appending(path: relative)), as: UTF8.self)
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

    @Test func `token exchange, catalog, Responses tool loop, and Messages streaming match VS Code 1.149.0 headers`()
        async throws
    {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "ask-copilot-replay-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = CredentialFile(url: dir.appending(path: "credentials.json"), lockWait: .milliseconds(50))

        // Seed a fresh version cache so CopilotVersions does not hit VS Code's update endpoint during local replay.
        let versionCache = dir.appending(path: "copilot-vscode-version.json")
        let versionBytes = try AemiJSON.JSONEncoder()
            .encodeToBytes(
                CachedVersion(version: CopilotClientVersion.known, at: Date().timeIntervalSince1970)
            )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(versionBytes).write(to: versionCache)

        // Seed an expired Copilot token so CopilotAccess triggers `copilot_internal/v2/token` exchange first.
        let expired = CopilotCredentials(
            githubToken: "gho_replayGitHubGrant0123456789",
            accessToken: "tid=stale",
            expiresAt: 1,
            apiURL: CopilotProtocol.defaultAPI,
            machineID: String(repeating: "a", count: 64),
            deviceID: "00000000-0000-4000-8000-000000000099"
        )
        try file.saveCopilot(expired)

        let transport = ReplayTransport([
            (Self.tokenRoute, [.json(try Self.fixture("Copilot/token.json"))]),
            (Self.modelsRoute, [.json(try Self.fixture("Copilot/models.json"))]),
            (
                Self.responsesRoute,
                [
                    .sse(try Self.fixture("Codex/stream-tool-call.sse"), chunkSize: 41),
                    .sse(try Self.fixture("Codex/stream-final-text.sse"), chunkSize: 37)
                ]
            ),
            (Self.messagesRoute, [.sse(try Self.fixture("Claude/stream-opus-text.sse"), chunkSize: 31)])
        ])

        let client = CopilotClient(file: file, transport: transport)
        let tool = ToolDefinition(
            name: "read_file",
            description: "Read a file.",
            inputSchema: try JSONObject(
                validating: Array(#"{"type":"object","properties":{"path":{"type":"string"}}}"#.utf8)
            )
        )

        // Turn 1: user-initiated Responses call (triggers token exchange + /models + /responses).
        var history = [ModelMessage(role: .user, blocks: [.text("Read sample.txt")])]
        let turn1 = try await Self.assemble(
            client.stream(
                ModelRequest(
                    model: "gpt-6-luna",
                    maxTokens: 16_000,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool],
                    thinking: .effort(.medium)
                )
            )
        )
        #expect(turn1.stopReason == .toolUse)

        // Turn 2: agent-initiated tool result follow-up on /responses.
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
                    maxTokens: 16_000,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool],
                    thinking: .effort(.high)
                )
            )
        )
        #expect(turn2.stopReason == .endTurn)
        #expect(turn2.blocks == [.text("beta alpha")])

        // Turn 3: Claude model routed to /v1/messages with anthropic-version header.
        let turn3 = try await Self.assemble(
            client.stream(
                ModelRequest(
                    model: "claude-sonnet-5-5",
                    maxTokens: 16_000,
                    systemPrompt: ["Be concise."],
                    messages: [ModelMessage(role: .user, blocks: [.text("Hi")])],
                    tools: []
                )
            )
        )
        #expect(turn3.stopReason == .endTurn)

        let tokenReq = try #require(transport.recorded(path: "/copilot_internal/v2/token").first)
        #expect(tokenReq.header("x-github-api-version") == "2025-04-01")
        #expect(tokenReq.header("user-agent") == "GitHubCopilotChat/0.77.0")

        let modelsReq = try #require(transport.recorded(path: "/models").first)
        #expect(modelsReq.header("x-github-api-version") == "2026-08-01")
        #expect(modelsReq.header("editor-version") == "vscode/1.149.0")
        #expect(modelsReq.header("editor-plugin-version") == "copilot-chat/0.77.0")
        #expect(modelsReq.header("accept-encoding") == "gzip")

        let respReqs = transport.recorded(path: "/responses")
        #expect(respReqs[0].header("x-github-api-version") == "2026-01-09")
        #expect(respReqs[0].header("x-initiator") == "user")
        #expect(respReqs[1].header("x-initiator") == "agent")
        #expect(respReqs[0].header("x-interaction-id") == respReqs[1].header("x-interaction-id"))

        let msgReq = try #require(transport.recorded(path: "/v1/messages").first)
        #expect(msgReq.header("anthropic-version") == "2023-06-01")
        #expect(msgReq.header("x-github-api-version") == "2026-01-09")

        for recorded in transport.recorded { Self.assertNoAskLeak(recorded) }
        #expect(transport.isFullyConsumed)
    }

    private struct CachedVersion: Encodable {
        let version: CopilotClientVersion
        let at: Double
    }
}
