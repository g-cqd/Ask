internal import Foundation
internal import Testing

@testable import AskAI

/// Offline tests for AWS Bedrock Converse Stream (SigV4 + EventStream binary framing + CRC),
/// Google Vertex AI validation, Generic RFC 8414 OIDC, and Local loopback inference discovery.
@Suite("Cloud adapters, Generic OIDC, and Loopback discovery")
struct CloudAndOIDCConnectorsTests {
    private static func sampleRequest(model: String = "test-model") -> ModelRequest {
        ModelRequest(
            model: model,
            maxTokens: 2048,
            systemPrompt: ["Be concise."],
            messages: [ModelMessage(role: .user, blocks: [.text("hello")])],
            tools: []
        )
    }

    @Test func `AWS SigV4 matches canonical signing format and Bedrock EventStream decodes frames with CRC checks`()
        async throws
    {
        let creds = AWSSigV4.Credentials(
            accessKeyID: "AKIAIOSFODNN7EXAMPLE",
            secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            sessionToken: "sess-tok"
        )
        let fixedDate = Date(timeIntervalSince1970: 1_440_938_160)
        let signed = AWSSigV4.sign(
            AWSSigV4.Request(
                method: "POST",
                url: URL.constant(
                    "https://bedrock-runtime.us-east-1.amazonaws.com/model/anthropic.claude-3/converse-stream"
                ),
                headers: [("content-type", "application/json")],
                body: Array("{}".utf8)
            ),
            region: "us-east-1",
            service: "bedrock",
            credentials: creds,
            date: fixedDate
        )
        let auth = try #require(signed.first { $0.name == "authorization" }?.value)
        #expect(
            auth.hasPrefix("AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20150830/us-east-1/bedrock/aws4_request,")
        )
        #expect(signed.contains { $0.name == "x-amz-date" && $0.value == "20150830T123600Z" })
        #expect(signed.contains { $0.name == "x-amz-security-token" && $0.value == "sess-tok" })

