import AskAI
import AskAgentCore
import Testing

@testable import AskSession
@testable import AskTUI

/// Regression tests proving that resuming a session or thread lane never leaves an ongoing
/// ("Thinking...") block spinning on an idle screen, whether the last recorded block was an
/// empty Gemini thought-signature carrier or a real thinking block.
@Suite("Resuming a conversation never leaves an ongoing thinking block")
struct ResumedThinkingTests {
    @Test func `resuming a session with a trailing Gemini signature carrier creates no live thinking block`()
        async throws
    {
        let fixture = try await ConversationFixture()
        let session = try fixture.newSession()
        _ = try session.append(.user("Explain this."))
        let response = AssembledResponse(
            id: "r1",
            model: "gemini-3-flash",
            blocks: [
                .text("Here is the answer."),
                .thinking(text: "", signature: "ask-foreign:gemini-text/gemini-3-flash:opaque-sig")
            ],
            stopReason: .endTurn,
            usage: TokenUsage(input: 10, output: 5),
            unrecognized: []
        )
        _ = try session.append(.response(response))
        fixture.conversation.activateSession(session, update: fixture.update)

        var controller = ScreenController(label: "gemini-3-flash")
        for update in fixture.conversation.history() {
            controller.handle(update)
        }
        #expect(controller.state.transcript.items == [.user("Explain this."), .assistant("Here is the answer.")])
        #expect(!controller.state.transcript.hasLiveProgress)
        #expect(!controller.hasLiveProgress)
    }

    @Test func `resuming a session whose last recorded block is real thinking finishes its clock immediately`()
        async throws
    {
        let fixture = try await ConversationFixture()
        let session = try fixture.newSession()
        _ = try session.append(.user("Think carefully."))
        let response = AssembledResponse(
            id: "r2",
            model: "claude-opus-4-6",
            blocks: [.thinking(text: "Step 1: analyze the problem.", signature: "sig")],
            stopReason: .maxTokens,
            usage: TokenUsage(input: 10, output: 20),
            unrecognized: []
        )
        _ = try session.append(.response(response))
        fixture.conversation.activateSession(session, update: fixture.update)

        var controller = ScreenController(label: "claude-opus-4-6")
        for update in fixture.conversation.history() {
            controller.handle(update)
        }
        #expect(
            controller.state.transcript.items
                == [.user("Think carefully."), .thinking("Step 1: analyze the problem.")]
        )
        #expect(!controller.state.transcript.hasLiveProgress)
        #expect(!controller.hasLiveProgress)
    }

    @Test func `resuming a thread lane whose last recorded block is thinking leaves no live thinking progress`()
        async throws
    {
        let fixture = try await ConversationFixture()
        let main = try fixture.newSession()
        let mainLeaf = try main.append(.user("Main prompt"))
        let threadSession = try fixture.newSession()
        _ = try threadSession.append(.user("Thread task"))
        _ = try threadSession.append(
            .response(
                AssembledResponse(
                    id: "t1",
                    model: "claude-opus-4-6",
                    blocks: [.thinking(text: "Thread reasoning", signature: "")],
                    stopReason: .maxTokens,
                    usage: TokenUsage(input: 5, output: 10),
                    unrecognized: []
                )
            )
        )
        let started = ThreadRecord.started(
            "thread-1",
            parent: nil,
            prompt: "Thread task",
            file: threadSession.path,
            at: mainLeaf
        )
        let updates = fixture.conversation.replayThreadLane(
            record: started,
            recorder: threadSession,
            label: "claude-opus-4-6",
            records: [started]
        )

        var controller = ScreenController(label: "claude-opus-4-6")
        for update in updates {
            controller.handle(update)
        }
        let threadTranscript = try #require(controller.state.threads["thread-1"]?.transcript)
        #expect(threadTranscript.items.contains(.thinking("Thread reasoning")))
        #expect(!threadTranscript.hasLiveProgress)
        #expect(!controller.hasLiveProgress)
    }
}
