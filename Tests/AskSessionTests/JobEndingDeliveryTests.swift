internal import AskTUI
internal import AskTools
internal import Testing

@testable import AskSession

/// A job's end, once the table tells of it, goes to the conversation it was started for (owner, 2026-11-27): main's as its next
/// message, which starts a turn when none runs; a thread's to the thread; a thread that is gone's to main.
@Suite("A job's end reaches the conversation it was started for")
struct JobEndingDeliveryTests {
    @Test func `main's job's end is main's next message, and a gone thread's falls to main`() async throws {
        let fixture = try await ConversationFixture()
        fixture.conversation.deliver(
            JobEnding(job: "job-1", owner: nil, report: "[job-1 ended]"),
            update: fixture.update
        )
        fixture.conversation.deliver(
            JobEnding(job: "job-2", owner: "thread-9", report: "[job-2 ended]"),
            update: fixture.update
        )
        #expect(fixture.updates.contains(.submitPrompt("[job-1 ended]")))
        #expect(fixture.updates.contains(.submitPrompt("[job-2 ended]")), "no thread-9: main is told")
    }

    @Test func `an orphan job ending from a merged thread attaches passively and never wakes main`() async throws {
        let fixture = try await ConversationFixture()
        let recorder = try fixture.newSession()
        let id = fixture.conversation.threads.add(prompt: "subtask", recorder: recorder)
        fixture.conversation.threads.setState(id, .merged)

        fixture.conversation.deliver(
            JobEnding(job: "job-7", owner: id, report: "[job-7 ended]"),
            update: fixture.update
        )
        #expect(!fixture.updates.contains(.submitPrompt("[job-7 ended]")), "merged thread job must not wake main")
        let threadNotices = fixture.updates.compactMap { update -> String? in
            guard case .thread(id, .notice(let text, false)) = update else { return nil }
            return text
        }
        #expect(threadNotices == ["[job-7 ended]"])
    }
}
