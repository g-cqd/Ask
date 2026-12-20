internal import AemiJSON
internal import Foundation
internal import Testing

@testable import AskAI

/// Closed-loop local replay of `agy 1.6.1` `gemini-helium` multi-turn tool calling and model coalescing,
/// modeled directly on our `agy 1.6.1` mitmproxy capture — zero external network traffic.
///
/// Proves:
/// 1. `gemini-helium` / `gemini-helium-low` / `gemini-helium-tiered-xhigh` require `thoughtSignature` and
///    receive the documented sentinel when replaying an unsigned tool call from another model;
/// 2. When Cloud Code returns `modelVersion: "gemini-4-helium"` for a request to `"gemini-helium-low"`,
///    `AgyThoughtSignature.canonicalFamily(of:)` matches both sides (`gemini-helium`) so the genuine
///    `thoughtSignature` replays verbatim on turn 2;
/// 3. `AgyModelListing` coalesces `groupedModels`, ungrouped effort families, and redundant `-tiered-<effort>`
///    variants without duplicating family + effort rows in the default picker.
@Suite("Closed-loop agy 1.6.1 helium replay and Gemini model coalescing")
struct AgyHeliumClosedLoopTests {
    @Test func `gemini-helium requires signatures and matches modelVersion gemini-4-helium across turns`() async throws
    {
        #expect(AgyThoughtSignature.requiresSignature(model: "gemini-helium"))
        #expect(AgyThoughtSignature.requiresSignature(model: "gemini-helium-low"))
        #expect(AgyThoughtSignature.requiresSignature(model: "gemini-helium-tiered-xhigh"))
        #expect(!AgyThoughtSignature.requiresSignature(model: "gemini-pro"))
        #expect(!AgyThoughtSignature.requiresSignature(model: "gemini-2.4-flash"))
        #expect(AgyThoughtSignature.canonicalFamily(of: "gemini-4-helium") == "gemini-helium")
        #expect(AgyThoughtSignature.canonicalFamily(of: "gemini-helium-low") == "gemini-helium")
        #expect(AgyThoughtSignature.canonicalFamily(of: "gemini-helium-tiered-xhigh") == "gemini-helium")
        #expect(
            AgyThoughtSignature.scheme(model: "gemini-4-helium")
                == AgyThoughtSignature.scheme(model: "gemini-helium-low")
        )

        // Decode turn 1 SSE from Cloud Code (`modelVersion: "gemini-4-helium"`, functionCall + thoughtSignature).
        let sseTurn1 =
            "data: {\"response\":{\"modelVersion\":\"gemini-4-helium\",\"responseId\":\"resp-1\",\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"call_1\",\"name\":\"codemode\",\"args\":{\"code\":\"return 2\"}},\"thoughtSignature\":\"UkVBTF9IRUxJVU1fU0lH\"}]}}]}}\n\n"
            + "data: {\"response\":{\"modelVersion\":\"gemini-4-helium\",\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"text\":\"\"}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":100,\"candidatesTokenCount\":10,\"thoughtsTokenCount\":4,\"totalTokenCount\":114}}}\n\n"
        var sseDecoder = SSEDecoder()
        var frames: [SSEEvent] = []
        try sseDecoder.feed(Array(sseTurn1.utf8), into: &frames)
        var agyDecoder = AgyStreamDecoder()
        var events: [ModelEvent] = []
        var assembler = ResponseAssembler()
        for frame in frames { try agyDecoder.decode(frame, into: &events) }
        try agyDecoder.finish(into: &events)
        for event in events { try assembler.apply(event) }
        let assembled = try assembler.finish()

