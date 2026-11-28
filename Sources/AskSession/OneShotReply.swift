internal import AemiRuntime
internal import AskAI
internal import AskAgentCore

/// One short request answered in text, with no tools and a time limit: a thread's name (roadmap 0195), a definition's model word
/// (roadmap 0063 phase 4). Nil when the model is slow, fails or says nothing.
enum OneShotReply {
    static func text(
        _ prompt: String,
        system: [String] = [],
        by provider: any ModelProvider,
        model: String,
        maxTokens: Int = 64,
        within limit: Duration
    ) async -> String? {
        try? await withTimeLimit(limit) {
            let request = ModelRequest(
                model: model,
                maxTokens: maxTokens,
                systemPrompt: system,
                messages: [ModelMessage(role: .user, blocks: [.text(prompt)])],
                tools: []
            )
            var text = ""
            do {
                for try await event in provider.stream(request) {
                    if case .textDelta(_, let delta) = event { text += delta }
                }
            } catch { return String?.none }
            return text.isEmpty ? nil : text
        }
    }
}
