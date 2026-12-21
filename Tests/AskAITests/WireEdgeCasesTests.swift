import AemiJSON
import Foundation
import Testing

@testable import AskAI

@Suite("Provider wire edge cases across Agy, Copilot, and header merging")
struct WireEdgeCasesTests {
    @Test func `AgyClient refuses invalid thinking before ACL call and propagates explicit version to ACL`()
        async throws
    {
        let aclRoute = ReplayTransport.Route(
            "POST",
            host: "daily-cloudcode-pa.googleapis.com",
            path: "/v1internal:writeTrajectoryAcls"
        )
        let genRoute = ReplayTransport.Route(
            "POST",
            host: "daily-cloudcode-pa.googleapis.com",
            path: "/v1internal:streamGenerateContent",
            query: "alt=sse"
        )
        let sse =
            "data: {\"response\":{\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"text\":\"ok\"}]},\"finishReason\":\"STOP\"}],\"modelVersion\":\"gemini-4-neon\",\"responseId\":\"r1\"}}\n\n"
        let transport = ReplayTransport([
            (aclRoute, [.json("{}")]),
            (genRoute, [.sse(sse), .sse(sse)])
        ])
        let conversation = AgyConversation(writesACL: true)
        let client = AgyClient(transport: transport, conversation: conversation)
        let session = AgySession(accessToken: "test-access-token", projectID: "proj")

        // Unsupported thinking (.disabled) fails before any network call or turn/ACL mutation.
        let invalid = ModelRequest(
            model: "gemini-4-neon-medium",
            maxTokens: 100,
            systemPrompt: [],
            messages: [ModelMessage(role: .user, blocks: [.text("hi")])],
            tools: [],
            thinking: .disabled
        )
        await #expect(throws: ThinkingError.self) {
            for try await _ in client.stream(invalid, session: session, version: "1.6.0") {}
        }
        #expect(transport.recorded.isEmpty)

        // Valid Turn 1 fires ACL with explicit version 1.6.0, then Turn 2 switches to Claude and marks labels.
        let turn1 = ModelRequest(
            model: "gemini-4-neon-medium",
            maxTokens: 100,
            systemPrompt: [],
            messages: [ModelMessage(role: .user, blocks: [.text("hi")])],
            tools: []
        )
        for try await _ in client.stream(turn1, session: session, version: "1.6.0") {}
        let turn2 = ModelRequest(
            model: "claude-sonnet-5-5-high",
            maxTokens: 100,
            systemPrompt: [],
            messages: [ModelMessage(role: .user, blocks: [.text("follow-up")])],
            tools: []
        )
        for try await _ in client.stream(turn2, session: session, version: "1.6.0") {}