        // Convert assembled turn 1 into turn 2 history and encode a request for `gemini-helium-low`.
        let assistantBlocks: [RequestBlock] = assembled.blocks.compactMap { block -> RequestBlock? in
            switch block {
                case .text(let t): return .text(t)
                case .thinking(let t, let sig): return .thinking(text: t, signature: sig)
                case .toolCall(let id, let name, let input): return .toolCall(id: id, name: name, input: input)
                case .redactedThinking(let data): return .redactedThinking(data: data)
                case .unrecognized: return nil
            }
        }
        let turn2Request = ModelRequest(
            model: "gemini-helium",
            maxTokens: 16_384,
            systemPrompt: ["You are helpful."],
            messages: [
                ModelMessage(role: .user, blocks: [.text("Count files")]),
                ModelMessage(role: .assistant, blocks: assistantBlocks),
                ModelMessage(role: .user, blocks: [.toolResult(id: "call_1", content: "2", isError: false)])
            ],
            tools: [
                ToolDefinition(
                    name: "codemode",
                    description: "Run script",
                    inputSchema: try JSONObject(
                        validating: Array(#"{"type":"object","properties":{"code":{"type":"string"}}}"#.utf8)
                    )
                )
            ],
            thinking: .effort(.low)
        )
        let encoded = try AgyRequestEncoder.encode(turn2Request, project: "aicode-consumers", requestID: "agent/test/1")
        let root = try AemiJSON.parse(encoded).root
        #expect(root["model"].string == "gemini-helium-low")
        #expect(root["userAgent"].string == "antigravity")
        #expect(root["request"]["generationConfig"]["thinkingConfig"]["thinkingLevel"].string == "LOW")
        let contents = try #require(root["request"]["contents"].array)
        let modelParts = try #require(contents[1]["parts"].array)
        let firstCall = try #require(modelParts.first { $0["functionCall"].isObject })
        #expect(
            firstCall["thoughtSignature"].string == "UkVBTF9IRUxJVU1fU0lH",
            "genuine signature from modelVersion gemini-4-helium must replay verbatim on gemini-helium-low"
        )
    }

    @Test func `unsigned foreign tool call replayed to gemini-helium gets the sentinel instead of HTTP 400`() throws {
        let request = ModelRequest(
            model: "gemini-helium",
            maxTokens: 8_192,
            systemPrompt: ["System"],
            messages: [
                ModelMessage(role: .user, blocks: [.text("Run")]),
                ModelMessage(
                    role: .assistant,
                    blocks: [.toolCall(id: "c1", name: "codemode", input: try JSONObject(validating: Array("{}".utf8)))]
                ),
                ModelMessage(role: .user, blocks: [.toolResult(id: "c1", content: "ok", isError: false)])
            ],
            tools: [],
            thinking: .effort(.high)
        )
        let encoded = try AgyRequestEncoder.encode(request, project: "aicode-consumers", requestID: "agent/test/2")
        let root = try AemiJSON.parse(encoded).root
        #expect(root["model"].string == "gemini-helium-high")
        let contents = try #require(root["request"]["contents"].array)
        let parts = try #require(contents[1]["parts"].array)
        let firstCall = try #require(parts.first)
        #expect(firstCall["thoughtSignature"].string == AgyThoughtSignature.sentinel)
    }

    @Test
    func `model listing coalesces grouped, ungrouped, and tiered Gemini effort variants without duplicating rows`()
        async throws
    {
        let body = """
            {
              "defaultAgentModelId": "gemini-4-neon-high",
              "agentModelSorts": [{"groups": [{"modelIds": [
                "gemini-helium-high", "gemini-helium-xhigh", "gemini-helium-medium", "gemini-helium-low",
                "gemini-4-neon-high", "gemini-4-neon-low",
                "gemini-custom-low", "gemini-custom-high"
              ]}]}],
              "tieredModelIds": {
                "flash": ["gemini-helium-tiered-high"],
                "pro": ["gemini-helium-tiered-xhigh"]
              },
              "groupedModels": {
                "gemini-helium": {"supportedThinkingLevels": [
                  {"thinkingSuffix": "high"}, {"thinkingSuffix": "low"},
                  {"thinkingSuffix": "medium"}, {"thinkingSuffix": "xhigh"}
                ]},
                "gemini-4-neon": {"supportedThinkingLevels": [
                  {"thinkingSuffix": "low"}, {"thinkingSuffix": "high"}
                ]}
              },
              "models": {
                "gemini-helium-high": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-helium-xhigh": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-helium-medium": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-helium-low": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-helium-tiered-high": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-helium-tiered-xhigh": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-4-neon-high": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-4-neon-low": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 262144},
                "gemini-custom-low": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 65536},
                "gemini-custom-high": {"supportsThinking": true, "maxTokens": 1048576, "maxOutputTokens": 65536}
              }
            }
            """
        let list = try await AgyCloudClient(transport: SequencedTransport([.json(200, body)]))
            .models(accessToken: "access-test", project: "aicode-consumers")

        // Useful (default picker) models should contain ONLY deduplicated families, sorted in canonical effort order.
        let useful = list.models.filter { $0.unsuitable == nil }
        #expect(useful.map(\.id) == ["gemini-helium", "gemini-4-neon", "gemini-custom"])
        let helium = try #require(useful.first { $0.id == "gemini-helium" })
        #expect(helium.reasoningLevels == ["low", "medium", "high", "xhigh"])
        #expect(helium.defaultReasoningLevel == "high")

        // Explicit effort variants & tiered aliases stay in the catalog (for explicit `--model` / `--all`) with family metadata.
        let tiered = try #require(list.models.first { $0.id == "gemini-helium-tiered-high" })
        #expect(tiered.unsuitable == "effort variant of gemini-helium")
        #expect(tiered.reasoningLevels == ["low", "medium", "high", "xhigh"])
    }
}
