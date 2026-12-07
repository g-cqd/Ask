internal import AskTUI
internal import Synchronization
internal import Testing

@testable internal import AskAgentCore
@testable import AskSession

/// `/sync` in a thread's lane (owner, 2026-12-07): the thread and its parent tell each other what they did since they last did,
/// without merging, each side's conversation holding a marker line where it was last synced.
@Suite("A thread and its parent sync without merging")
struct ThreadSyncTests {
    private typealias Requests = RecordingConversation.Requests

    /// The requests whose last message carries `text`.
    private static func asked(_ requests: Requests, _ text: String) -> [String] {
        requests.sent.map(RecordingConversation.lastUserText).filter { $0.contains(text) }
    }

    @Test func `starting a thread leaves a line where it started in its parent's conversation`() async throws {
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", Requests())
        let attached = fixture.conversation.threads.takeReports(for: nil).joined()
        #expect(attached.contains(ThreadSync.started(name, task: "check the tests")), "with main's next message")
    }

    @Test func `sync up: the thread reports from its task or last report, its parent gets it, and it gets a marker`()
        async throws
    {
        let requests = Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", requests)
        _ = fixture.conversation.threads.takeReports(for: nil)
        await fixture.conversation.runThreadCommand(name, name: "sync", arguments: "", update: fixture.update)
        #expect(Self.asked(requests, ThreadSync.upInstruction(parent: "main")).count == 1, "bare /sync is up")
        #expect(Self.asked(requests, "is to be told what happened here").isEmpty, "and not down")
        let toMain = fixture.conversation.threads.takeReports(for: nil).joined()
        #expect(toMain.contains(ThreadSync.fromThread(name, "done")))
        let toThread = fixture.conversation.threads.takeReports(for: name).joined()
        #expect(toThread.contains(ThreadSync.reported(to: "main")))
        #expect(fixture.conversation.threads.thread(name)?.state != RunnerInfo.State.merged, "it goes on")
    }

    @Test func `sync down: the parent tells what came after the thread's marker, and gets a marker where it told`()
        async throws
    {
        let requests = Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", requests)
        _ = fixture.conversation.threads.takeReports(for: nil)
        await fixture.conversation.runThreadCommand(name, name: "sync", arguments: "down", update: fixture.update)
        let instruction = ThreadSync.downInstruction(name: name, task: "check the tests")
        #expect(Self.asked(requests, instruction).count == 1)
        #expect(instruction.contains("«\(ThreadSync.markerPrefix(name))»"), "it points at the marker lines")
        let toThread = fixture.conversation.threads.takeReports(for: name).joined()
        #expect(toThread.contains(ThreadSync.fromParent("main", "done")))
        let toMain = fixture.conversation.threads.takeReports(for: nil).joined()
        #expect(toMain.contains(ThreadSync.told(name)))
    }

    @Test func `sync both does each once`() async throws {
        let requests = Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", requests)
        await fixture.conversation.runThreadCommand(name, name: "sync", arguments: " both ", update: fixture.update)
        #expect(Self.asked(requests, ThreadSync.upInstruction(parent: "main")).count == 1)
        #expect(Self.asked(requests, ThreadSync.downInstruction(name: name, task: "check the tests")).count == 1)
    }

    @Test func `another word, a merged thread and a subagent are refused, and nothing is asked`() async throws {
        let requests = Requests()
        let (fixture, name) = try await RecordingConversation.threadStarted("check the tests", requests)
        let before = requests.sent.count
        await fixture.conversation.runThreadCommand(name, name: "sync", arguments: "sideways", update: fixture.update)
        fixture.conversation.threads.markSubagent(name)
        await fixture.conversation.runThreadCommand(name, name: "sync", arguments: "", update: fixture.update)
        #expect(requests.sent.count == before)
        let notices = fixture.updates.compactMap { update -> String? in
            guard case .thread(name, .notice(let text, true)) = update else { return nil }
            return text
        }
        #expect(notices.contains { $0.hasPrefix("Usage: /sync [up|down|both]") })
        #expect(notices.contains("A subagent reports when it is done; write to it instead."))
    }

    @Test func `the merge summary starts after the last report`() {
        #expect(ThreadScope.summaryBoundary(task: "check").contains(ThreadSync.reportedPrefix))
    }

    @Test func `a direction is read from the words, up when none`() {
        #expect(ThreadSync.direction("") == .up)
        #expect(ThreadSync.direction(" UP ") == .up)
        #expect(ThreadSync.direction("down") == .down)
        #expect(ThreadSync.direction("both") == .both)
        #expect(ThreadSync.direction("left") == nil)
    }
}
