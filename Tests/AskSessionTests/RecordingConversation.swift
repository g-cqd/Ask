internal import AskAI
internal import AskTools
internal import Foundation
internal import Synchronization

@testable internal import AskAgentCore
@testable import AskSession

/// A conversation whose provider answers every request "done" at once and keeps each request: what a thread's model was sent
/// is read back, and a thread's run ends by itself.
enum RecordingConversation {
    /// Every request the provider was sent, in order.
    final class Requests: Sendable {
        private let all = Mutex<[ModelRequest]>([])
        func add(_ request: ModelRequest) { all.withLock { $0.append(request) } }
        var sent: [ModelRequest] { all.withLock { $0 } }
    }

    private struct Provider: ModelProvider {
        let requests: Requests
        func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
            requests.add(request)
            let model = request.model
            return AsyncThrowingStream { continuation in
                continuation.yield(.messageStarted(id: "m", model: model, usage: TokenUsage()))
                continuation.yield(.blockStarted(index: 0, .text))
                continuation.yield(.textDelta(index: 0, "done"))
                continuation.yield(.blockStopped(index: 0))
                continuation.yield(.messageDelta(stopReason: .endTurn, usage: TokenUsage()))
                continuation.yield(.messageStopped)
                continuation.finish()
            }
        }
    }

    /// The text of a request's last user message.
    static func lastUserText(_ request: ModelRequest) -> String {
        guard let message = request.messages.last(where: { $0.role == .user }) else { return "" }
        return message.blocks.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    static func fixture(_ requests: Requests) async throws -> ConversationFixture {
        try await ConversationFixture { settings, hooks in
            AgentLoop(
                provider: Provider(requests: requests),
                tools: try ToolRegistry([]),
                settings: AgentSettings(
                    model: settings.model.model,
                    maximumTokens: 256,
                    systemPrompt: [],
                    maximumTurns: 4
                ),
                context: ToolContext(workingDirectory: settings.workspace),
                hooks: hooks.extraHooks
            )
        }
    }

    /// Main's conversation with a request of its own, and a thread started from it on `task`, run to its end.
    static func threadStarted(_ task: String, _ requests: Requests) async throws -> (ConversationFixture, String) {
        let fixture = try await fixture(requests)
        let main = try fixture.newSession()
        _ = try main.append(.user("rewrite the parser"))
        let answer = AssembledResponse(
            id: "r",
            model: "m",
            blocks: [.text("on it")],
            stopReason: .endTurn,
            usage: TokenUsage(),
            unrecognized: []
        )
        _ = try main.append(.response(answer))
        fixture.conversation.session.withLock { $0 = main }
        await fixture.conversation.startThread(task, update: fixture.update)
        let name = "thread-1"
        await fixture.conversation.threads.thread(name)?.task?.value
        return (fixture, name)
    }
}
