import AemiIO
import AskAgentCore
import Foundation
import System
import Testing

@Suite("PersonPrompt extracts person-typed prompts from session envelopes and rejects automatic reports")
struct PersonPromptTests {
    @Test
    func `strips prepended !! shell reports, thread-lane scope prefix, and appended notes/tasks/thread envelopes`() {
        let raw = """
            $ git status
            On branch main
            [exit 0]

            [Thread lane: thread-1 ("parser"). Scope: Sources/Parser. Do not write files outside its scope unless asked.]

            fix the parser edge case

            --- notes for you (not yet acknowledged) ---
            n1: check spans

            --- thread thread-2 ---
            all tests green
            --- end of thread ---
            """
        #expect(PersonPrompt.extract(from: raw) == "fix the parser edge case")
    }

    @Test func `rejects standalone job endings, !! shell outputs, inter-thread/peer messages, and carry-on prompts`() {
        for automatic in [
            "[job-1 (display [#7a2f]), which you left running, ended]\nTest run passed\n[exit 0]",
            "[#7a2f] (swift test): exited 0\nTest run passed",
            "[job-2] (npm run dev): signal 15",
            "[loop 1, run 3] check deploy",
            "$ ls -la\ntotal 8\n[exit 0]",
            "[message from thread-1: parser]\ndone",
            "[message from @a1b2c3d4: peer]\nready",
            "--- thread thread-1 ---\nall tests green\n--- end of thread ---",
            ThreadSync.started("thread-1", task: "audit parser"),
            ThreadSync.told("thread-1"),
            ThreadSync.reported(to: "main"),
            ThreadSync.fromThread("thread-1", "fixed 2 bugs"),
            ThreadSync.fromParent("main", "schema changed"),
            AgentLoop.continuationPrompt
        ] {
            #expect(PersonPrompt.extract(from: automatic) == nil, "must reject: \(automatic)")
        }
        // Trailing ThreadScope notes and waiting inter-run messages are stripped from person prompts.
        let withScope = "audit parser" + ThreadScope.note(name: "thread-1", parent: nil)
        #expect(PersonPrompt.extract(from: withScope) == "audit parser")
        let withWaitingMessage = "continue work\n\n[message from thread-2: verify]\nall good"
        #expect(PersonPrompt.extract(from: withWaitingMessage) == "continue work")
    }

    @Test func `SessionSummary omits duplicate firstPrompt when conversation name already matches it`() throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "ask-personprompt-\(UUID().uuidString).jsonl").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let recorder = SessionRecorder(try SessionFile.create(at: FilePath(path), durability: .none))
        try recorder.append(.user("Refactor parser"))
        try recorder.recordThread(.renamed(ThreadRecord.conversation, to: "Refactor parser"))
        #expect(SessionSummary(readingFrom: path)?.described(limit: 80) == "Refactor parser")
    }
}
