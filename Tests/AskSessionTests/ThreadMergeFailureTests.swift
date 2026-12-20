internal import AskAI
internal import AskTUI
internal import AskTools
internal import Foundation
internal import Synchronization
internal import Testing

@testable internal import AskAgentCore
@testable import AskSession

/// Regression tests verifying that `/merge` / `/close` always closes a thread even when the summary model
/// errors (with retryable or fatal failures) or stalls mid-summary.
@Suite("Thread merge closes cleanly when summary fails or stalls")
struct ThreadMergeFailureTests {
    private struct RetryableModelFailure: Error, RetryAdvice, CustomStringConvertible {
        let isRetryable = true
        let isContextOverflow = false
        let retryAfter: Duration? = .seconds(60)
        var description: String { "simulated 503 during summary" }
    }

    private final class FailingProvider: ModelProvider {
        let attempts = Mutex(0)
        let error: any Error
        init(error: any Error) { self.error = error }
        func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
            attempts.withLock { $0 += 1 }
            let err = error
            return AsyncThrowingStream { $0.finish(throwing: err) }
        }
    }

    private final class GateProvider: ModelProvider {
        private let started: AsyncStream<Void>.Continuation
        init(started: AsyncStream<Void>.Continuation) { self.started = started }
        func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
            let started = started
            return AsyncThrowingStream { continuation in
                started.yield()
                started.finish()
                continuation.onTermination = { _ in }
            }
        }
    }

    private static func response(_ text: String) -> AssembledResponse {
        AssembledResponse(
            id: "r",
            model: "m",
            blocks: [.text(text)],
            stopReason: .endTurn,
            usage: TokenUsage(),
            unrecognized: []
        )
    }

    @Test func `merge closes the thread immediately with its last reply when the summary model errors`() async throws {
        let provider = FailingProvider(error: RetryableModelFailure())
        let fixture = try await ConversationFixture { settings, hooks in
            AgentLoop(
                provider: provider,
                tools: try ToolRegistry([]),
                settings: AgentSettings(
                    model: settings.model.model,
                    maximumTokens: 256,
                    systemPrompt: [],
                    maximumTurns: 4
                ),
                context: ToolContext(workingDirectory: settings.workspace),
                retry: RetryPolicy(
                    maximumAttempts: 5,
                    baseDelay: .seconds(30),
                    maximumDelay: .seconds(60),
                    maximumRequestedDelay: .seconds(60)
                ),
                hooks: hooks.extraHooks
            )
        }
        let main = try fixture.newSession()
        fixture.conversation.session.withLock { $0 = main }
        let child = try fixture.newSession()
        _ = try child.append(.user("check this"))
        _ = try child.append(.response(Self.response("final thread finding")))
        let id = fixture.conversation.threads.add(prompt: "check this", recorder: child)
        fixture.conversation.threads.ended(id, as: .done)

        await fixture.conversation.mergeNow(id, update: fixture.update)

        #expect(fixture.conversation.threads.thread(id)?.state == .merged)
        #expect(provider.attempts.withLock { $0 } == 1, "merge summary must not stall on retry backoff")
        let mergedBlock = fixture.updates.first {
            if case .threadMerged(_, id, _, let summary) = $0 { return summary.contains("final thread finding") }
            return false
        }
        #expect(mergedBlock != nil, "thread must still deliver its last reply and close as merged")
        #expect(
            fixture.updates.contains {
                if case .thread(id, .notice(let text, true)) = $0 {
                    return text.contains("could not write its summary")
                }
                return false
            }
        )
    }

    @Test func `re-issuing /close while a summary is stalled cancels it and closes the thread immediately`()
        async throws
    {
        let (enteredStream, entered) = AsyncStream<Void>.makeStream()
        let provider = GateProvider(started: entered)
        let fixture = try await ConversationFixture { settings, hooks in
            AgentLoop(
                provider: provider,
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
        let main = try fixture.newSession()
        fixture.conversation.session.withLock { $0 = main }
        let child = try fixture.newSession()
        _ = try child.append(.user("hang test"))
        _ = try child.append(.response(Self.response("saved thread answer")))
        let id = fixture.conversation.threads.add(prompt: "hang test", recorder: child)
        fixture.conversation.threads.ended(id, as: .done)

        let firstMerge = Task { await fixture.conversation.mergeNow(id, update: fixture.update) }
        var iterator = enteredStream.makeAsyncIterator()
        _ = await iterator.next()

        // Re-issuing /close or /merge must cancel the stalled summary and close the thread immediately.
        await fixture.conversation.mergeNow(id, update: fixture.update)
        await firstMerge.value

        #expect(fixture.conversation.threads.thread(id)?.state == .merged)
        let mergedBlocks = fixture.updates.filter {
            if case .threadMerged(_, id, _, let summary) = $0 { return summary.contains("saved thread answer") }
            return false
        }
        #expect(mergedBlocks.count == 1, "thread must merge exactly once with its last reply")
    }
}
