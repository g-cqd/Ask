internal import AskTUI
internal import Testing

@testable internal import AskAgentCore
@testable import AskSession

/// A thread starts with a copy of its parent's conversation and its task last. Its model took the requests before its task for
/// its own, and its summary on merging reported the whole history (owner, 2026-12-07): it is told what is background, and
/// its summary is bounded to its own work.
@Suite("A thread knows its task from its parent's history, and summarizes only its own work")
struct ThreadScopeTests {
    @Test func `a thread's first message carries its scope after its task, and the screen shows the task alone`()
        async throws
    {
        let requests = RecordingConversation.Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", requests)
        let first = try #require(requests.sent.first)
        let sent = RecordingConversation.lastUserText(first)
        #expect(sent.hasPrefix("check the tests"))
        #expect(sent.contains(ThreadScope.marker))
        #expect(sent.contains("You are \(name), a thread started from the main conversation"))
        #expect(sent.contains("not yours to do"))
        #expect(SkillInvocation.shown(sent) == "check the tests", "a replay shows the task alone")
        let shownInLane = fixture.updates.contains { update in
            guard case .thread(let id, .systemPrompt(let text)) = update else { return false }
            return id == name && text == "check the tests"
        }
        #expect(shownInLane, "the lane shows the task alone")
    }

    @Test func `a thread's summary is bounded to its own work, from its task on`() async throws {
        let requests = RecordingConversation.Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", requests)
        let before = requests.sent.count
        await fixture.conversation.mergeNow(name, update: fixture.update)
        let merge = try #require(requests.sent.dropFirst(before).first)
        let asked = RecordingConversation.lastUserText(merge)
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