        var streamBytes: [UInt8] = []
        streamBytes += AWSEventStreamDecoder.encode(
            headers: [(":message-type", "event"), (":event-type", "messageStart")],
            payload: Array(#"{"role":"assistant"}"#.utf8)
        )
        streamBytes += AWSEventStreamDecoder.encode(
            headers: [(":message-type", "event"), (":event-type", "contentBlockStart")],
            payload: Array(#"{"contentBlockIndex":0,"start":{}}"#.utf8)
        )
        streamBytes += AWSEventStreamDecoder.encode(
            headers: [(":message-type", "event"), (":event-type", "contentBlockDelta")],
            payload: Array(#"{"contentBlockIndex":0,"delta":{"text":"bedrock-ok"}}"#.utf8)
        )
        streamBytes += AWSEventStreamDecoder.encode(
            headers: [(":message-type", "event"), (":event-type", "contentBlockStop")],
            payload: Array(#"{"contentBlockIndex":0}"#.utf8)
        )
        streamBytes += AWSEventStreamDecoder.encode(
            headers: [(":message-type", "event"), (":event-type", "messageStop")],
            payload: Array(#"{"stopReason":"end_turn"}"#.utf8)
        )
        streamBytes += AWSEventStreamDecoder.encode(
            headers: [(":message-type", "event"), (":event-type", "metadata")],
            payload: Array(#"{"usage":{"inputTokens":12,"outputTokens":3}}"#.utf8)
        )

        let transport = SequencedTransport([.bytes(200, streamBytes)])
        let client = BedrockConverseClient(transport: transport, region: "us-east-1", credentials: creds)
        var text = ""
        var usage = TokenUsage()
        for try await ev in client.stream(Self.sampleRequest(model: "anthropic.claude-3")) {
            if case .textDelta(_, let d) = ev { text += d }
            if case .messageDelta(_, let u) = ev { usage = u }
        }
        #expect(text == "bedrock-ok")
        #expect(usage.input == 12 && usage.output == 3)

        var bad = streamBytes
        bad[bad.count - 1] ^= 0xFF
        var decoder = AWSEventStreamDecoder()
        #expect(throws: AWSEventStreamDecoder.Failure.crcMismatch) {
            _ = try decoder.feed(bad)
        }
    }

    @Test func `Vertex AI validates region and project IDs against injection`() {
        #expect(ProviderSettings.isValidCloudRegion("us-east5"))
        #expect(ProviderSettings.isValidCloudRegion("global"))
        #expect(!ProviderSettings.isValidCloudRegion("us-east1.evil.com#"))
        #expect(VertexAIClient.isValidProjectID("my-gcp-project-123"))
        #expect(!VertexAIClient.isValidProjectID("../escape"))
    }

    @Test
    func `GenericOIDC discovers issuer-pinned endpoints, rejects traversal, and runs client-credentials & refresh`()
        async throws
    {
        #expect(
            GenericOIDCClient.validatedEndpoint("https://idp.example/oauth2/token", issuer: "https://idp.example")
                != nil
        )
        #expect(
            GenericOIDCClient.validatedEndpoint(
                "https://idp.example/oauth2/%2e%2e/evil",
                issuer: "https://idp.example"
            ) == nil
        )
        #expect(
            GenericOIDCClient.validatedEndpoint("https://other.example/oauth2/token", issuer: "https://idp.example")
                == nil
        )
        let transport = SequencedTransport([
            .json(
                200,
                #"{"issuer":"https://idp.example","authorization_endpoint":"https://idp.example/authorize","token_endpoint":"https://idp.example/token"}"#
            ),
            .json(
                200,
                #"{"access_token":"gw-tok-1","refresh_token":"gw-ref-1","token_type":"Bearer","expires_in":3600}"#
            ),
            .json(
                200,
                #"{"access_token":"gw-tok-2","refresh_token":"gw-ref-2","token_type":"Bearer","expires_in":3600}"#
            ),
            .json(
                200,
                #"{"access_token":"gw-pkce-1","refresh_token":"gw-pkce-ref","token_type":"Bearer","expires_in":3600}"#
            )
        ])
        let oidc = GenericOIDCClient(transport: transport)
        let cfg = GenericOIDCConfig(
            issuer: "https://idp.example",
            clientID: "cid-1",
            clientSecret: "csec-1",
            flow: .clientCredentials
        )
        let endpoints = try await oidc.discover(issuer: cfg.issuer)
        let first = try await oidc.clientCredentials(config: cfg, endpoints: endpoints, now: 10_000)
        #expect(first.token == "gw-tok-1")
        #expect(first.expiresAt == 13_300)
        let second = try await oidc.refresh(config: cfg, endpoints: endpoints, credentials: first, now: 13_400)
        #expect(second.token == "gw-tok-2")
        #expect(second.refreshToken == "gw-ref-2")
        let pkceURL = try oidc.authorizeURL(
            config: cfg,
            endpoints: endpoints,
            state: "st-1",
            nonce: "nc-1",
            challenge: "ch-1"
        )
        #expect(pkceURL.absoluteString.contains("code_challenge_method=S256"))
        let exchanged = try await oidc.exchangeCode(
            config: cfg,
            endpoints: endpoints,
            code: "auth-code-1",
            verifier: "ver-1",
            now: 14_000
        )
        #expect(exchanged.token == "gw-pkce-1")
    }

    @Test func `LocalInferenceDiscovery probes only 127.0.0.1 with zero credentials and parses Ollama + OpenAI shapes`()
        async throws
    {
        let transport = SequencedTransport([
            .json(200, #"{"models":[{"name":"qwen3:32b"},{"name":"../bad"}]}"#),
            .json(200, #"{"data":[{"id":"llama-3.3-70b"}]}"#)
        ])
        let discovery = LocalInferenceDiscovery(transport: transport)
        let found = await discovery.probe(targets: [
            .init(kind: "ollama", port: 11434, path: "/api/tags"),
            .init(kind: "lmstudio", port: 1234, path: "/v1/models")
        ])
        #expect(found.count == 2)
        #expect(found[0].models == ["qwen3:32b"])
        #expect(found[1].models == ["llama-3.3-70b"])
        for req in transport.sent {
            #expect(req.url.host == "127.0.0.1")
            #expect(!req.headers.contains { $0.name.lowercased() == "authorization" })
            #expect(req.allowsRedirects == false)
        }
    }
}
