internal import AskAI
internal import AskAgentCore

/// Adapts ``MistralVibeClient`` (OIDC ID token + tenant headers + Vibe attribution metadata) to the agent loop.
struct MistralVibeProvider: ModelProvider {
    let client: MistralVibeClient
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> { client.stream(request) }
}
