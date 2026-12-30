internal import AskAgentCore
internal import AskTUI
internal import Foundation

/// Promoting a note or idea into a linked task (`/notes:promote`, `/ideas:promote`).
extension AgentConversation {
    /// Promotes note/idea `id` into a linked task, acknowledging and linking both boards symmetrically.
    func promoteNote(
        _ id: Int,
        in lists: SessionTasks,
        update: @Sendable (ConversationUpdate) -> Void
    ) {
        guard let ideaList = (try? lists.ideas.current()) ?? nil,
            let taskList = (try? lists.board.current()) ?? nil
        else {
            update(.notice(lists.unavailable, isError: true))
            return
        }
        guard let idea = ideaList.idea(id) else {
            update(.notice("There is no note n\(id).", isError: true))
            return
        }
        let lines = idea.text.split(whereSeparator: \.isNewline).map(String.init)
        let rawTitle = (lines.first ?? idea.text).trimmingCharacters(in: .whitespacesAndNewlines)
        let title = String(rawTitle.prefix(ListLimits.titleLength))
        let detail =
            lines.count > 1
            ? lines.dropFirst().joined(separator: "\n") : (rawTitle.count > ListLimits.titleLength ? idea.text : "")
        let newTaskID = taskList.nextID
        let task = SessionTask(
            id: newTaskID,
            title: title.isEmpty ? "From n\(id)" : title,
            detail: detail,
            state: .open,
            blockedBy: [],
            related: [],
            notes: [id],
            tags: idea.tags,
            made: Int(Date().timeIntervalSince1970)
        )
        do {
            _ = try lists.board.change { _ in .add(task) }
            var ops: [IdeaChange] = [.link(id: id, task: newTaskID)]
            if idea.state == .new { ops.append(.state(id: id, .acknowledged)) }
            let noteChange: IdeaChange = ops.count > 1 ? .batch(ops) : ops[0]
            _ = try lists.ideas.change { _ in noteChange }
            update(.notice("Promoted n\(id) → t\(newTaskID): \(task.title)", isError: false))
        } catch {
            update(.notice("Could not promote n\(id): \(error)", isError: true))
        }
    }
}
