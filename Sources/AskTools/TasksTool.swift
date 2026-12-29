public import AskAI
public import AskAgentCore

/// `tasks` (ADR-0140, ADR-0141, ADR-0161, 4p-bSOTA umbrella): one consolidated tool for the session's tasks,
/// person notes, agent ideas, and unified `all` reads. A call holds an all-or-none idempotent batch and/or read.
public struct TasksTool: ArgumentTool {
    public typealias Arguments = ListsRequest

    public let definition = ToolDefinition(
        name: "tasks",
        description: """
            Tasks, person notes, and agent ideas outside context: read tasks on start, notes when asked/on finish. \
            Idempotent all-or-none batches. Ids: t3, n3, ranges (t3 t5-t9), @1 for first add. \
            Cross-links sync both ways; tasks take criteria & proof; list:all reads all boards at once.
            """,
        fields: [
            .init(
                "list",
                .choice(["tasks", "notes", "ideas", "all"]),
                "tasks default; notes read/mark; ideas CRUD; all read-only."
            ),
            .init("changes", .array(.object(Self.change)), "Changes in order."),
            .init("read", .object(Self.read), "Read after changes.")
        ]
    )

    private static let read: [ToolSchema.Field] = [
        .init(
            "view",
            // @dl:accept -- a tool declares its arguments and what each says through one builder: the lists are data
            .choice(["open", "ready", "done", "all", "summary", "new"]),
            "open default. ready: unblocked tasks; done: tasks; new: unread notes."
        ),
        .init("ids", .string(), "Show in full."),
        .init("text", .string(), "Match words."),
        .init("limit", .integer(), "Max rows (default \(ListLimits.defaultReadLimit)).")
    ]

    private static let change: [ToolSchema.Field] = [
        .init(
            "op",
            .choice(["add", "edit", "state", "move", "link", "unlink", "remove"]),
            "add, edit, state, move, link, unlink, remove."
        ),
        .init("ids", .string(), "Ids (one for edit/move, none for add)."),
        .init("title", .string(), "Max \(ListLimits.titleLength) chars."),
        .init("detail", .string(), "Details."),
        .init(
            "state",
            .choice(["open", "in_progress", "done", "acknowledged", "fulfilled", "dismissed"]),
            "Task/note state."
        ),
        .init("tags", .string(), "Tags [a-z0-9-]."),
        .init("blocked_by", .string(), "Task blockers."),
        .init("related", .string(), "Related t* or n*."),
        .init("notes", .string(), "Task note ids (n1 n3)."),
        .init("tasks", .string(), "Note task ids (t1 t3)."),
        .init("acceptance", .array(.string()), "Task criteria."),
        .init("proof_command", .string(), "Proof command."),
        .init("proof_path", .string(), "Proof path."),
        .init("proof_note", .string(), "Proof note."),
        .init("before", .string(), "Move before id/end.")
    ]

    private let board: TaskBoard
    private let notes: IdeaBoard
    private let now: @Sendable () -> Int
    /// The same in milliseconds, for a task's start and end (roadmap 0239).
    private let preciseNow: @Sendable () -> Int

    /// `notes`: the person's notes & agent ideas; a board that is not attached answers that none are open.
    public init(
        board: TaskBoard,
        notes: IdeaBoard = IdeaBoard(),
        preciseNow: @escaping @Sendable () -> Int = { ListTime.nowMilliseconds },
        now: @escaping @Sendable () -> Int = { ListTime.now }
    ) {
        self.board = board
        self.notes = notes
        self.now = now
        self.preciseNow = preciseNow
    }

    public func run(_ request: ListsRequest, in context: ToolContext) async throws(ToolFailure) -> ToolOutput {
        switch request {
            case .tasks(let request): return try run(request)
            case .notes(let request): return try run(request, missing: "No notes are open for this session.")
            case .ideas(let request): return try run(request, missing: "No ideas board is open for this session.")
            case .all(let read): return try runUnified(read)
        }
    }

    private func run(_ request: TaskRequest) throws(ToolFailure) -> ToolOutput {
        let (time, moment) = (now(), preciseNow())
        let snapshotNotes = try? notes.current()
        var pendingNoteLinks: [TaskReport.NoteLink] = []
        let output = try ListToolRun.run(
            board,
            missing: "No task list is open for this session; the person can see why with /tasks.",
            plan: request.changes.map { edits in
                { list in
                    let plan = try TaskPlanner.plan(
                        edits,
                        on: list,
                        notes: snapshotNotes,
                        at: time,
                        precisely: moment
                    )
                    pendingNoteLinks = plan.report.noteLinks
                    return (plan.change, plan.report.summary)
                }
            },
            read: request.read.map { query in { list in try query.answer(list) } }
        )
        let mirrorNote = mirrorToNotes(pendingNoteLinks)
        return mirrorNote.map { ToolOutput(output.content + "\n" + $0) } ?? output
    }

