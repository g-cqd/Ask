internal import AemiJSON
internal import Foundation
internal import Testing

@testable import AskAI

/// Offline replay & security tests for custom auth schemes, `OpenAICompat`, custom `anthropic-messages`,
/// native `google-generative-ai`, and Azure OpenAI deployment routing.
@Suite("Generic gateway adapters: auth schemes, OpenAI compat, Anthropic custom, Gemini native, Azure")
struct GenericConnectorsTests {
    private static func sampleRequest(model: String = "test-model") -> ModelRequest {
        ModelRequest(
            model: model,
            maxTokens: 2048,
            systemPrompt: ["Be concise."],
            messages: [ModelMessage(role: .user, blocks: [.text("hello")])],
            tools: []
        )
    }

    @Test func `auth schemes and OpenAICompat knobs encode accurately via providers.json`() throws {
        let json = """
            {
              "providers": {
                "gw": {
                  "api": "openai-completions",
                  "baseUrl": "https://gateway.example/v1",
                  "apiKey": "$GW_TOKEN",
                  "auth": { "type": "header", "header": "cf-aig-authorization" },
                  "compat": {
                    "maxTokensField": "max_completion_tokens",
                    "supportsUsageInStreaming": false,
                    "supportsDeveloperRole": true,
                    "supportsStore": true
                  },
                  "defaultModel": "m1"
                }
              }
            }
            """
        let settings = try ProviderSettings(decoding: Array(json.utf8))
        let resolved = try settings.resolve(provider: "gw", model: nil, environment: ["GW_TOKEN": "tok-1"])
        guard case .openAICompatible(_, let url, let key, let auth, let headers, let compat) = resolved.provider else {
            Issue.record("expected openAICompatible")
            return
        }
        #expect(auth == .header("cf-aig-authorization"))
        #expect(compat.maxTokensField == "max_completion_tokens")

        let exchange = OpenAIExchange(baseURL: url, apiKey: key, auth: auth, headers: headers, compat: compat)
        let http = try exchange.makeRequest(Self.sampleRequest(model: "m1"))
        let headerMap: [String: String] = Dictionary(
            http.headers.map { ($0.name, $0.value) },
            uniquingKeysWith: { _, last in last }
        )
        #expect(headerMap["cf-aig-authorization"] == "tok-1")
        #expect(headerMap["authorization"] == nil)

        let body = try AemiJSON.parse(http.body).root
        #expect(body["max_completion_tokens"].int == 2048)
        #expect(!body["max_tokens"].exists)
        #expect(!body["stream_options"].exists)
        #expect(body["store"].bool == false)
        let msgs = try #require(body["messages"].array)
        #expect(msgs.first?["role"].string == "developer")
    }

    @Test func `custom anthropic-messages endpoint routes to /v1/messages with x-api-key and anthropic-version`()
        async throws
    {
        let sse =
            "event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"model\":\"claude-custom\",\"usage\":{\"input_tokens\":10,\"output_tokens\":0}}}\n\n"
            + "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n"
            + "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"hi\"}}\n\n"
            + "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n"
            + "event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":1}}\n\n"
            + "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n"
        let transport = SequencedTransport([.bytes(200, Array(sse.utf8))])
        let client = CustomAnthropicClient(
            transport: transport,
            baseURL: URL.constant("https://proxy.example/anthropic"),
            apiKey: "sk-custom"
        )
        var text = ""
        for try await ev in client.stream(Self.sampleRequest(model: "claude-custom")) {
            if case .textDelta(_, let delta) = ev { text += delta }
        }
        #expect(text == "hi")
        let sent = try #require(transport.sent.first)
        #expect(sent.url.absoluteString == "https://proxy.example/anthropic/v1/messages")
        #expect(sent.headers.contains { $0.name == "x-api-key" && $0.value == "sk-custom" })
        #expect(sent.headers.contains { $0.name == "anthropic-version" && $0.value == "2023-06-01" })
    }

    @Test func `native google-generative-ai unwraps request and sends x-goog-api-key without Cloud Code labels`()
        throws
    {
        let exchange = GoogleGenerativeAIClient.Exchange(apiKey: "AIza-synthetic")
        let http = try exchange.makeRequest(Self.sampleRequest(model: "gemini-2.5-pro"))
        #expect(
            http.url.absoluteString
                == "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-pro:streamGenerateContent?alt=sse"
        )
        #expect(http.headers.contains { $0.name == "x-goog-api-key" && $0.value == "AIza-synthetic" })
        let root = try AemiJSON.parse(http.body).root
        #expect(root["contents"].isArray)
        #expect(!root["labels"].exists)
        #expect(!root["sessionId"].exists)
        #expect(!root["request"].exists)
    }

    @Test func `Azure OpenAI formats deployment URL, api-version, and rejects invalid api-version`() throws {
        let compURL = try AzureOpenAIClient.deploymentURL(
            baseURL: URL.constant("https://my-res.openai.azure.com"),
            deployment: "gpt-4o",
            apiVersion: "2024-10-21",
            responses: false
        )
        #expect(
            compURL.absoluteString
                == "https://my-res.openai.azure.com/openai/deployments/gpt-4o/chat/completions?api-version=2024-10-21"
        )
        let respURL = try AzureOpenAIClient.deploymentURL(
            baseURL: URL.constant("https://my-res.openai.azure.com"),
            deployment: "o3",
            apiVersion: "2025-03-01-preview",
            responses: true
        )
        #expect(
            respURL.absoluteString
                == "https://my-res.openai.azure.com/openai/v1/responses?api-version=2025-03-01-preview"
        )
        #expect(!AzureOpenAIClient.isValidAPIVersion("2024-10-21&evil=1"))
    }
}
