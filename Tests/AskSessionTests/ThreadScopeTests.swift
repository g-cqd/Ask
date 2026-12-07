internal import AskAI
internal import AskTUI
internal import AskTools
internal import Foundation
internal import Synchronization
internal import Testing

@testable internal import AskAgentCore
@testable import AskSession

/// A thread starts with a copy of its parent's conversation and its task last. Its model took the requests before its task for
/// its own, and its summary on merging reported the whole history (owner, 2026-12-07): it is told what is background, and
/// its summary is bounded to its own work.
@Suite("A thread knows its task from its parent's history, and summarizes only its own work")
struct ThreadScopeTests {
    /// Every request the provider was sent, in order.
    private final class Requests: Sendable {
        private let all = Mutex<[ModelRequest]>([])
        func add(_ request: ModelRequest) { all.withLock { $0.append(request) } }
        var sent: [ModelRequest] { all.withLock { $0 } }
    }

    private struct RecordingProvider: ModelProvider {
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
    private static func lastUserText(_ request: ModelRequest) -> String {
        guard let message = request.messages.last(where: { $0.role == .user }) else { return "" }
        return message.blocks.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    private static func fixture(_ requests: Requests) async throws -> ConversationFixture {
        try await ConversationFixture { settings, hooks in
            AgentLoop(
                provider: RecordingProvider(requests: requests),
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
    private static func threadStarted(_ task: String, _ requests: Requests) async throws -> (
        ConversationFixture, String
    ) {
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

    @Test func `a thread's first message carries its scope after its task, and the screen shows the task alone`()
        async throws
    {
        let requests = Requests()
        let (fixture, name) = try await Self.threadStarted("check the tests", requests)
        let first = try #require(requests.sent.first)
        let sent = Self.lastUserText(first)
        #expect(sent.hasPrefix("check the tests"))
        #expect(sent.contains(ThreadScope.marker))
        #expect(sent.contains("You are \(name), a thread started from the main conversation"))
        #expect(sent.contains("not yours to do"))
        #expect(SkillInvocation.shown(sent) == "check the tests", "a replay shows the task alone")
        let shownInLane = fixture.updates.contains { update in
            guard case .thread(let id, .userPrompt(let text)) = update else { return false }
            return id == name && text == "check the tests"
        }
        #expect(shownInLane, "the lane shows the task alone")
    }

    @Test func `a thread's summary is bounded to its own work, from its task on`() async throws {
        let requests = Requests()
        let (fixture, name) = try await Self.threadStarted("check the tests", requests)
        let before = requests.sent.count
        await fixture.conversation.mergeNow(name, update: fixture.update)
        let merge = try #require(requests.sent.dropFirst(before).first)
        let asked = Self.lastUserText(merge)
        #expect(asked.contains(AgentLoop.mergeInstruction))
        #expect(asked.contains("Summarize only this thread's own work"))
        #expect(asked.contains("«check the tests»"))
        #expect(fixture.conversation.threads.thread(name)?.state == RunnerInfo.State.merged)
    }

    @Test func `the boundary quotes a long task's beginning only`() {
        let task = String(repeating: "a", count: 400)
        let boundary = ThreadScope.summaryBoundary(task: task)
        #expect(boundary.contains("«" + String(repeating: "a", count: 160) + "…»"))
        #expect(!boundary.contains(String(repeating: "a", count: 161)))
    }

    @Test func `a thread forked from a thread is told which one`() {
        #expect(ThreadScope.note(name: "thread-2", parent: "thread-1").contains("started from the thread thread-1"))
        #expect(ThreadScope.note(name: "thread-2", parent: nil).contains("started from the main conversation"))
    }
}
