internal import AemiJSON
internal import AskCore
internal import Foundation
internal import Testing

@testable import AskAI

/// Security and protocol tests for the Mistral Vibe OIDC subscription connector (`mistral-vibe`),
/// covering OIDC discovery validation, PKCE + loopback/paste parsing, ID token claim + proactive
/// refresh safety-margin validation, tenant header allowlisting, rotating refresh, and Vibe request
/// attribution metadata (`call_source: vibe_code`). Zero network traffic.
@Suite("Mistral Vibe OIDC subscription sign-in, refresh, tenant headers, and attribution")
struct MistralVibeOIDCTests {
    private static let epoch: Double = 1_893_456_000
    private static let discoveryJSON = """
        {"issuer":"https://auth.mistral.ai","authorization_endpoint":"https://auth.mistral.ai/oauth2/auth","token_endpoint":"https://auth.mistral.ai/oauth2/token"}
        """

    private static func makeJWT(_ claims: [String: Any]) throws -> String {
        let header = Base64URL.encode(Array(#"{"alg":"RS256","typ":"JWT"}"#.utf8))
        let data = try JSONSerialization.data(withJSONObject: claims)
        let payload = Base64URL.encode(Array(data))
        return "\(header).\(payload).sig"
    }

    @Test func `OIDC discovery rejects foreign origins and encoded traversal`() async throws {
        #expect(MistralVibeOAuth.validatedIssuerURL("https://auth.mistral.ai/oauth2/token") != nil)
        #expect(MistralVibeOAuth.validatedIssuerURL("https://auth.mistral.ai/oauth2/%2e%2e/evil") == nil)
        #expect(MistralVibeOAuth.validatedIssuerURL("https://evil.example/oauth2/token") == nil)
        #expect(MistralVibeOAuth.validatedIssuerURL("http://auth.mistral.ai/oauth2/token") == nil)
    }

    @Test func `pasted callback parser enforces single code/state, exact origin, and rejects errors`() {
        let base = "http://127.0.0.1:8766/callback"
        #expect(
            MistralVibeOAuth.authorizationCode(fromPasted: "\(base)?code=abc123&state=st1", expectedState: "st1")
                == "abc123"
        )
        #expect(
            MistralVibeOAuth.authorizationCode(fromPasted: "\(base)?code=a&code=b&state=st1", expectedState: "st1")
                == nil
        )
        #expect(
            MistralVibeOAuth.authorizationCode(fromPasted: "\(base)?code=a&state=wrong", expectedState: "st1") == nil
        )
        #expect(
            MistralVibeOAuth.authorizationCode(
                fromPasted: "\(base)?error=access_denied&state=st1",
                expectedState: "st1"
            ) == nil
        )
        #expect(
            MistralVibeOAuth.authorizationCode(
                fromPasted: "https://evil.example/callback?code=a&state=st1",
                expectedState: "st1"
            ) == nil
        )
    }

    @Test func `ID token validation checks iss, aud, nonce, expiry, and applies proactive safety margin`() throws {
        let valid = try Self.makeJWT([
            "iss": MistralVibeProtocol.issuer,
            "aud": MistralVibeProtocol.clientID,
            "sub": "user-sub-1",
            "nonce": "nonce-1",
            "email": "user@example.test",
            "exp": Self.epoch + 3600
        ])
        let verified = try MistralVibeOAuth.validateIDToken(valid, expectedNonce: "nonce-1", now: Self.epoch)
        #expect(verified.subject == "user-sub-1")
        #expect(verified.email == "user@example.test")
        // 3600s remaining -> safety margin = min(300s, 10% = 360s) = 300s
        #expect(verified.expiresAt == Self.epoch + 3300)

        let expired = try Self.makeJWT([
            "iss": MistralVibeProtocol.issuer, "aud": MistralVibeProtocol.clientID,
            "sub": "u", "nonce": "n", "exp": Self.epoch
        ])
        #expect(throws: SignInError.self) {
            _ = try MistralVibeOAuth.validateIDToken(expired, expectedNonce: "n", now: Self.epoch)
        }
        #expect(throws: SignInError.self) {
            _ = try MistralVibeOAuth.validateIDToken(valid, expectedNonce: "wrong-nonce", now: Self.epoch)
        }
    }

    @Test func `full exchange, tenant validation, and refresh rotation reject CRLF/malformed tenant IDs`() async throws
    {
        let idToken = try Self.makeJWT([
            "iss": MistralVibeProtocol.issuer,
            "aud": MistralVibeProtocol.clientID,
            "sub": "sub-42",
            "nonce": "nonce-42",
            "exp": Self.epoch + 3600
        ])
        let freshToken = try Self.makeJWT([
            "iss": MistralVibeProtocol.issuer,
            "aud": MistralVibeProtocol.clientID,
            "sub": "sub-42",
            "exp": Self.epoch + 7200
        ])
        let transport = SequencedTransport([
            .json(200, Self.discoveryJSON),
            .json(
                200,
                #"{"id_token":"\#(idToken)","access_token":"acc-1","refresh_token":"ref-1","token_type":"Bearer","expires_in":3600}"#
            ),
            // First workspace has CRLF injection and must be skipped; second is valid.
            .json(
                200,
                #"{"workspaces":[{"id":"ws\r\nX-Inject: 1","organization_id":"org_1"},{"id":"ws_ok","organization_id":"org_ok"}]}"#
            ),
            .json(200, Self.discoveryJSON),
            .json(
                200,
                #"{"id_token":"\#(freshToken)","access_token":"acc-2","refresh_token":"ref-2","token_type":"Bearer","expires_in":7200}"#
            )
        ])
        let client = MistralVibeAuthClient(transport: transport)
        let endpoints = try await client.discoverEndpoints()
        let cred = try await client.exchange(
            endpoints: endpoints,
            code: "code-1",
            verifier: "verifier-1",
            nonce: "nonce-42",
            now: Self.epoch
        )
        #expect(cred.organizationID == "org_ok")
        #expect(cred.workspaceID == "ws_ok")
        #expect(cred.refreshToken == "ref-1")

        let refreshed = try await client.refresh(cred, now: Self.epoch + 3400)
        #expect(refreshed.accessToken == freshToken)
        #expect(refreshed.refreshToken == "ref-2")
        #expect(refreshed.organizationID == "org_ok")
        #expect(refreshed.workspaceID == "ws_ok")
    }

    @Test func `attribution classifies main_call vs secondary_call and OpenAIRequestEncoder serializes metadata`()
        throws
    {
        let firstTurn = [ModelMessage(role: .user, blocks: [.text("hello")])]
        let toolTurn = [
            ModelMessage(role: .user, blocks: [.text("hello")]),
            ModelMessage(
                role: .assistant,
                blocks: [.toolCall(id: "c1", name: "read", input: try JSONObject(validating: Array("{}".utf8)))]
            ),
            ModelMessage(role: .user, blocks: [.toolResult(id: "c1", content: "ok", isError: false)])
        ]
        #expect(MistralVibeAttribution.callType(for: firstTurn) == "main_call")
        #expect(MistralVibeAttribution.callType(for: toolTurn) == "secondary_call")

        let meta = MistralVibeAttribution.metadata(
            sessionID: "sess-1",
            messages: firstTurn,
            version: "3.2.1",
            environment: ["TERM_PROGRAM": "ghostty"],
            osVersion: "15.4.0"
        )
        #expect(meta["call_source"] == "vibe_code")
        #expect(meta["host_kind"] == "local")
        #expect(meta["terminal_emulator"] == "ghostty")
        #expect(meta["version"] == "3.2.1")

        let req = ModelRequest(
            model: "mistral-large-4",
            maxTokens: 1024,
            systemPrompt: ["sys"],
            messages: firstTurn,
            tools: []
        )
        let body = OpenAIRequestEncoder.encode(req, metadata: meta)
        let root = try AemiJSON.parse(body).root
        #expect(root["metadata"]["call_source"].string == "vibe_code")
        #expect(root["metadata"]["session_id"].string == "sess-1")
    }
}
