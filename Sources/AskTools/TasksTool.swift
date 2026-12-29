public import AskAI
public import AskAgentCore

/// `tasks` (ADR-0140, ADR-0141, ADR-0161): the session's task list and the person's notes, read and changed when the model calls it;
/// nothing of either is sent on other turns. A call holds a batch of changes, all made or none, each safe to repeat, and a read.
public struct TasksTool: ArgumentTool {
    public typealias Arguments = ListsRequest

    public let definition = ToolDefinition(
        name: "tasks",
        description: """
            Your tasks and the person's notes, outside context: read tasks on start, notes when asked and on finish. \
            Changes are all-or-none and idempotent. Ids: t3, n3, ranges (t3 t5-t9), @1 for this call's first add. \
            Cross-links (notes/tasks) sync both ways; tasks accept criteria and verification proof.
            """,
        fields: [
            .init("list", .choice(["tasks", "notes"]), "tasks unless given; notes only change state or links."),
            .init("changes", .array(.object(Self.change)), "Changes, in order."),
            .init("read", .object(Self.read), "What to show after changes.")
        ]
    )

    private static let read: [ToolSchema.Field] = [
        .init(
            "view",
            // @dl:accept -- a tool declares its arguments and what each says through one builder: the lists are data
            .choice(["open", "done", "all", "summary", "new"]),
            "open default. done: tasks; new: unread notes."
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
            "Task or note state."
        ),
        .init("tags", .string(), "Tags [a-z0-9-]."),
        .init("blocked_by", .string(), "Task ids waited on."),
        .init("related", .string(), "Related t* (tasks) or n* (notes)."),
        .init("notes", .string(), "On tasks: note ids (n1 n3-n5)."),
        .init("tasks", .string(), "On notes: task ids (t1 t3-t5)."),
        .init("acceptance", .array(.string()), "Task acceptance criteria."),
        .init("proof_command", .string(), "Command showing proof."),
        .init("proof_path", .string(), "Proof/artifact path."),
        .init("proof_note", .string(), "Proof outcome note."),
        .init("before", .string(), "Move before id or end.")
    ]

    private let board: TaskBoard
    private let notes: IdeaBoard
    private let now: @Sendable () -> Int
    /// The same in milliseconds, for a task's start and end (roadmap 0239).
    private let preciseNow: @Sendable () -> Int

    /// `notes`: the person's notes; a board that is not attached answers that none are open.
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
            case .notes(let request): return try run(request)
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
        mirrorToNotes(pendingNoteLinks)
        return output
    }

    private func run(_ request: IdeaRequest) throws(ToolFailure) -> ToolOutput {
        let snapshotTasks = try? board.current()
        var pendingTaskLinks: [IdeaPlanner.TaskCrossLink] = []
        let output = try ListToolRun.run(
            notes,
            missing: "No notes are open for this session.",
            plan: request.changes.map { marks in
                { list in
                    let planned = try IdeaPlanner.planWithLinks(marks, on: list, tasks: snapshotTasks)
                    pendingTaskLinks = planned.taskLinks
                    return (planned.change, planned.answer)
                }
            },
            read: request.read.map { query in { list in try query.answer(list) } }
        )
        mirrorToTasks(pendingTaskLinks)
        return output
    }

    /// Mirrors task -> note links onto `notes` sequentially (never nesting board locks).
    private func mirrorToNotes(_ links: [TaskReport.NoteLink]) {
        guard !links.isEmpty, let current = try? notes.current() else { return }
        let ops: [IdeaChange] = links.compactMap { entry in
            guard let idea = current.idea(entry.note), idea.tasks.contains(entry.task) != entry.adding else {
                return nil
            }
            return entry.adding ? .link(id: entry.note, task: entry.task) : .unlink(id: entry.note, task: entry.task)
        }
        guard !ops.isEmpty else { return }
        let change: IdeaChange = ops.count > 1 ? .batch(ops) : ops[0]
        _ = try? notes.change { _ in change }
    }

    /// Mirrors note -> task links onto `board` sequentially (never nesting board locks).
    private func mirrorToTasks(_ links: [IdeaPlanner.TaskCrossLink]) {
        guard !links.isEmpty, let current = try? board.current() else { return }
        let ops: [TaskChange] = links.compactMap { entry in
            guard let task = current.task(entry.task), task.notes.contains(entry.note) != entry.adding else {
                return nil
            }
            return entry.adding
                ? .link(id: entry.task, .note, target: entry.note)
                : .unlink(id: entry.task, .note, target: entry.note)
        }
        guard !ops.isEmpty else { return }
        let change: TaskChange = ops.count > 1 ? .batch(ops) : ops[0]
        _ = try? board.change { _ in change }
    }
}
