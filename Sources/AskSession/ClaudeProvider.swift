internal import AemiJSON
internal import AskAI
internal import AskAgentCore
internal import AskTools
internal import Foundation

/// Adapts the Anthropic client to the loop, resolving auth per request so a long run survives a refresh.
struct ClaudeProvider: ModelProvider {
    let client: AnthropicClient
    let auth: @Sendable () async throws -> AnthropicClient.Auth
    let versions: ClaudeVersions?

    init(
        client: AnthropicClient,
        auth: @escaping @Sendable () async throws -> AnthropicClient.Auth,
        versions: ClaudeVersions? = nil
    ) {
        self.client = client
        self.auth = auth
        self.versions = versions
    }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let (client, auth, versions) = (client, auth, versions)
        return ModelStream.after {
            let now = Date().timeIntervalSince1970
            let auth = try await auth()
            let version = await versions?.current(now: now) ?? ClaudeVersions.known
            return client.stream(request, auth: auth, version: version)
        }
    }
}
