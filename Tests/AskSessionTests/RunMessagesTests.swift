internal import AemiKernel
internal import AskTUI
internal import Testing

@testable internal import AskAgentCore
@testable import AskSession

/// The runs of a conversation message each other (ADR-0172): main, the threads the person started, the subagents. Main knows what a
/// thread it writes to was started for; an idle recipient is woken; a run a message started wakes no one; a run sends at most
/// five.
@Suite("The runs of a conversation message each other")
struct RunMessagesTests {
    private typealias Requests = RecordingConversation.Requests

    /// The screen updates that asked for a main run with `text` in it.
    private static func submitted(_ fixture: ConversationFixture, containing text: String) -> [String] {
        fixture.updates.compactMap { update in
            guard case .submitPrompt(let prompt) = update, prompt.contains(text) else { return nil }
            return prompt
        }
    }

    @Test func `main lists the threads with what started each, and a thread lists main but not itself`() async throws {
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", Requests())
        let fromMain = fixture.conversation.messageRecipients(from: nil)
        #expect(fromMain.map(\.id) == [name])
        #expect(fromMain.first?.startedWith == "check the tests")
        #expect(fromMain.first?.kind == .thread)
        #expect(fromMain.first?.parent == "main")
        let fromThread = fixture.conversation.messageRecipients(from: name)
        #expect(fromThread.map(\.id) == ["main"])
        #expect(fromThread.first?.startedWith == nil)
    }

    @Test func `main's message wakes an idle thread, which reads it under a header naming main`() async throws {
        let requests = Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", requests)
        let outcome = fixture.conversation.sendMessage(
            "look at the parser too",
            to: name,
            from: nil,
            update: fixture.update
        )
        guard case .delivered(let recipient, .woke) = outcome else {
            Issue.record("not woken: \(outcome)")
            return
        }
        #expect(recipient.startedWith == "check the tests", "main learns what the thread was started for")
        await fixture.conversation.threads.thread(name)?.task?.value
        let sent = RecordingConversation.lastUserText(try #require(requests.sent.last))
        #expect(sent.hasPrefix(RunMessage.opening + "main:"))
        #expect(sent.hasSuffix("look at the parser too"))
    }

    @Test func `a thread's message wakes idle main through the screen, with the request that started the thread`()
        async throws
    {
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", Requests())
        let outcome = fixture.conversation.sendMessage("the tests pass", to: "main", from: name, update: fixture.update)
        guard case .delivered(let recipient, .woke) = outcome else {
            Issue.record("not woken: \(outcome)")
            return
        }
        #expect(recipient.id == "main")
        let prompt = try #require(Self.submitted(fixture, containing: "the tests pass").first)
        #expect(prompt.hasPrefix(RunMessage.opening + "\(name), started with «check the tests»"))
    }

    @Test
    func `a woken run wakes idle recipients by default, and waits when threads.wakeOnMessage is false`()
        async throws
    {
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", Requests())
        _ = fixture.conversation.sendMessage("look at the parser too", to: name, from: nil, update: fixture.update)
        await fixture.conversation.threads.thread(name)?.task?.value

        // Default (`threads.wakeOnMessage == true`): the woken thread wakes idle main when replying.
        let wokeOutcome = fixture.conversation.sendMessage(
            "the parser is fine",
            to: "main",
            from: name,
            update: fixture.update
        )
        guard case .delivered(_, .woke) = wokeOutcome else {
            Issue.record("expected woken reply to wake main by default, got \(wokeOutcome)")
            return
        }
        #expect(!Self.submitted(fixture, containing: "the parser is fine").isEmpty, "main was woken")

        // When `threads.wakeOnMessage` is explicitly set to `false`, a woken run leaves messages waiting.
        fixture.conversation.current.withLock { $0.settings.configuration.threads.value.wakeOnMessage = false }
        let waitingOutcome = fixture.conversation.sendMessage(
            "follow-up note",
            to: "main",
            from: name,
            update: fixture.update
        )
        guard case .delivered(_, .waiting) = waitingOutcome else {
            Issue.record("expected waiting when threads.wakeOnMessage is false, got \(waitingOutcome)")
            return
        }
        #expect(Self.submitted(fixture, containing: "follow-up note").isEmpty, "main was not woken")
        #expect(fixture.conversation.threads.takeReports(for: nil).joined().contains("follow-up note"))
    }

    @Test func `parent, child, and sibling threads wake each other on messages even across wake chains`()
        async throws
    {
        let requests = Requests()
        let (fixture, parent) = try await RecordingConversation.threadStarted("parent task", requests)
        await fixture.conversation.startThread("child task", from: parent, update: fixture.update)
        let child = try #require(
            fixture.conversation.threads.messageRecipients.first { $0.id != parent }?.id
        )
        await fixture.conversation.threads.thread(child)?.task?.value

        // Main wakes parent; parent (now woken) wakes idle child; child (now woken) wakes idle parent.
        let m2p = fixture.conversation.sendMessage("check child", to: parent, from: nil, update: fixture.update)
        guard case .delivered(_, .woke) = m2p else {
            Issue.record("main did not wake parent: \(m2p)")
            return
        }
        await fixture.conversation.threads.thread(parent)?.task?.value

        let p2c = fixture.conversation.sendMessage("run check", to: child, from: parent, update: fixture.update)
        guard case .delivered(_, .woke) = p2c else {
            Issue.record("woken parent did not wake child: \(p2c)")
            return
        }
        await fixture.conversation.threads.thread(child)?.task?.value

        let c2p = fixture.conversation.sendMessage("check passed", to: parent, from: child, update: fixture.update)
        guard case .delivered(_, .woke) = c2p else {
            Issue.record("woken child did not wake parent: \(c2p)")
            return
        }
        await fixture.conversation.threads.thread(parent)?.task?.value
    }