    private func run(_ request: IdeaRequest, missing: String) throws(ToolFailure) -> ToolOutput {
        let time = now()
        let snapshotTasks = try? board.current()
        var pendingTaskLinks: [IdeaPlanner.TaskCrossLink] = []
        let output = try ListToolRun.run(
            notes,
            missing: missing,
            plan: request.changes.map { marks in
                { list in
                    let planned = try IdeaPlanner.planWithLinks(marks, on: list, tasks: snapshotTasks, at: time)
                    pendingTaskLinks = planned.taskLinks
                    return (planned.change, planned.answer)
                }
            },
            read: request.read.map { query in { list in try query.answer(list) } }
        )
        let mirrorNote = mirrorToTasks(pendingTaskLinks)
        return mirrorNote.map { ToolOutput(output.content + "\n" + $0) } ?? output
    }
}

extension TasksTool {
    /// Unified read-only view across tasks, person notes, and agent ideas in one call (`TNI-C4`).
    private func runUnified(_ read: ListsRequest.UnifiedRead) throws(ToolFailure) -> ToolOutput {
        let taskList = (try? board.current()) ?? nil
        let ideaList = (try? notes.current()) ?? nil
        guard taskList != nil || ideaList != nil else {
            throw ToolFailure("No tasks, notes, or ideas board is open for this session.")
        }
        var sections: [String] = []
        if let taskList {
            let taskView: TaskQuery.View =
                switch read.view {
                    case "ready": .ready
                    case "all": .all
                    case "summary": .summary
                    default: .open
                }
            if let text = try? TaskQuery(view: taskView, text: read.text, limit: read.limit).answer(taskList) {
                sections.append("## Tasks\n" + text)
            }
        }
        if let ideaList {
            let noteView: IdeaQuery.View =
                switch read.view {
                    case "new": .new
                    case "all": .all
                    case "summary": .summary
                    default: .open
                }
            if let notesText = try? IdeaQuery(
                view: noteView,
                text: read.text,
                limit: read.limit,
                author: .person
            )
            .answer(ideaList) {
                sections.append("## Notes\n" + notesText)
            }
            if let ideasText = try? IdeaQuery(
                view: noteView,
                text: read.text,
                limit: read.limit,
                author: .agent
            )
            .answer(ideaList) {
                sections.append("## Ideas\n" + ideasText)
            }
        }
        return ToolOutput(sections.joined(separator: "\n\n"))
    }

    /// Mirrors task -> note links onto `notes` sequentially (never nesting board locks).
    private func mirrorToNotes(_ links: [TaskReport.NoteLink]) -> String? {
        guard !links.isEmpty, let current = try? notes.current() else { return nil }
        let ops: [IdeaChange] = links.compactMap { entry in
            guard let idea = current.idea(entry.note), idea.tasks.contains(entry.task) != entry.adding else {
                return nil
            }
            return entry.adding ? .link(id: entry.note, task: entry.task) : .unlink(id: entry.note, task: entry.task)
        }
        guard !ops.isEmpty else { return nil }
        let change: IdeaChange = ops.count > 1 ? .batch(ops) : ops[0]
        do {
            _ = try notes.change { _ in change }
            return nil
        } catch {
            return "(note: reciprocal notes link skipped: \(error))"
        }
    }

    /// Mirrors note -> task links onto `board` sequentially (never nesting board locks).
    private func mirrorToTasks(_ links: [IdeaPlanner.TaskCrossLink]) -> String? {
        guard !links.isEmpty, let current = try? board.current() else { return nil }
        let ops: [TaskChange] = links.compactMap { entry in
            guard let task = current.task(entry.task), task.notes.contains(entry.note) != entry.adding else {
                return nil
            }
            return entry.adding
                ? .link(id: entry.task, .note, target: entry.note)
                : .unlink(id: entry.task, .note, target: entry.note)
        }
        guard !ops.isEmpty else { return nil }
        let change: TaskChange = ops.count > 1 ? .batch(ops) : ops[0]
        do {
            _ = try board.change { _ in change }
            return nil
        } catch {
            return "(note: reciprocal tasks link skipped: \(error))"
        }
    }
}
