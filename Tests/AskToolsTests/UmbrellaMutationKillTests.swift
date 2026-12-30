internal import AskAI
internal import AskAgentCore
internal import Foundation
internal import Testing

@testable import AskTools

@Suite("Umbrella tasks/notes/ideas tool edge-case and mutation-killing checks")
struct UmbrellaMutationKillTests {
    private func call(_ tool: TasksTool, json: String) async throws -> ToolOutput {
        let input = try JSONObject(validating: Array(json.utf8))
        return await tool.run(input, in: ToolContext(workingDirectory: "/tmp"))
    }

    @Test func `idea remove refuses empty ids and note link/unlink refuses state field`() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-mut-idea-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sessionPath = dir.appending(path: "s.jsonl").path
        let taskBoard = TaskBoard()
        let noteBoard = IdeaBoard()
        try taskBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        try noteBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        _ = try noteBoard.change { $0.adding("Keep note", at: 1_793_542_000) }
        let tool = TasksTool(board: taskBoard, notes: noteBoard) { 1_793_542_000 }

        // Empty ids on idea remove must be refused (kills `!ids.isEmpty` mutation in IdeaMarkInput.decodeRemove).
        let emptyRemove = try await call(tool, json: #"{"list":"ideas","changes":[{"op":"remove","ids":""}]}"#)
        #expect(emptyRemove.isError)
        #expect(emptyRemove.content.contains("ids"))

        // Passing `state` on `link` or `unlink` must be refused.
        let linkWithState = try await call(
            tool,
            json: #"{"list":"notes","changes":[{"op":"link","ids":"n1","state":"acknowledged","tasks":"t1"}]}"#
        )
        #expect(linkWithState.isError)
        #expect(linkWithState.content.contains("link does not take state"))

        let unlinkWithState = try await call(
            tool,
            json: #"{"list":"notes","changes":[{"op":"unlink","ids":"n1","state":"dismissed","tasks":"t1"}]}"#
        )
        #expect(unlinkWithState.isError)
        #expect(unlinkWithState.content.contains("unlink does not take state"))
    }

    @Test func `list all defaults to open view without read key and refuses overlong text`() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-mut-all-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sessionPath = dir.appending(path: "s.jsonl").path
        let taskBoard = TaskBoard()
        let noteBoard = IdeaBoard()
        try taskBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        try noteBoard.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        _ = try noteBoard.change { $0.adding("Person note", at: 1_793_542_000) }
        let tool = TasksTool(board: taskBoard, notes: noteBoard) { 1_793_542_000 }
        let added = try await call(tool, json: #"{"changes":[{"op":"add","title":"Open item"}]}"#)
        #expect(!added.isError)

        // Calling `{"list":"all"}` without a `read` object must succeed with default open unified view.
        let bareAll = try await call(tool, json: #"{"list":"all"}"#)
        #expect(!bareAll.isError)
        #expect(bareAll.content.contains("## Tasks"))
        #expect(bareAll.content.contains("Open item"))
        #expect(bareAll.content.contains("## Notes"))
        #expect(bareAll.content.contains("Person note"))

        // Overlong `read.text` (> 80 chars) on `list: "all"` must be refused.
        let longText = String(repeating: "a", count: ListLimits.textLength + 1)
        let tooLong = try await call(tool, json: #"{"list":"all","read":{"text":"\#(longText)"}}"#)
        #expect(tooLong.isError)
        #expect(tooLong.content.contains("text has at most"))
    }

    @Test func `list all succeeds when only one board is attached`() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-mut-one-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sessionPath = dir.appending(path: "s.jsonl").path
        let attachedTasks = TaskBoard()
        try attachedTasks.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        let unattachedNotes = IdeaBoard()

        // Only `board` attached (`notes` unattached) -> must succeed with `## Tasks` (kills `||` -> `&&`).
        let tasksOnlyTool = TasksTool(board: attachedTasks, notes: unattachedNotes) { 1_793_542_000 }
        _ = try await call(tasksOnlyTool, json: #"{"changes":[{"op":"add","title":"Solo board task"}]}"#)
        let tasksOnlyOut = try await call(tasksOnlyTool, json: #"{"list":"all"}"#)
        #expect(!tasksOnlyOut.isError)
        #expect(tasksOnlyOut.content.contains("## Tasks"))
        #expect(tasksOnlyOut.content.contains("Solo board task"))
        #expect(!tasksOnlyOut.content.contains("## Notes"))

        // Only `notes` attached (`board` unattached) -> must also succeed with `## Notes`.
        let attachedNotes = IdeaBoard()
        try attachedNotes.attach(sessionPath: sessionPath, format: .plain, keyring: nil, scope: .session)
        _ = try attachedNotes.change { $0.adding("Solo note", at: 1_793_542_000) }
        let notesOnlyTool = TasksTool(board: TaskBoard(), notes: attachedNotes) { 1_793_542_000 }
        let notesOnlyOut = try await call(notesOnlyTool, json: #"{"list":"all"}"#)
        #expect(!notesOnlyOut.isError)
        #expect(notesOnlyOut.content.contains("## Notes"))
        #expect(notesOnlyOut.content.contains("Solo note"))
        #expect(!notesOnlyOut.content.contains("## Tasks"))
    }
}
