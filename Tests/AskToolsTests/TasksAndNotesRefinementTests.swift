import AskAI
import AskAgentCore
import Foundation
import Testing

@testable import AskTools

/// Regression tests for bidirectional multi-references between notes (`n*`) and tasks (`t*`),
/// note-to-note links, task acceptance criteria checklists, and structured verification proofs
/// (`proof_command`, `proof_path`, `proof_note`).
@Suite("Notes & Tasks: bidirectional multi-refs, acceptance criteria, and verification proof")
struct TasksAndNotesRefinementTests {
    private func run(_ tool: TasksTool, json: String) async throws -> String {
        let input = try JSONObject(validating: Array(json.utf8))
        let out = await tool.run(input, in: ToolContext(workingDirectory: "/tmp"))
        #expect(!out.isError, "unexpected tool error: \(out.content)")
        return out.content
    }

    @Test func `tasks and notes support bidirectional multi-references and note-to-note links`() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-tasks-notes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sessionPath = dir.appending(path: "s.jsonl").path
        let taskBoard = TaskBoard()
        let noteBoard = IdeaBoard()
        try taskBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        try noteBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        try noteBoard.change { $0.adding("First idea about caching", at: 1_000) }
        try noteBoard.change { $0.adding("Second idea about proofs", at: 1_001) }
        try noteBoard.change { $0.adding("Third idea about UI", at: 1_002) }

        let tool = TasksTool(board: taskBoard, notes: noteBoard, now: { 2_000 })

        // 1. Add two tasks referencing multiple notes (`n1 n2`), plus acceptance criteria & proof.
        let added = try await run(
            tool,
            json: #"""
                {
                  "changes": [
                    {
                      "op": "add",
                      "title": "Implement Wave P2",
                      "notes": "n1 n2",
                      "acceptance": [
                        "All Wave P2 unit tests pass",
                        "fcheck reports 0 findings"
                      ],
                      "proof_command": "swift test --filter WaveP2FrontierArchitecturesTests",
                      "proof_path": "docs/research/bsota_2026_models_and_loading.md"
                    },
                    {
                      "op": "add",
                      "title": "Update docs",
                      "blocked_by": "@1"
                    }
                  ],
                  "read": { "ids": "t1" }
                }
                """#
        )
        #expect(added.contains("notes n1 n2"))
        #expect(added.contains("2 criteria · proof"))
        #expect(added.contains("acceptance:"))
        #expect(added.contains("  - All Wave P2 unit tests pass"))
        #expect(added.contains("  command: swift test --filter WaveP2FrontierArchitecturesTests"))
        #expect(added.contains("  path: docs/research/bsota_2026_models_and_loading.md"))

        // Reciprocal links must be mirrored onto n1 and n2 automatically!
        let notesList = try #require(try noteBoard.current())
        #expect(notesList.idea(1)?.tasks == [1])
        #expect(notesList.idea(2)?.tasks == [1])

        // 2. From the notes side, link n3 to MULTIPLE tasks (`t1 t2`) and MULTIPLE related notes (`n1 n2`).
        let noteOut = try await run(
            tool,
            json: #"""
                {
                  "list": "notes",
                  "changes": [
                    { "op": "state", "ids": "n3", "state": "acknowledged", "tasks": "t1 t2", "related": "n1 n2" }
                  ],
                  "read": { "ids": "n3" }
                }
                """#
        )
        #expect(noteOut.contains("→ t1 t2"))
        #expect(noteOut.contains("· related n1 n2"))

        // Reciprocal links must be mirrored back onto t1 and t2!
        let tasksList = try #require(try taskBoard.current())
        #expect(tasksList.task(1)?.notes == [1, 2, 3])
        #expect(tasksList.task(2)?.notes == [3])

        // 3. Unlinking from notes removes both sides symmetrically.
        _ = try await run(
            tool,
            json: #"""
                {
                  "list": "notes",
                  "changes": [
                    { "op": "unlink", "ids": "n3", "tasks": "t2", "related": "n1" }
                  ]
                }
                """#
        )
        let afterUnlinkNotes = try #require(try noteBoard.current())
        let afterUnlinkTasks = try #require(try taskBoard.current())
        #expect(afterUnlinkNotes.idea(3)?.tasks == [1])
        #expect(afterUnlinkNotes.idea(3)?.related == [2])
        #expect(afterUnlinkTasks.task(2)?.notes == [])

        // 4. Closing t1 with proof_note merges onto existing proof_command and proof_path!
        let closed = try await run(
            tool,
            json: #"""
                {
                  "changes": [
                    { "op": "state", "ids": "t1", "state": "done", "proof_note": "12/12 tests passed in 0.008s" }
                  ],
                  "read": { "ids": "t1" }
                }
                """#
        )
        #expect(closed.contains("t1 [done]"))
        #expect(closed.contains("  command: swift test --filter WaveP2FrontierArchitecturesTests"))
        #expect(closed.contains("  path: docs/research/bsota_2026_models_and_loading.md"))
        #expect(closed.contains("  note: 12/12 tests passed in 0.008s"))

        // 5. Persistence round-trip: reopening both logs from disk preserves notes, acceptance, proof, and related notes.
        let reloadedTasks = TaskBoard()
        let reloadedNotes = IdeaBoard()
        try reloadedTasks.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        try reloadedNotes.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        let t1 = try #require(try reloadedTasks.current()?.task(1))
        #expect(t1.notes == [1, 2, 3])
        #expect(t1.acceptance == ["All Wave P2 unit tests pass", "fcheck reports 0 findings"])
        #expect(
            t1.proof
                == TaskProof(
                    command: "swift test --filter WaveP2FrontierArchitecturesTests",
                    path: "docs/research/bsota_2026_models_and_loading.md",
                    note: "12/12 tests passed in 0.008s"
                )
        )
        let n3 = try #require(try reloadedNotes.current()?.idea(3))
        #expect(n3.tasks == [1])
        #expect(n3.related == [2])
    }
}
