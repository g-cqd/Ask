import AemiJSON
import Foundation
import Testing

@testable import AskAI

/// End-to-end local replay of sanitized `agy 1.5.26` HAR exchanges through ``AgyCloudClient``, ``AgyClient`` and
/// ``ResponseAssembler`` with zero outgoing network traffic.
@Suite("Local HAR replay exercises the Antigravity connector without network traffic")
struct AgyLocalReplayTests {
    private static let host = "daily-cloudcode-pa.googleapis.com"
    private static let tokenRoute = ReplayTransport.Route("POST", host: "oauth2.googleapis.com", path: "/token")
    private static let loadRoute = ReplayTransport.Route("POST", host: host, path: "/v1internal:loadCodeAssist")
    private static let modelsRoute = ReplayTransport.Route("POST", host: host, path: "/v1internal:fetchAvailableModels")
    private static let aclRoute = ReplayTransport.Route("POST", host: host, path: "/v1internal:writeTrajectoryAcls")
    private static let streamRoute = ReplayTransport.Route(
        "POST",
        host: host,
        path: "/v1internal:streamGenerateContent",
        query: "alt=sse"
    )

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Agy")

    private static func fixture(_ name: String) throws -> String {
        String(decoding: try Data(contentsOf: fixtures.appending(path: name)), as: UTF8.self)
    }

    private static func verifyWireHeaders(_ recorded: ReplayTransport.Recorded) {
        let names = Set(recorded.request.headers.map { $0.name.lowercased() })
        #expect(!names.contains("accept"))
        #expect(recorded.header("accept-encoding") == "gzip")
        #expect(recorded.header("content-type") == "application/json")
        #expect(recorded.header("authorization") == "Bearer replay-token")
        #expect(recorded.header("user-agent") == AgyIdentityFixture.cloudCode())
        #expect(!recorded.request.allowsRedirects)
        #expect(!recorded.bodyText.lowercased().contains("ask-foreign"))
    }

    private static func assemble(_ stream: AsyncThrowingStream<ModelEvent, any Error>) async throws -> AssembledResponse
    {
        var assembler = ResponseAssembler()
        for try await event in stream { try assembler.apply(event) }
        return try assembler.finish()
    }

    private static func assistantMessage(from response: AssembledResponse) -> ModelMessage {
        let blocks: [RequestBlock] = response.blocks.compactMap { block in
            switch block {
                case .text(let value): .text(value)
                case .thinking(let text, let signature): .thinking(text: text, signature: signature)
                case .redactedThinking(let data): .redactedThinking(data: data)
                case .toolCall(let id, let name, let input): .toolCall(id: id, name: name, input: input)
                case .unrecognized: nil
            }
        }
        return ModelMessage(role: .assistant, blocks: blocks)
    }