        let aclReq = try #require(transport.recorded(path: "/v1internal:writeTrajectoryAcls").first)
        #expect(aclReq.header("user-agent") == AgyCloud.userAgent(version: "1.6.0"))
        let genReqs = transport.recorded(path: "/v1internal:streamGenerateContent")
        let labels2 = try genReqs[1].jsonBody()["request"]["labels"]
        #expect(labels2["used_claude"].string == "true")
        #expect(labels2["used_non_gemini_model"].string == "true")
        #expect(transport.isFullyConsumed)
    }

    @Test func `AgyStreamDecoder handles late modelVersion, whitespace signature, and standalone signature parts`()
        throws
    {
        var decoder = AgyStreamDecoder()
        var events: [ModelEvent] = []
        try decoder.decode(
            SSEEvent(
                data: Array(
                    #"{"response":{"candidates":[{"content":{"role":"model","parts":[{"text":"   ","thoughtSignature":"orphan"}]}}]}}"#
                        .utf8
                )
            ),
            into: &events
        )
        try decoder.decode(
            SSEEvent(
                data: Array(
                    #"{"response":{"modelVersion":"gemini-4-neon","candidates":[{"content":{"role":"model","parts":[{"text":"hello"}]}}]}}"#
                        .utf8
                )
            ),
            into: &events
        )
        try decoder.decode(
            SSEEvent(
                data: Array(
                    #"{"response":{"candidates":[{"content":{"role":"model","parts":[{"thoughtSignature":"sig-final"}]},"finishReason":"STOP"}]}}"#
                        .utf8
                )
            ),
            into: &events
        )
        try decoder.finish(into: &events)

        let signatures = events.compactMap { event -> String? in
            if case .signatureDelta(_, let sig) = event { return sig }
            return nil
        }
        #expect(signatures.count == 1)
        #expect(signatures[0].contains("gemini/gemini-neon/text"))
        #expect(signatures[0].contains("sig-final"))
    }

    @Test func `AgyToolSchema resolves local refs, maps oneOf and multi-type unions, and keeps non-string enums clean`()
        throws
    {
        let raw = #"""
            {
              "type": "object",
              "$defs": { "Item": { "type": "string", "minLength": 1 } },
              "properties": {
                "item": { "$ref": "#/$defs/Item" },
                "choice": { "oneOf": [{ "type": "string" }, { "type": "integer" }] },
                "dual": { "type": ["string", "integer", "null"] },
                "nums": { "enum": [1, 2, 3] }
              }
            }
            """#
        var writer = JSONStreamWriter()
        AgyToolSchema.write(try JSONObject(validating: Array(raw.utf8)), into: &writer)
        let parsed = try AemiJSON.parse(writer.finish()).root
        #expect(parsed["properties"]["item"]["type"].string == "STRING")
        #expect(parsed["properties"]["choice"]["anyOf"].array?.count == 2)
        #expect(parsed["properties"]["dual"]["anyOf"].array?.count == 2)
        #expect(parsed["properties"]["dual"]["nullable"].bool == true)
        #expect(parsed["properties"]["nums"]["type"].string == nil)
    }

    @Test func `Copilot treats image-only user turns as user-initiated and preserves Retry-After on 429`() async throws
    {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-copilot-edge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = CredentialFile(url: dir.appending(path: "credentials.json"), lockWait: .milliseconds(50))
        try file.saveCopilot(
            CopilotCredentials(
                githubToken: "gho_edge",
                accessToken: "tid=edge",
                expiresAt: Date().timeIntervalSince1970 + 3_600,
                apiURL: CopilotProtocol.defaultAPI,
                machineID: String(repeating: "c", count: 64),
                deviceID: "00000000-0000-4000-8000-000000000077"
            )
        )
        let catalogJSON =
            #"{"data":[{"id":"gpt-chat","model_picker_enabled":true,"supported_endpoints":["/chat/completions"],"capabilities":{"type":"chat","supports":{"tool_calls":true,"streaming":true,"vision":true}}}]}"#
        let transport = ReplayTransport([
            (ReplayTransport.Route("GET", host: "api.githubcopilot.com", path: "/models"), [.json(catalogJSON)]),
            (
                ReplayTransport.Route("POST", host: "api.githubcopilot.com", path: "/chat/completions"),
                [.json(#"{"error":"rate limited"}"#, status: 429, headers: ["Retry-After": "12"])]
            )
        ])
        let client = CopilotClient(file: file, transport: transport)
        let imageBlock = RequestBlock.image(ImagePart(mediaType: "image/png", data: [0x89, 0x50]))
        let request = ModelRequest(
            model: "gpt-chat",
            maxTokens: 100,
            systemPrompt: [],
            messages: [ModelMessage(role: .user, blocks: [imageBlock])],
            tools: []
        )
        do {
            for try await _ in client.stream(request) {}
            Issue.record("expected HTTP 429 error")
        } catch let error as OpenAICompatibleError {
            if case .status(let code, _, let retryAfter) = error {
                #expect(code == 429)
                #expect(retryAfter == 12)
            } else {
                Issue.record("unexpected error case: \(error)")
            }
        }
        let sent = try #require(transport.recorded(path: "/chat/completions").first)
        #expect(sent.header("x-initiator") == "user")
        #expect(sent.header("x-interaction-type") == "conversation-user")
        #expect(sent.header("copilot-vision-request") == "true")
    }

    @Test func `ProviderSettings header merge and ProviderModelCatalog deduplicate case-insensitively`() async throws {
        let merged = ProviderSettings.mergeHeaders(
            preset: ["user-agent": "preset-agent"],
            configured: ["User-Agent": "custom-agent"]
        )
        #expect(merged.count == 1)
        #expect(merged["User-Agent"] == "custom-agent")

        let route = ReplayTransport.Route("GET", host: "api.mistral.ai", path: "/v1/models")
        let transport = ReplayTransport([(route, [.json(#"{"data":[{"id":"m1"}]}"#)])])
        let catalog = ProviderModelCatalog(
            name: "mistral",
            baseURL: URL.constant("https://api.mistral.ai/v1"),
            apiKey: "key",
            headers: ["Accept": "application/json", "User-Agent": "custom-agent"],
            cache: nil,
            transport: transport
        )
        _ = try await catalog.models(now: 1_000)
        let req = try #require(transport.recorded(path: "/v1/models").first)
        #expect(req.headers("accept") == ["application/json"])
        #expect(req.headers("user-agent") == ["custom-agent"])
        #expect(req.header("accept-encoding") == "gzip")
    }
}
