internal import AskAgentCore
internal import AskTUI
internal import Testing

@testable import AskSession

@Suite("Automatic waker completion notice when a message-woken thread ends without calling message back")
struct RunCompletionNotificationTests {
    @Test
    func
        `a message-woken thread that ends without calling message back auto-notifies its waker once with no ping-pong`()
        async throws
    {
        let requests = RecordingConversation.Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("wave 101 task", requests)
        // Main wakes idle thread; mock provider replies with plain text and never calls message(to: "main").
        let outcome = fixture.conversation.sendMessage(
            "please run wave 101 and report back",
            to: name,
            from: nil,
            update: fixture.update
        )
        guard case .delivered(_, .woke) = outcome else {
            Issue.record("expected .woke, got \(outcome)")
            return
        }
        await fixture.conversation.threads.thread(name)?.task?.value

        let autoNotices: [String] = fixture.updates.compactMap { update in
            guard case .submitPrompt(let prompt) = update,
                prompt.contains(RunMessage.completionOpening + name)
            else { return nil }
            return prompt
        }
        #expect(autoNotices.count == 1, "main must be auto-notified once when message-woken thread ends without reply")
        #expect(autoNotices.first?.contains("finished (done)") == true)

        // A run woken by an auto-completion notice must never chain another auto-notification (no ping-pong).
        fixture.conversation.threads.beginRun(name, prompt: autoNotices[0])
        #expect(fixture.conversation.threads.takePendingCompletionWaker(for: name, outcome: .done) == nil)
    }

    @Test
    func `messaging a different thread does not suppress waker notification, while replying to the waker does`() {
        let table = ThreadTable()
        let wokenPrompt = RunMessage.opening + "main: colleague request]\ndo work"

        // Case 1: main wakes thread-1, thread-1 messages thread-2 (NOT main) -> main must still be notified.
        table.beginRun("thread-1", prompt: wokenPrompt)
        let toPeer = table.takeMessage(from: "thread-1", to: "thread-2")
        #expect(toPeer.allowed && toPeer.woken)
        #expect(table.takePendingCompletionWaker(for: "thread-1", outcome: .done) == "main")

        // Case 2: main wakes thread-1, thread-1 explicitly messages main -> no duplicate auto-notification.
        table.beginRun("thread-1", prompt: wokenPrompt)
        let toMain = table.takeMessage(from: "thread-1", to: "main")
        #expect(toMain.allowed && toMain.woken)
        #expect(table.takePendingCompletionWaker(for: "thread-1", outcome: .done) == nil)
    }
}
