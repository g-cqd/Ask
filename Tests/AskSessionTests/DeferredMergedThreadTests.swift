internal import AemiKernel
internal import AskAI
internal import AskTUI
internal import Testing

@testable internal import AskAgentCore
@testable import AskSession

/// Regression tests for deferred merged-thread session loading and compaction-bounded lane replay.
@Suite("Merged threads load lazily on view and replay from their last compaction")
struct DeferredMergedThreadTests {
    @Test func `merged threads defer opening their session file until viewed and replay from last compaction`()
        async throws
    {
        let fixture = try await ConversationFixture()
        let main = try fixture.newSession()
        let first = try main.append(.user("root"))
        let threadPath: String
        do {
            let threadRecorder = try fixture.newSession()
            _ = try threadRecorder.append(.user("root"))
            _ = try threadRecorder.append(.user("old pre-compaction turn"))
            let kept = try threadRecorder.append(.user("kept after compaction"))
            _ = try threadRecorder.append(.compaction(summary: "earlier summary", firstKept: kept))
            _ = try threadRecorder.append(.user("latest thread message"))
            threadPath = threadRecorder.path
        }

        try main.recordThread(
            .started("thread-1", parent: nil, prompt: "big task", file: threadPath, at: first)
        )
        try main.recordThread(.merged("thread-1", summary: "all done", at: first))

        fixture.conversation.session.withLock { $0 = main }
        let restored = fixture.conversation.restoreThreads()
        // Merged thread is listed in runners immediately, but its session file is NOT opened yet.
        #expect(fixture.conversation.threads.thread("thread-1")?.state == .merged)
        #expect(fixture.conversation.threads.thread("thread-1")?.recorder == nil)
        #expect(!"\(restored)".contains("latest thread message"))

        // Viewing the lane via laneShown loads the file on demand and replays from last compaction.
        let watcher = fixture.conversation.background(update: fixture.update)
        defer { watcher?.cancel() }
        fixture.conversation.laneShown("thread-1")
        #expect(fixture.conversation.threads.thread("thread-1")?.recorder != nil)
        let rendered = "\(fixture.updates)"
        #expect(rendered.contains("latest thread message"))
        #expect(rendered.contains("kept after compaction"))
        #expect(!rendered.contains("old pre-compaction turn"))
        #expect(rendered.contains("Showing this thread since its last compaction"))
    }
}
