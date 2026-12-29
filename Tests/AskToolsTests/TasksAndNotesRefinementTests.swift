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

    @Test func `umbrella ideas CRUD, person-note immutability, ready view, proof search, all read, and orphan cleanup`()
        async throws
    {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-umbrella-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sessionPath = dir.appending(path: "s.jsonl").path
        let taskBoard = TaskBoard()
        let noteBoard = IdeaBoard()
        try taskBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        try noteBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)

        // Person note n1 must stay strictly immutable to the model.
        _ = try noteBoard.change { $0.adding("Keep person note verbatim", at: 1_793_541_900) }
        let tool = TasksTool(board: taskBoard, notes: noteBoard) { 1_793_542_000 }

        // 1. Add t1 (ready) and t2 (blocked by t1), with acceptance + proof searchable fields, linked to n1.
        _ = try await run(
            tool,
            json: #"""
                {"changes":[
                  {"op":"add","title":"Base task","notes":"n1","acceptance":["passes spctl"],"proof_command":"swift test --filter UmbrellaProof"},
                  {"op":"add","title":"Blocked child","blocked_by":"@1"}
                ]}
                """#
        )
        let ready = try await run(tool, json: #"{"read":{"view":"ready"}}"#)
        #expect(ready.contains("t1 [open] Base task"))
        #expect(!ready.contains("t2"))

        // Search finds tasks by acceptance criterion and proof command.
        let byAcceptance = try await run(tool, json: #"{"read":{"view":"all","text":"spctl"}}"#)
        #expect(byAcceptance.contains("t1"))
        let byProof = try await run(tool, json: #"{"read":{"view":"all","text":"UmbrellaProof"}}"#)
        #expect(byProof.contains("t1"))

        // 2. Agent adds & edits an idea via list:"ideas", linked to t1 and n1.
        let addedIdea = try await run(
            tool,
            json: #"""
                {"list":"ideas","changes":[
                  {"op":"add","title":"Cache Metal pipelines","tags":"metal perf","tasks":"t1","related":"n1"}
                ],"read":{"view":"open"}}
                """#
        )
        #expect(addedIdea.contains("added n2"))
        #expect(addedIdea.contains("n2 [idea, new]"))
        #expect(addedIdea.contains("#metal #perf"))
        #expect(addedIdea.contains("→ t1"))

        // 3. Model MUST be refused when trying to edit or remove person-authored n1 via list:"ideas".
        let badEditInput = try JSONObject(
            validating: Array(#"{"list":"ideas","changes":[{"op":"edit","ids":"n1","title":"hijack"}]}"#.utf8)
        )
        let badEdit = await tool.run(badEditInput, in: ToolContext(workingDirectory: "/tmp"))
        #expect(badEdit.isError)
        #expect(badEdit.content.contains("person's note"))

        let badRemoveInput = try JSONObject(
            validating: Array(#"{"list":"ideas","changes":[{"op":"remove","ids":"n1"}]}"#.utf8)
        )
        let badRemove = await tool.run(badRemoveInput, in: ToolContext(workingDirectory: "/tmp"))
        #expect(badRemove.isError)

        // 4. Unified list:"all" read spans Tasks, Notes, and Ideas in one call.
        let unified = try await run(tool, json: #"{"list":"all","read":{"view":"open"}}"#)
        #expect(unified.contains("## Tasks"))
        #expect(unified.contains("## Notes"))
        #expect(unified.contains("## Ideas"))
        #expect(unified.contains("Keep person note verbatim"))
        #expect(unified.contains("Cache Metal pipelines"))

        // 5. Removing t1 cleans up orphan t1 link on n1 and n2 automatically.
        _ = try await run(tool, json: #"{"changes":[{"op":"remove","ids":"t1"}]}"#)
        let notesAfterRemove = try await run(tool, json: #"{"list":"notes","read":{"ids":"n1 n2"}}"#)
        #expect(!notesAfterRemove.contains("→ t1"))

        // 6. Interactive command parsers cover ready, search, link, unlink, verify, promote, and ideas.
        #expect(TaskList.parse(arguments: "ready") == .ready)
        #expect(TaskList.parse(arguments: "search spctl") == .search("spctl"))
        #expect(TaskList.parse(arguments: "verify t2") == .verify(2))
        #expect(TaskList.parse(arguments: "link t2 n1") == .link(task: 2, note: 1))
        #expect(IdeaList.parse(command: "notes:link", arguments: "n1 t2") == .link(note: 1, task: 2))
        #expect(IdeaList.parse(command: "notes:promote", arguments: "n1") == .promote(1))
        #expect(IdeaList.parse(command: "ideas", arguments: "Try SWA ring") == .add("Try SWA ring", author: .agent))
    }
}