    @Test func `unscripted endpoints fail loudly without touching any network`() async {
        let transport = ReplayTransport([])
        let cloud = AgyCloudClient(transport: transport)
        await #expect(throws: ReplayTransport.Failure.unexpectedRoute(Self.loadRoute.description)) {
            _ = try await cloud.account(accessToken: "replay-token")
        }
        #expect(transport.recorded.count == 1)
    }

    @Test func `OAuth token exchange and refresh match observed agy Go HTTP headers without Accept`() async throws {
        let tokenJSON =
            #"{"access_token":"replay-access-token","expires_in":3599,"refresh_token":"1//replay-rt","scope":"https://www.googleapis.com/auth/aicode openid","token_type":"Bearer"}"#
        let transport = ReplayTransport([(Self.tokenRoute, [.json(tokenJSON), .json(tokenJSON)])])
        let auth = AgyAuthClient(transport: transport)
        let pending = AgyPendingSignIn(
            pkce: PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            state: "replay-state-0123"
        )
        let creds = try await auth.complete(
            pending,
            pasted: "4/0AreplayCode012345",
            secret: "GOCSPX-replay-secret",
            now: 1_000
        )
        _ = try await auth.refresh(creds, secret: "GOCSPX-replay-secret", now: 5_000)
        for recorded in transport.recorded {
            let names = Set(recorded.request.headers.map { $0.name.lowercased() })
            #expect(!names.contains("accept"))
            #expect(recorded.header("accept-encoding") == "gzip")
            #expect(recorded.header("user-agent") == AgyIdentityFixture.goClient)
            #expect(recorded.header("content-type") == "application/x-www-form-urlencoded")
            #expect(!recorded.request.allowsRedirects)
        }
        #expect(transport.isFullyConsumed)
    }

    @Test func `onboarding and model catalog replay against sanitized 1.5.26 HAR bodies`() async throws {
        let transport = ReplayTransport([
            (Self.loadRoute, [.json(try Self.fixture("har-load-code-assist.json"))]),
            (Self.modelsRoute, [.json(try Self.fixture("har-fetch-available-models.json"))])
        ])
        let cloud = AgyCloudClient(transport: transport)
        let account = try await cloud.account(accessToken: "replay-token")
        #expect(account.projectID == "aicode-consumers")
        #expect(account.currentTierID == "free-tier")
        #expect(account.paidTierID == "g1-ultra-tier")

        let list = try await cloud.models(accessToken: "replay-token", project: account.projectID)
        #expect(list.defaultModelID == "gemini-4-neon-high")
        let byID = Dictionary(uniqueKeysWithValues: list.models.map { ($0.id, $0) })
        #expect(byID["gemini-4-neon"]?.reasoningLevels == ["low", "medium", "high", "xhigh"])
        #expect(byID["gemini-4-hydrogen"]?.reasoningLevels == ["low", "medium", "high", "xhigh"])
        #expect(byID["gemini-4-carbon"]?.reasoningLevels == ["low", "medium", "high"])
        #expect(byID["claude-opus-5-5"]?.reasoningLevels == ["low", "medium", "high"])
        #expect(byID["claude-sonnet-5-5"]?.reasoningLevels == ["low", "medium", "high"])
        #expect(byID["gemini-nano-banana-3"]?.unsuitable == "image generation")
        #expect(byID["tab_flash_lite_preview"]?.unsuitable == "not offered for chat")
        for request in transport.recorded { Self.verifyWireHeaders(request) }
        let loadBody = try transport.recorded(path: "/v1internal:loadCodeAssist")[0].jsonBody()
        #expect(loadBody["metadata"]["ideType"].string == "ANTIGRAVITY")
        #expect(transport.isFullyConsumed)
    }

    @Test func `multi-turn Gemini 4 Neon SSE replay matches 1.5.26 wire contract`() async throws {
        let transport = ReplayTransport([
            (Self.aclRoute, [.json("{}")]),
            (
                Self.streamRoute,
                [
                    .sse(try Self.fixture("har-stream-neon-call.sse"), chunkSize: 37),
                    .sse(try Self.fixture("har-stream-neon-parallel.sse"), chunkSize: 41),
                    .sse(try Self.fixture("har-stream-neon-text-signed.sse"), chunkSize: 29),
                    .sse(try Self.fixture("har-stream-neon-text-signed.sse"), chunkSize: 31)
                ]
            )
        ])
        let conversation = AgyConversation(
            cascadeID: "casc-1",
            trajectoryID: "traj-1",
            sessionID: "-42",
            writesACL: true,
            nowMillis: { 1_700_000_000_000 }
        )
        let client = AgyClient(transport: transport, conversation: conversation)
        let session = AgySession(accessToken: "replay-token", projectID: "aicode-consumers")
        let tool = ToolDefinition(
            name: "read_file",
            description: "Read a file.",
            inputSchema: try JSONObject(
                validating: Array(
                    #"{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]}"#.utf8
                )
            )
        )

        func makeRequest(_ messages: [ModelMessage]) -> ModelRequest {
            ModelRequest(
                model: "gemini-4-neon-high",
                maxTokens: 262_144,
                systemPrompt: ["You are an assistant."],
                messages: messages,
                tools: [tool]
            )
        }

        var history: [ModelMessage] = [ModelMessage(role: .user, blocks: [.text("Check workspace")])]
        let turn1 = try await Self.assemble(client.stream(makeRequest(history), session: session))
        #expect(turn1.model == "gemini-4-neon")
        #expect(turn1.stopReason == .toolUse)
        #expect(turn1.usage.input == 2_907 && turn1.usage.cacheRead == 8_192 && turn1.usage.output == 405)
        #expect(turn1.unrecognized.isEmpty)

        // ACL is sent once before the first turn, and the Turn 1 envelope matches 1.5.26 wire fields.
        let aclRequests = transport.recorded(path: "/v1internal:writeTrajectoryAcls")
        #expect(aclRequests.count == 1)
        #expect(try aclRequests[0].jsonBody()["trajectoryId"].string == "traj-1")
        let turn1Body = try transport.recorded(path: "/v1internal:streamGenerateContent")[0].jsonBody()
        #expect(turn1Body["userAgent"].string == "antigravity")
        #expect(!turn1Body["userPromptId"].exists)
        #expect(turn1Body["requestId"].string == "agent/casc-1/1700000000000/traj-1/1")
        #expect(turn1Body["request"]["systemInstruction"]["role"].string == "user")
        #expect(!turn1Body["request"]["toolConfig"].exists)
        #expect(turn1Body["request"]["sessionId"].string == "-42")
        #expect(turn1Body["request"]["labels"]["request_id"].string == "traj-1-0")
        #expect(turn1Body["request"]["generationConfig"]["thinkingConfig"]["thinkingLevel"].string == "HIGH")
        let decl = turn1Body["request"]["tools"].array?[0]["functionDeclarations"].array?[0]
        #expect(decl?["parameters"]["type"].string == "OBJECT" && decl?["parametersJsonSchema"].exists == false)

        history.append(Self.assistantMessage(from: turn1))
        history.append(
            ModelMessage(role: .user, blocks: [.toolResult(id: "call_neon_1", content: "ok", isError: false)])
        )

        let turn2 = try await Self.assemble(client.stream(makeRequest(history), session: session))
        #expect(turn2.stopReason == .toolUse)
        let parallelCalls = turn2.blocks.compactMap { block -> String? in
            if case .toolCall(let id, _, _) = block { id } else { nil }
        }
        #expect(parallelCalls == ["call_neon_2a", "call_neon_2b"])

        let turn2Body = try transport.recorded(path: "/v1internal:streamGenerateContent")[1].jsonBody()
        #expect(turn2Body["requestId"].string == "agent/casc-1/1700000000000/traj-1/2")
        #expect(turn2Body["request"]["labels"]["request_id"].string == "traj-1-1")
        let replayedCall = turn2Body["request"]["contents"].array?[1]["parts"].array?.first
        #expect(replayedCall?["thoughtSignature"].string == "bmVvbi1zaWduYXR1cmUtdHVybi0x")

        history.append(Self.assistantMessage(from: turn2))
        history.append(
            ModelMessage(
                role: .user,
                blocks: [
                    .toolResult(id: "call_neon_2a", content: "a", isError: false),
                    .toolResult(id: "call_neon_2b", content: "b", isError: false)
                ]
            )
        )

        let turn3 = try await Self.assemble(client.stream(makeRequest(history), session: session))
        #expect(turn3.stopReason == .endTurn)
        let texts = turn3.blocks.compactMap { block -> String? in
            if case .text(let value) = block { value } else { nil }
        }
        #expect(texts == ["All checks are green."])

        history.append(Self.assistantMessage(from: turn3))
        history.append(ModelMessage(role: .user, blocks: [.text("Follow-up")]))
        _ = try await Self.assemble(client.stream(makeRequest(history), session: session))
        let turn4Body = try transport.recorded(path: "/v1internal:streamGenerateContent")[3].jsonBody()
        let turn3Parts = turn4Body["request"]["contents"].array?[5]["parts"].array ?? []
        #expect(turn3Parts.first?["text"].string == "All checks are green.")
        #expect(turn3Parts.first?["thoughtSignature"].string == "bmVvbi10ZXh0LXNpZ25hdHVyZS0z")
        let anthropicCleaned = AnthropicRequestEncoder.withoutForeignReasoning(history)
        let hasTextSig = anthropicCleaned.flatMap(\.blocks)
            .contains {
                if case .thinking(_, let sig) = $0 { sig.contains("bmVvbi10ZXh0LXNpZ25hdHVyZS0z") } else { false }
            }
        #expect(!hasTextSig)
        #expect(transport.recorded(path: "/v1internal:writeTrajectoryAcls").count == 1)
        for request in transport.recorded { Self.verifyWireHeaders(request) }
        #expect(transport.isFullyConsumed)
    }
}
