internal import AemiKernel
internal import AskAI
internal import AskTUI
internal import AskTools
internal import Foundation
internal import System
internal import Testing

@testable internal import AskAgentCore
@testable import AskSession

/// Regression tests for thread model pinning, resume restoration, and subagent isolation.
@Suite("Threads and subagents keep their model, replay cleanly on resume, and stay isolated from main")
struct ThreadResumeAndSubagentTests {
    private struct StubProvider: ModelProvider {
        let reply: String
        init(reply: String = "ok") { self.reply = reply }
        func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
            let reply = reply
            let model = request.model
            return AsyncThrowingStream { continuation in
                continuation.yield(.messageStarted(id: "m", model: model, usage: TokenUsage()))
                continuation.yield(.blockStarted(index: 0, .text))
                continuation.yield(.textDelta(index: 0, reply))
                continuation.yield(.blockStopped(index: 0))
                continuation.yield(.messageDelta(stopReason: .endTurn, usage: TokenUsage()))
                continuation.yield(.messageStopped)
                continuation.finish()
            }
        }
    }

    private static func response(_ text: String, input: Int = 0, output: Int = 0) -> AssembledResponse {
        AssembledResponse(
            id: "r",
            model: "m",
            blocks: [.text(text)],
            stopReason: .endTurn,
            usage: TokenUsage(input: input, output: output),
            unrecognized: []
        )
    }

    private static func stubLoop(
        _ settings: RunSettings,
        _ hooks: LoopHooks,
        reply: String = "ok"
    ) throws -> AgentLoop {
        AgentLoop(
            provider: StubProvider(reply: reply),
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

    @Test
    func `restoreThreads emits the thread's label, keeps its session destination, and does not overwrite main context`()
        async throws
    {
        let fixture = try await ConversationFixture()
        let main = try fixture.newSession()
        _ = try main.append(.user("main prompt"))
        _ = try main.append(.response(Self.response("main reply", input: 1000, output: 100)))
        let threadPath: String
        do {
            let child = try fixture.newSession()
            threadPath = child.path
            try child.select(
                SessionDestination(
                    connectionID: "provider:anthropic",
                    authorizationID: nil,
                    name: "anthropic",
                    model: "claude-pinned-2"
                ),
                explicitlySelected: true
            )
            _ = try child.append(.user("thread task"))
            _ = try child.append(.response(Self.response("thread reply", input: 50, output: 10)))
        }
        try main.recordThread(.started("thread-1", parent: nil, prompt: "thread task", file: threadPath, at: nil))
        fixture.conversation.session.withLock { $0 = main }

        _ = fixture.conversation.history()
        let beforeContext = fixture.conversation.usage.withLock { $0.contextTokens }
        let updates = fixture.conversation.restoreThreads()
        let afterContext = fixture.conversation.usage.withLock { $0.contextTokens }

        #expect(beforeContext == 1100)
        #expect(afterContext == 1100, "thread replay must add to total spend, never overwrite main context occupancy")
        #expect(fixture.conversation.threads.thread("thread-1")?.model == "claude-pinned-2")
        #expect(
            updates.contains {
                if case .thread("thread-1", .labelVariants(["anthropic/claude-pinned-2", "claude-pinned-2"])) = $0 {
                    true
                } else {
                    false
                }
            }
        )
    }

    @Test func `resumed subagent replays from its own root rather than chopping entries up to main's leaf`()
        async throws
    {
        let fixture = try await ConversationFixture()
        let main = try fixture.newSession()
        _ = try main.append(.user("m0"))
        _ = try main.append(.user("m1"))
        let mainLeaf = try main.append(.user("m2"))  // id "2"

        let subPath: String
        do {
            let sub = try fixture.newSession()
            subPath = sub.path
            _ = try sub.append(.user("sub task"))  // id "0"
            _ = try sub.append(.response(Self.response("sub answer")))
            _ = try sub.append(.user("sub follow"))  // id "2"
            _ = try sub.append(.response(Self.response("sub done")))
        }
        var started = ThreadRecord.started("thread-1", parent: nil, prompt: "sub task", file: subPath, at: mainLeaf)
        started.subagent = ""
        try main.recordThread(started)
        fixture.conversation.session.withLock { $0 = main }

        let updates = fixture.conversation.restoreThreads()
        let prompts = updates.compactMap { update -> String? in
            guard case .thread("thread-1", .userPrompt(let text)) = update else { return nil }
            return text
        }
        #expect(
            prompts == ["sub task", "sub follow"],
            "all subagent entries must replay, not only after main's leaf id"
        )
    }

    @Test func `resumed stopped subagent refuses /model but is told to go on, as a subagent`() async throws {
        let fixture = try await ConversationFixture()
        let main = try fixture.newSession()
        let subPath: String
        do {
            let sub = try fixture.newSession()
            subPath = sub.path
        }
        var started = ThreadRecord.started("thread-1", parent: nil, prompt: "inspect", file: subPath, at: nil)
        started.subagent = ""
        try main.recordThread(started)
        fixture.conversation.session.withLock { $0 = main }

        _ = fixture.conversation.restoreThreads()
        await fixture.conversation.threadModel("thread-1", arguments: "claude-other-2", update: fixture.update)
        fixture.conversation.sendToThread("thread-1", text: "more", update: fixture.update)

        let notices = fixture.updates.compactMap { update -> String? in
            guard case .thread("thread-1", .notice(let text, _)) = update else { return nil }
            return text
        }
        #expect(notices.contains { $0.contains("subagent") && $0.contains("model") })
        // A stopped subagent goes on when told to (owner, 2026-12-03); Scripts/probe-subagent-resume.py checks it stays one.
        #expect(!notices.contains { $0.contains("read-only") })
    }

    @Test func `threadLoop never reuses main's agentLoop with main's handover`() async throws {
        let fixture = try await ConversationFixture { settings, hooks in
            try Self.stubLoop(settings, hooks)
        }
        let mainLoop = try fixture.conversation.agentLoop()
        let threadLoop = try await fixture.conversation.threadLoop()
        #expect(mainLoop.handover != nil)
        #expect(threadLoop.handover == nil, "a thread loop must not share main's LoopHandover")
        #expect(threadLoop.hooks.isEmpty, "a thread loop must not carry main's goal hook")
    }

    @Test func `merge uses the thread's own model rather than main's`() async throws {
        let seen = Lock<[String]>([])
        let fixture = try await ConversationFixture { settings, hooks in
            seen.withLock { $0.append(settings.model.model) }
            return try Self.stubLoop(settings, hooks, reply: "merged summary")
        }
        let main = try fixture.newSession()
        fixture.conversation.session.withLock { $0 = main }
        let child = try fixture.newSession()
        _ = try child.append(.user("investigate"))
        _ = try child.append(.response(Self.response("found bug")))
        let id = fixture.conversation.threads.add(prompt: "investigate", recorder: child)
        fixture.conversation.threads.ended(id, as: .done)
        await fixture.conversation.threadModel(id, arguments: "claude-thread-only", update: fixture.update)

        seen.withLock { $0.removeAll() }
        await fixture.conversation.mergeNow(id, update: fixture.update)
        #expect(fixture.conversation.threads.thread(id)?.state == RunnerInfo.State.merged)
        #expect(seen.withLock { $0 } == ["claude-thread-only"])
    }

    @Test func `subagent starts after resume even before main runs a turn`() async throws {
        let fixture = try await ConversationFixture { settings, hooks in
            try Self.stubLoop(settings, hooks, reply: "subagent done")
        }
        let main = try fixture.newSession()
        fixture.conversation.session.withLock { $0 = main }
        fixture.conversation.current.withLock { $0.settings.configuration.agents.value.enabled = true }
        let watcher = fixture.conversation.background(update: fixture.update)
        defer { watcher?.cancel() }

        let outcome = await fixture.conversation.startSubagent(
            SubagentTask(task: "check", context: "", done: "report back")
        )
        if case .report(let name, let summary) = outcome {
            #expect(name == "thread-1")
            #expect(summary.contains("subagent done"))
            #expect(
                fixture.updates.contains {
                    if case .thread("thread-1", .labelVariants(let forms)) = $0 {
                        forms.last == "claude-test-1"
                    } else {
                        false
                    }
                }
            )
        } else {
            Issue.record("expected subagent report after background channel attach, got \(outcome)")
        }
    }

    @Test func `merged threads defer opening their session file until viewed and replay from last compaction`()
        async throws
    {
        let fixture = try await ConversationFixture { settings, hooks in
            try Self.stubLoop(settings, hooks, reply: "done")
        }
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

        // Viewing the lane via laneShown loads the file on demand and replays from last compaction (omitting pre-compaction entry).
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
