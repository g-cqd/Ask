/// The model's changes to the notes (ADR-0141): it marks their state and links/unlinks multiple tasks (`t*`)
/// or related notes (`n*`); it never writes or edits a note's text. Planned on a copy, all or nothing.
public struct IdeaPlanner {
    /// Whether a mark sets state (optionally adding links), only links, or only unlinks.
    public enum Action: Sendable, Equatable {
        case state(IdeaState)
        case link
        case unlink
    }

    /// `ideas` (ids, ranges) changed by `action`, with optional multiple `tasks` (`t*`) and `related` notes (`n*`).
    public struct Mark: Sendable, Equatable {
        public var ideas: [ListRef]
        public var action: Action
        public var tasks: [ListRef]
        public var related: [ListRef]

        public init(ideas: [ListRef], state: IdeaState, task: ListRef? = nil) {
            self.ideas = ideas
            self.action = .state(state)
            self.tasks = task.map { [$0] } ?? []
            self.related = []
        }

        public init(ideas: [ListRef], action: Action, tasks: [ListRef] = [], related: [ListRef] = []) {
            self.ideas = ideas
            self.action = action
            self.tasks = tasks
            self.related = related
        }
    }

    /// Planned cross-list note <-> task link mutation to mirror symmetrically onto the tasks board.
    public struct TaskCrossLink: Sendable, Equatable {
        public let note: Int
        public let task: Int
        public let adding: Bool
    }

    private struct Refusal: Error {
        let reason: String
    }

    private var list: IdeaList
    private let tasks: TaskList?
    private var changes: [IdeaChange] = []
    private var marked: [IdeaState: [Int]] = [:]
    private var linked: [Int] = []
    private var unlinked: [Int] = []
    private var already: [Int] = []
    private var crossLinks: [TaskCrossLink] = []
    private var count = 0

    /// The change to keep (nil when everything was already so), what to answer, and cross-list links to mirror.
    public static func planWithLinks(
        _ marks: [Mark],
        on list: IdeaList,
        tasks: TaskList?
    ) throws(ListPlanError) -> (change: IdeaChange?, answer: String, taskLinks: [TaskCrossLink]) {
        guard !marks.isEmpty, marks.count <= ListLimits.changesPerCall else {
            throw ListPlanError(
                index: 0,
                operation: "",
                reason: "a call holds 1 to \(ListLimits.changesPerCall) changes."
            )
        }
        var planner = IdeaPlanner(list: list, tasks: tasks)
        for (offset, mark) in marks.enumerated() {
            do {
                try planner.plan(mark)
            } catch {
                let op: String =
                    switch mark.action {
                        case .state: "mark"
                        case .link: "link"
                        case .unlink: "unlink"
                    }
                throw ListPlanError(index: offset + 1, operation: op, reason: error.reason)
            }
        }
        let change = planner.changes.count > 1 ? IdeaChange.batch(planner.changes) : planner.changes.first
        return (change, planner.answer, planner.crossLinks)
    }

    /// Backward-compatible wrapper returning `(change, answer)`.
    public static func plan(
        _ marks: [Mark],
        on list: IdeaList,
        tasks: TaskList?
            // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their reads, inputs, tools and records share a shape over different fields
    ) throws(ListPlanError) -> (change: IdeaChange?, answer: String) {
        let planned = try planWithLinks(marks, on: list, tasks: tasks)
        return (planned.change, planned.answer)
    }

    private init(list: IdeaList, tasks: TaskList?) {
        self.list = list
        self.tasks = tasks
    }

    private mutating func plan(_ mark: Mark) throws(Refusal) {
        let ids = try resolve(mark.ideas)
        let taskIDs = try resolveTasks(mark.tasks)
        let relatedIDs = try resolve(mark.related)
        let adding: Bool
        switch mark.action {
            case .state: adding = true
            case .link:
                guard !taskIDs.isEmpty || !relatedIDs.isEmpty else {
                    throw Refusal(reason: "link takes tasks, related, or both.")
                }
                adding = true
            case .unlink:
                guard !taskIDs.isEmpty || !relatedIDs.isEmpty else {
                    throw Refusal(reason: "unlink takes tasks, related, or both.")
                }
                adding = false
        }
        for id in ids {
            try apply(mark.action, to: id, taskIDs: taskIDs, relatedIDs: relatedIDs, adding: adding)
        }
    }

    private mutating func apply(
        _ action: Action,
        to id: Int,
        taskIDs: [Int],
        relatedIDs: [Int],
        adding: Bool
    ) throws(Refusal) {
        var made: [IdeaChange] = []
        if case .state(let nextState) = action, list.idea(id)?.state != nextState {
            made.append(.state(id: id, nextState))
            marked[nextState, default: []].append(id)
        }
        var changedLinks = false
        for taskID in taskIDs {
            let has = list.idea(id)?.tasks.contains(taskID) == true
            guard has != adding else { continue }
            made.append(adding ? .link(id: id, task: taskID) : .unlink(id: id, task: taskID))
            crossLinks.append(TaskCrossLink(note: id, task: taskID, adding: adding))
            changedLinks = true
        }
        for other in relatedIDs {
            guard other != id else { throw Refusal(reason: "n\(id) cannot be linked to itself.") }
            let has = list.idea(id)?.related.contains(other) == true
            guard has != adding else { continue }
            made.append(adding ? .linkNote(id: id, target: other) : .unlinkNote(id: id, target: other))
            changedLinks = true
        }
        if changedLinks {
            if adding { linked.append(id) } else { unlinked.append(id) }
        }
        for change in made { try? list.apply(change) }
        changes += made
        if made.isEmpty { already.append(id) }
    }

    private var answer: String {
        let parts =
            IdeaState.allCases.compactMap { state in
                marked[state].map { ListRef.counted(state.rawValue, $0, prefix: "n") }
            }
            + (linked.isEmpty ? [] : [ListRef.counted("linked", linked, prefix: "n")])
            + (unlinked.isEmpty ? [] : [ListRef.counted("unlinked", unlinked, prefix: "n")])
            + (already.isEmpty ? [] : [ListRef.counted("already so:", already, prefix: "n")])
        return parts.isEmpty ? "Nothing to change." : parts.joined(separator: " · ")
    }

    private mutating func resolve(_ refs: [ListRef]) throws(Refusal) -> [Int] {
        let currentList = list
        return try resolveIDs(refs, exists: { currentList.idea($0) != nil }, missing: { "there is no note n\($0)." })
    }

    private mutating func resolveTasks(_ refs: [ListRef]) throws(Refusal) -> [Int] {
        let currentTasks = tasks
        return try resolveIDs(refs, exists: { currentTasks?.task($0) != nil }, missing: { "there is no task t\($0)." })
    }

    private mutating func resolveIDs(
        _ refs: [ListRef],
        exists: (Int) -> Bool,
        missing: (Int) -> String
    ) throws(Refusal) -> [Int] {
        guard !refs.isEmpty else { return [] }
        let ids = try ListRef.expand(refs, adds: nil) { Refusal(reason: $0) }
        count += ids.count
        guard count <= ListLimits.idsPerCall else {
            throw Refusal(reason: "a call names at most \(ListLimits.idsPerCall) ids.")
        }
        if let bad = ids.first(where: { !exists($0) }) { throw Refusal(reason: missing(bad)) }
        var seen: Set<Int> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
