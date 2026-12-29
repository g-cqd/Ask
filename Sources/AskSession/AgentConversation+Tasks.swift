internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation

/// Interactive `/tasks` commands including `ready`, `search`, `link`/`unlink`, and Seatbelt-sandboxed
/// `/tasks verify tN` (4p-bSOTA umbrella consolidation, `TNI-C5`/`TNI-C8`).
extension AgentConversation {
    /// Runs `/tasks ARGUMENTS` in `targetLists` (defaults to the main session's lists).
    func runTasksCommand(
        arguments: String,
        in targetLists: SessionTasks? = nil,
        tree: SessionTree? = nil,
        owner: String? = nil,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        let lists = targetLists ?? self.lists
        switch TaskList.parse(arguments: arguments) {
            case .list, .ready, .search, .show, .usage:
                update(.notice(lists.answer(to: arguments, tree: tree), isError: false))
            case .link(let taskID, let noteID):
                linkTaskAndNote(taskID: taskID, noteID: noteID, adding: true, in: lists, update: update)
            case .unlink(let taskID, let noteID):
                linkTaskAndNote(taskID: taskID, noteID: noteID, adding: false, in: lists, update: update)
            case .verify(let taskID):
                await verifyTaskProof(taskID, in: lists, owner: owner, update: update)
        }
    }

    /// Bidirectionally links or unlinks `t<taskID>` and `n<noteID>` across both boards without nested locks.
    func linkTaskAndNote(
        taskID: Int,
        noteID: Int,
        adding: Bool,
        in lists: SessionTasks,
        update: @Sendable (ConversationUpdate) -> Void
    ) {
        guard let taskList = (try? lists.board.current()) ?? nil,
            let ideaList = (try? lists.ideas.current()) ?? nil
        else {
            update(.notice(lists.unavailable, isError: true))
            return
        }
        guard taskList.task(taskID) != nil else {
            update(.notice("There is no task t\(taskID).", isError: true))
            return
        }
        guard ideaList.idea(noteID) != nil else {
            update(.notice("There is no note n\(noteID).", isError: true))
            return
        }
        do {
            let taskChange: TaskChange =
                adding ? .link(id: taskID, .note, target: noteID) : .unlink(id: taskID, .note, target: noteID)
            let noteChange: IdeaChange =
                adding ? .link(id: noteID, task: taskID) : .unlink(id: noteID, task: taskID)
            _ = try lists.board.change { _ in taskChange }
            _ = try lists.ideas.change { _ in noteChange }
            let verb = adding ? "Linked" : "Unlinked"
            update(.notice("\(verb) t\(taskID) ↔ n\(noteID).", isError: false))
        } catch {
            update(.notice("Could not update links: \(error)", isError: true))
        }
    }

    /// Executes `t<taskID>.proof.command` strictly inside Ask's Seatbelt sandbox (`BashTool.runForPerson`)
    /// and records the pass/fail summary into `t<taskID>.proof.note`.
    private func verifyTaskProof(
        _ taskID: Int,
        in lists: SessionTasks,
        owner: String?,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        guard let taskList = (try? lists.board.current()) ?? nil else {
            update(.notice(lists.unavailable, isError: true))
            return
        }
        guard let task = taskList.task(taskID) else {
            update(.notice("There is no task t\(taskID).", isError: true))
            return
        }
        guard let command = task.proof?.command,
            !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            update(.notice("t\(taskID) has no proof_command to run.", isError: true))
            return
        }
        let settings = current.withLock { $0.settings }
        let narrowed = narrowing.policy
        let callID = "verify-t\(taskID)-" + UUID().uuidString
        update(
            .toolStarted(
                name: "!",
                summary: "verify t\(taskID)",
                id: callID,
                fullInput: command,
                command: ToolCommand(yield: .seconds(BashTool.personYield))
            )
        )
        let context = ToolContext(
            workingDirectory: settings.workspace,
            outputDirectory: SessionDirectory(project: settings.workspace, environment: LaunchEnvironment.values)
                .outputPath,
            sandbox: narrowed.map { settings.sandbox.intersecting($0) } ?? settings.sandbox,
            commandEnvironment: settings.commandEnvironment
        )
        let output = await JobOwner.$current.withValue(owner) {
            await BashTool(jobs: jobs, commandEnvironment: settings.commandEnvironment)
                .runForPerson(command, shell: LaunchEnvironment.values["SHELL"], in: context)
        }
        let tail = TextLines.last(of: output.content) ?? ""
        update(
            .toolFinished(
                output.isError ? .failed(tail) : .succeeded,
                output: output.content,
                id: callID,
                backgroundJob: output.backgroundJob
            )
        )
        let status = output.isError ? "failed" : "verified"
        let rawNote = tail.isEmpty ? status : "\(status): \(tail)"
        let clippedNote = String(rawNote.prefix(ListLimits.proofFieldLength))
        let updatedProof = (task.proof ?? TaskProof()).merging(TaskProof(note: clippedNote))
        _ = try? lists.board.change { _ in .proof(id: taskID, updatedProof) }
        update(.notice("t\(taskID) \(status): \(command)", isError: output.isError))
    }
}