    @Test func `a run may send any number of messages by default without hitting an artificial per-run cap`()
        async throws
    {
        #expect(RunMessage.perRun == nil)
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", Requests())
        for index in 0 ..< 12 {
            let outcome = fixture.conversation.sendMessage(
                "note \(index)",
                to: "main",
                from: name,
                update: fixture.update
            )
            guard case .delivered = outcome else {
                Issue.record("message \(index) refused: \(outcome)")
                return
            }
        }
    }

    @Test func `an unknown recipient, the sender itself and a merged thread are refused`() async throws {
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", Requests())
        let unknown = fixture.conversation.sendMessage("hello", to: "nobody", from: nil, update: fixture.update)
        guard case .refused(let reason) = unknown else {
            Issue.record("delivered to nobody")
            return
        }
        #expect(reason.hasPrefix("No open run is called \"nobody\""))
        let itself = fixture.conversation.sendMessage("hello", to: name, from: name, update: fixture.update)
        #expect(itself == .refused("That is this run."))
        await fixture.conversation.mergeNow(name, update: fixture.update)
        let merged = fixture.conversation.sendMessage("hello", to: name, from: nil, update: fixture.update)
        guard case .refused = merged else {
            Issue.record("delivered to a merged thread")
            return
        }
    }

    /// A subagent started in the background: the call returns at once, and its report reaches its idle parent as a message,
    /// starting a run (ADR-0172), where a waiting call would have had it as its result.
    @Test(.timeLimit(.minutes(1)))
    func `a background subagent's call returns at once, and its report wakes its idle parent`() async throws {
        let fixture = try await RecordingConversation.fixture(Requests())
        fixture.conversation.session.withLock { $0 = try? fixture.newSession() }
        fixture.conversation.current.withLock { $0.settings.configuration.agents.value.enabled = true }
        let (submitted, delivered) = AsyncStream<String>.makeStream()
        let update: @Sendable (ConversationUpdate) -> Void = { shown in
            fixture.update(shown)
            if case .submitPrompt(let text) = shown { delivered.yield(text) }
        }
        let watcher = fixture.conversation.background(update: update)
        defer { watcher?.cancel() }
        let outcome = await fixture.conversation.startSubagent(
            SubagentTask(task: "count the files", context: "Sources", done: "the count", background: true)
        )
        #expect(outcome == .started(name: "thread-1"))
        var reports = submitted.makeAsyncIterator()
        let report = try #require(await reports.next())
        #expect(report.contains("thread-1"))
        #expect(report.contains("done"), "the subagent's summary")
        #expect(fixture.conversation.threads.thread("thread-1")?.state == RunnerInfo.State.merged)
    }

    /// A thread's run was recorded with its task after the task was created: one that ended first was left marked running, its
    /// queue taking what was sent to it, which nothing read. Here the end comes between the start and the task's recording.
    @Test func `a run that ends before its task is recorded is not left running`() async throws {
        let fixture = try await RecordingConversation.fixture(Requests())
        let threads = fixture.conversation.threads
        let name = threads.add(prompt: "check the tests", recorder: try fixture.newSession())
        let queue = PromptQueue { $0 }
        threads.starting(name, queue: queue)
        let task = Task<Void, Never> {}
        threads.ended(name, as: .done)
        threads.attach(task, to: name, queue: queue)
        #expect(threads.thread(name)?.state == RunnerInfo.State.done)
        #expect(threads.thread(name)?.task == nil)
        #expect(
            !threads.steer(name, with: "hello"),
            "a message to it starts its next run instead of waiting in a dead queue"
        )
    }

    @Test func `a subagent's header leaves out its task for the parent that wrote it, not for another run`() {
        let subagent = MessageRecipient(
            id: "thread-2",
            title: nil,
            kind: .subagent,
            state: "running",
            parent: "main",
            startedWith: "count the files"
        )
        let main = MessageRecipient(id: "main", title: nil, kind: .main, state: "idle", parent: nil, startedWith: nil)
        let other = MessageRecipient(
            id: "thread-1",
            title: nil,
            kind: .thread,
            state: "done",
            parent: "main",
            startedWith: "check the tests"
        )
        #expect(!RunMessage.delivered("12", from: subagent, to: main).contains("started with"))
        #expect(RunMessage.delivered("12", from: subagent, to: other).contains("started with «count the files»"))
    }

    @Test
    func
        `a message-woken thread that ends without calling message back auto-notifies its waker once with no ping-pong`()
        async throws
    {
        let requests = Requests()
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

        let autoNotices = Self.submitted(fixture, containing: RunMessage.completionOpening + name)
        #expect(autoNotices.count == 1, "main must be auto-notified once when message-woken thread ends without reply")
        #expect(autoNotices.first?.contains("finished (done)") == true)

        // A run woken by an auto-completion notice must never chain another auto-notification (no ping-pong).
        fixture.conversation.threads.beginRun(name, prompt: autoNotices[0])
        #expect(fixture.conversation.threads.takePendingCompletionWaker(for: name, outcome: .done) == nil)
    }
}
