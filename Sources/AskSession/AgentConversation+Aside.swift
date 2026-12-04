internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import Synchronization

/// `/btw QUESTION` (roadmap 0194): asked at once, during a turn too, answered over the conversation so far in a block of its own colour,
/// and never added to the conversation.
extension AgentConversation {
    func aside(_ question: String, update: @Sendable (ConversationUpdate) -> Void) async {
        await runAside(
            question,
            tree: { session.withLock { $0?.tree } },
            loop: { try agentLoop() },
            statusUpdate: update,
            replyUpdate: update
        )
    }

    func runAside(
        _ question: String,
        tree: () -> SessionTree?,
        loop makeLoop: () async throws -> AgentLoop,
        statusUpdate: @Sendable (ConversationUpdate) -> Void,
        replyUpdate: @Sendable (ConversationUpdate) -> Void
    ) async {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            replyUpdate(
                .notice("Usage: /btw QUESTION asks beside the conversation, which it does not join.", isError: true)
            )
            return
        }
        let id = "btw-" + UUID().uuidString
        replyUpdate(.asideStarted(id: id, question: question))
        do {
            let loop = try await makeLoop()
            let (answer, spent) = try await loop.aside(question, over: tree())
            usage.withLock { $0.addBeside(spent) }
            statusUpdate(.status(usage.withLock { $0.compact }))
            let shown = answer.allSatisfy(\.isWhitespace) ? "The model gave no answer in text." : answer
            replyUpdate(
                .asideFinished(
                    id: id,
                    answer.allSatisfy(\.isWhitespace) ? .failed("no answer") : .succeeded,
                    answer: shown
                )
            )
        } catch {
            replyUpdate(.asideFinished(id: id, .failed("failed"), answer: "The aside could not be answered: \(error)"))
        }
    }
}
