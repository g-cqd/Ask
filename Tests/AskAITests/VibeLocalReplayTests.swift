import AemiJSON
import Foundation
import Testing

@testable import AskAI

/// End-to-end local replay of sanitized Mistral Vibe `3.1.2` exchanges (browser sign-in start/poll/exchange, model
/// catalog, and multi-turn chat completions with Mistral reasoning content parts and tool calls) with zero network traffic.
@Suite("Local proxy replay exercises the Mistral Vibe connector without network traffic or ask leakage")
struct VibeLocalReplayTests {
    private static let startRoute = ReplayTransport.Route("POST", host: "console.mistral.ai", path: "/api/vibe/sign-in")
    private static let pollRoute = ReplayTransport.Route(
        "GET",
        host: "console.mistral.ai",
        path: "/api/vibe/sign-in/poll/replay-poll-token"
    )
    private static let exchangeRoute = ReplayTransport.Route(
        "POST",
        host: "console.mistral.ai",
        path: "/api/vibe/sign-in/00000000-0000-4000-8000-000000000010/exchange"
    )
    private static let modelsRoute = ReplayTransport.Route("GET", host: "api.mistral.ai", path: "/v1/models")
    private static let chatRoute = ReplayTransport.Route("POST", host: "api.mistral.ai", path: "/v1/chat/completions")

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Vibe")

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

    @Test func `browser sign-in start, poll, and exchange match Mistral Vibe 3.1.2 wire headers`() async throws {
        let transport = ReplayTransport([
            (Self.startRoute, [.json(try Self.fixture("sign-in-start.json"))]),
            (Self.pollRoute, [.json(try Self.fixture("sign-in-poll.json"))]),
            (Self.exchangeRoute, [.json(try Self.fixture("sign-in-exchange.json"))])
        ])
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let flow = VibeSignIn(transport: transport, pkce: pkce, now: { 1_893_456_000 })
        let key = try await SignInRunner(clock: StepClock()).run(flow) { _ in }
        #expect(key.key == "mistral-replay-api-key-0123456789")

        for recorded in transport.recorded {
            Self.assertNoAskLeak(recorded)
            #expect(recorded.header("user-agent") == VibeSignIn.signInUserAgent)
            #expect(recorded.header("accept") == "*/*")
            #expect(recorded.header("accept-encoding") == "gzip")
            if recorded.route.method == "GET" { #expect(recorded.header("content-type") == nil) }
        }
        #expect(transport.isFullyConsumed)
    }

    @Test func `Mistral preset catalog and multi-turn chat completions replay with Mistral Vibe client identity`()
        async throws
    {
        let transport = ReplayTransport([
            (Self.modelsRoute, [.json(try Self.fixture("models.json"))]),
            (
                Self.chatRoute,
                [
                    .sse(try Self.fixture("stream-tool-call.sse"), chunkSize: 37),
                    .sse(try Self.fixture("stream-final-text.sse"), chunkSize: 29)
                ]
            )
        ])
        let settings = try ProviderSettings(decoding: Array("{}".utf8))
        let resolved = try settings.resolve(
            provider: "mistral",
            model: "zai-glm-5-3-flash-vibe-free",
            environment: ["MISTRAL_API_KEY": "mistral-replay-api-key-0123456789"]
        )
        guard case .openAICompatible(_, let baseURL, let apiKey, _, let headers, _) = resolved.provider else {
            Issue.record("expected openAICompatible provider for mistral preset")
            return
        }
        #expect(headers["user-agent"] == VibeSignIn.clientUserAgent)

        let catalog = ProviderModelCatalog(
            name: "mistral",
            baseURL: baseURL,
            apiKey: apiKey,
            headers: headers,
            cache: nil,
            transport: transport
        )
        let listed = try await catalog.models(now: 1_000)
        #expect(listed.models.map(\.id) == ["zai-glm-5-3-flash-vibe-free", "mistral-vibe-cli-latest"])

        let client = OpenAICompatibleClient(transport: transport, baseURL: baseURL, apiKey: apiKey, headers: headers)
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
                    model: "zai-glm-5-3-flash-vibe-free",
                    maxTokens: 4_096,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool]
                )
            )
        )
        #expect(turn1.stopReason == .toolUse)
        #expect(
            turn1.blocks.contains {
                if case .thinking(let text, _) = $0 { text == "Reading sample files." } else { false }
            }
        )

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
            ModelMessage(role: .user, blocks: [.toolResult(id: "call_vibe_1", content: "alpha", isError: false)])
        )
        let turn2 = try await Self.assemble(
            client.stream(
                ModelRequest(
                    model: "zai-glm-5-3-flash-vibe-free",
                    maxTokens: 4_096,
                    systemPrompt: ["Be concise."],
                    messages: history,
                    tools: [tool]
                )
            )
        )
        #expect(turn2.stopReason == .endTurn)
        #expect(turn2.blocks == [.text("beta alpha")])

        for recorded in transport.recorded {
            Self.assertNoAskLeak(recorded)
            #expect(recorded.header("user-agent") == VibeSignIn.clientUserAgent)
            #expect(recorded.header("authorization") == "Bearer mistral-replay-api-key-0123456789")
        }
        #expect(transport.isFullyConsumed)
    }
}
